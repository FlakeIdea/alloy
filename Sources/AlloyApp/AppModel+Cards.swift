import AppKit
import Foundation
import AlloyCore

/// What the boxes in a conversation with Flake do (`SupportCard`). Each runs only from the person's click on the box,
/// which has shown what would change. What was there before is kept with the conversation, so the same box undoes it.
/// Flake is told that a box was used or undone, as a line in the conversation the person can see.
extension AppModel {
    /// The games in the library a card is about: the one it names, else the conversation's.
    func games(for card: SupportCard, in thread: SupportThread) -> [Game] {
        if card.game == nil, let id = thread.gameID, let game = game(id) { return [game] }
        let name = card.game ?? thread.game
        guard !name.isEmpty else { return [] }
        return games.filter { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Games a card can be used on: not store apps or other Windows apps.
    var gamesForCards: [Game] {
        games.filter { !$0.isApp && (GameStore.store(for: $0) == nil || StoreLibraryScanner.startsAGame($0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func names(_ games: [Game]) -> String {
        ListFormatter.localizedString(byJoining: games.map(\.name))
    }

    // MARK: Recommended settings

    /// Saves each game's current values, then sets the recommended ones.
    func useSettings(_ message: SupportMessage, in ref: String, for chosen: [Game]) {
        guard let thread = thread(ref), let card = message.usableCard, card.kind == .settings, let changes = card.changes, !chosen.isEmpty else { return }
        var state = thread.state(of: message)
        var changedGames: [Game] = []
        for game in chosen {
            let (changed, before) = RecommendedSettings.apply(changes, to: game)
            guard !before.isEmpty else { continue }
            save(changed)
            state.saved.removeAll { $0.gameID == game.id }
            state.saved.append(.init(gameID: game.id, gameName: game.name, before: before))
            changedGames.append(game)
        }
        state.applied = !state.saved.isEmpty
        state.declined = false
        changeThread(ref) {
            $0.setState(state, of: message)
            if card.sendAfter == true { $0.sendAfterRun = Array(Set(($0.sendAfterRun ?? []) + changedGames.map(\.id))) }
        }
        guard !changedGames.isEmpty else { return }
        tellFlake(in: ref, "Used the recommended settings for \(names(changedGames)).", action: "applied", about: message)
    }

    // MARK: Engine

    /// Switches each chosen game to the card's engine, remembering what it used. Returns the games that could not be
    /// switched at once (D3DMetal has to be added first, or that engine has no build for the game).
    @discardableResult
    func useEngine(_ message: SupportMessage, in ref: String, for chosen: [Game]) -> [Game] {
        guard let thread = thread(ref), let card = message.usableCard, let backend = card.offeredBackend, !chosen.isEmpty else { return [] }
        var state = thread.state(of: message)
        var switched: [Game] = [], waiting: [Game] = []
        for game in chosen where game.graphics.backend != backend {
            if chooseBackend(backend, for: game) != nil {
                state.saved.removeAll { $0.gameID == game.id }
                state.saved.append(.init(gameID: game.id, gameName: game.name, backend: game.graphics.backend.rawValue, runtimeID: game.runtimeID))
                switched.append(game)
            } else {
                waiting.append(game)
            }
        }
        state.applied = !state.saved.isEmpty
        state.declined = false
        changeThread(ref) {
            $0.setState(state, of: message)
            if card.sendAfter == true { $0.sendAfterRun = Array(Set(($0.sendAfterRun ?? []) + switched.map(\.id))) }
        }
        if !switched.isEmpty {
            tellFlake(in: ref, "Switched \(names(switched)) to \(backend.shortName).", action: "applied", about: message)
        }
        return waiting
    }

    // MARK: Undo

    /// Puts back what a settings or engine card changed.
    func revert(_ message: SupportMessage, in ref: String) {
        guard let thread = thread(ref) else { return }
        var state = thread.state(of: message)
        var restored: [String] = []
        for saved in state.saved {
            guard let game = game(saved.gameID) else { continue }
            if let before = saved.before {
                save(RecommendedSettings.revert(before, in: game))
                restored.append(game.name)
            } else if let raw = saved.backend, let backend = GraphicsBackendKind(rawValue: raw) {
                // The engine build it used before, when that build is still here; else the same engine on today's.
                if let runtimeID = saved.runtimeID, runtimeID != game.runtimeID, let runtime = runtimes.first(where: { $0.id == runtimeID }) {
                    _ = switchBackend(backend, runtime: runtime, for: game)
                } else if chooseBackend(backend, for: game) == nil {
                    continue
                }
                restored.append(game.name)
            }
        }
        let ids = Set(state.saved.map(\.gameID))
        state.applied = false
        state.saved = []
        changeThread(ref) {
            $0.setState(state, of: message)
            $0.sendAfterRun = ($0.sendAfterRun ?? []).filter { !ids.contains($0) }
        }
        guard !restored.isEmpty else { return }
        tellFlake(in: ref, "Put \(ListFormatter.localizedString(byJoining: restored)) back as it was.", action: "reverted", about: message)
    }

    func decline(_ message: SupportMessage, in ref: String, _ declined: Bool = true) {
        guard let thread = thread(ref) else { return }
        var state = thread.state(of: message)
        state.declined = declined
        changeThread(ref) { $0.setState(state, of: message) }
    }

    /// A line in the conversation saying a box was used or undone, so Flake knows what the game now runs with.
    private func tellFlake(in ref: String, _ text: String, action: String, about message: SupportMessage) {
        guard let thread = thread(ref), !thread.closed else { return }
        Task { await sendReply(text, card: SupportCard(type: .event, action: action, about: message.id), in: thread) }
    }

    // MARK: Diagnostics

    /// Sends the game's diagnostics into the conversation: Flake asked for them there, the person clicked Send.
    func sendDiagnostics(_ message: SupportMessage, in ref: String, for game: Game) {
        sendDiagnostics(for: game, note: "Sent from a request by Flake in a conversation.", sentBy: .player, into: ref) { [weak self] ok in
            guard ok, let self, let thread = self.thread(ref) else { return }
            var state = thread.state(of: message)
            state.sent = true
            self.changeThread(ref) { $0.setState(state, of: message) }
        }
    }

    /// The games whose next run sends diagnostics into a conversation, for the line under a used card.
    func sendsAfterRun(_ thread: SupportThread) -> [Game] {
        (thread.sendAfterRun ?? []).compactMap { game($0) }
    }

    func stopSendingAfterRun(in ref: String) {
        changeThread(ref) { $0.sendAfterRun = nil }
    }

    /// A game closed: diagnostics the person agreed to send after this run go out, and replies that waited are fetched.
    func runEndedForConversations(_ gameID: UUID) {
        if let game = game(gameID) {
            for thread in supportThreads where !thread.closed && (thread.sendAfterRun ?? []).contains(gameID) {
                changeThread(thread.ref) { $0.sendAfterRun = ($0.sendAfterRun ?? []).filter { $0 != gameID } }
                sendDiagnostics(for: game, note: "Sent after the first run with the change Flake suggested; the player agreed to this on the card.",
                                sentBy: .automatic, into: thread.ref)
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            await self?.checkForRepliesIfDue()
        }
    }

    // MARK: Alloy's own switches

    func isOn(_ item: AppSwitch) -> Bool { item.isOn(in: settings) }

    /// Sets one of Alloy's own switches from a card. (Advanced diagnostics is switched on only through its question:
    /// the card opens the same one Settings does.)
    func set(_ item: AppSwitch, to on: Bool) {
        item.set(on, in: &settings)
        saveSettings()
    }

    func isOn(_ setting: GameSetting, for game: Game) -> Bool {
        if case .bool(let on) = setting.value(in: game) { return on }
        return false
    }

    func set(_ setting: GameSetting, to on: Bool, for game: Game) {
        var changed = game
        if setting.set(.bool(on), in: &changed) { save(changed) }
    }
}
