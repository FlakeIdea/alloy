import AppKit
import Foundation
import AlloyCore

/// A quiet question along the bottom of the window. Nothing happens unless the person clicks its button.
struct Nudge: Identifiable, Equatable, Codable {
    enum Kind: String, Codable { case oldEngines, removeEnvironment, missingGame, crashing, directX12, done }
    /// Stable per question, so a dismissed one isn't asked again this session.
    let id: String
    let kind: Kind
    let title: String
    let message: String
    let action: String
    var gameID: UUID? = nil
    var prefixID: UUID? = nil
    var engineIDs: [String] = []
}

/// Diagnostics sent to Flake from the Diagnostics page.
enum DiagnosticsSendState: Equatable {
    case sending, sent, failed(String)
}

extension AppModel {
    // MARK: Nudges

    func show(_ nudge: Nudge) {
        guard !answeredNudges.contains(nudge.id), !nudges.contains(where: { $0.id == nudge.id }),
              !messages.contains(where: { $0.id == nudge.id }) else { return }
        nudges.append(nudge)
    }

    /// Not Now: the question leaves the bottom of the window and waits under Messages from Alloy.
    func dismiss(_ nudge: Nudge) {
        nudges.removeAll { $0.id == nudge.id }
        guard nudge.kind != .done else { return }
        keepForLater(nudge)
        saveMessages()
    }

    func accept(_ nudge: Nudge) {
        answeredNudges.insert(nudge.id)
        nudges.removeAll { $0.id == nudge.id }
        if messages.contains(where: { $0.id == nudge.id }) {
            messages.removeAll { $0.id == nudge.id }
            saveMessages()
        }
        switch nudge.kind {
        case .oldEngines:
            removeOldEngines(nudge.engineIDs)
        case .removeEnvironment:
            if let prefix = prefix(nudge.prefixID) { trashPrefix(prefix) }
        case .missingGame:
            guard let game = game(nudge.gameID) else { return }
            let environment = unsharedEnvironment(of: game)
            removeKeepingEnvironment(game)
            if let environment { trashPrefix(environment) }
        case .crashing:
            guard let game = game(nudge.gameID) else { return }
            let count = failedStarts[game.id] ?? CrashStreak.threshold
            sendDiagnostics(for: game, note: "Sent from Alloy's suggestion after \(game.name) didn't open \(count) times in a row.",
                            emailIfOffline: true)
        case .directX12:
            acceptDirectX12(nudge.gameID)
        case .done:
            break
        }
    }

    // MARK: A game that keeps crashing

    func recordRun(of gameID: UUID, ended state: LaunchState, ranFor seconds: TimeInterval) {
        let result = CrashStreak.record(state, ranFor: seconds, count: failedStarts[gameID] ?? 0)
        failedStarts[gameID] = result.count
        guard result.suggest, let game = game(gameID) else { return }
        // Asked again on the next streak, not twice for the same one.
        answeredNudges.remove("crashing:\(gameID.uuidString)")
        messages.removeAll { $0.id == "crashing:\(gameID.uuidString)" }
        show(Nudge(id: "crashing:\(gameID.uuidString)", kind: .crashing, title: "\(game.name) keeps crashing",
                   message: CrashStreak.message, action: "Send Diagnostics Report", gameID: gameID))
    }

    /// A short line that goes away by itself.
    func showDone(_ title: String, _ message: String) {
        let nudge = Nudge(id: "done:\(UUID().uuidString)", kind: .done, title: title, message: message, action: "")
        nudges.insert(nudge, at: 0)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.nudges.removeAll { $0.id == nudge.id }
        }
    }

    // MARK: Old game engines

    /// Runs after every look for engines: applies a graphics path waiting for its engine, and offers to delete
    /// engine builds a newer one replaces.
    func runtimesChanged() {
        fixStoreGameGraphicsPaths()
        addKeptD3DMetalToNewEngines()
        if let pending = pendingBackendSwitch {
            // The game's own engine first (where D3DMetal was just added), then the newest one that has the path.
            let usable = runtimes.filter { backend.capabilities(of: $0).status(of: pending.kind).isUsable }
            if let game = game(pending.gameID),
               let runtime = usable.first(where: { $0.id == runtime(for: game)?.id }) ?? usable.last {
                pendingBackendSwitch = nil
                // A frame-generation game also gets its DirectX 12 path and DLSS → MetalFX turned on.
                if pending.kind == .d3dMetal, let traits = traits[game.id],
                   let choice = frameGenerationChoice(for: game, traits: traits), choice.runtime?.id == runtime.id {
                    applyUpgrade(choice, to: game)
                } else {
                    switchBackend(pending.kind, runtime: runtime, for: game)
                }
            } else if !importingD3DMetal {
                pendingBackendSwitch = nil
            }
        }
        pruneMessages()
        offerToRemoveOldEngines()
    }

    /// Engine builds that the newest one replaces, minus the ones the person chose to keep.
    var supersededEngines: [WineRuntime] {
        replacedEngines.filter { !settings.keptEngines.contains($0.id) }
    }

    func offerToRemoveOldEngines() {
        let old = supersededEngines
        guard !old.isEmpty, engineProgress == nil,
              let newest = EngineUpdate.newer(than: old[0], among: runtimes, managedDirectory: runtimesDirectory) else { return }
        let ids = old.map(\.id).sorted()
        // A message about an earlier set of old builds is out of date now.
        if messages.contains(where: { $0.kind == .oldEngines && $0.engineIDs != ids }) {
            messages.removeAll { $0.kind == .oldEngines && $0.engineIDs != ids }
            saveMessages()
        }
        let bytes = old.reduce(Int64(0)) { $0 + Self.folderSize($1.root.deletingLastPathComponent()) }
        let size = bytes > 0 ? " (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))" : ""
        let using = ownPrefixes.filter { p in ids.contains(p.runtimeID ?? "") }.count
        let name = Self.shortEngineName(newest)
        let moves = using == 0 ? "" : using == 1 ? " The environment on an older build moves to \(name) with its games and saves."
            : " The \(using) environments on older builds move to \(name) with their games and saves."
        show(Nudge(id: "engines:" + ids.joined(separator: ","), kind: .oldEngines,
                   title: old.count == 1 ? "Delete the older game engine?" : "Delete \(old.count) older game engines?",
                   message: "\(name) of the game engine is installed, so the older \(old.count == 1 ? "build isn't" : "builds aren't") needed\(size).\(moves)",
                   action: "Delete Old", engineIDs: ids))
    }

    /// Moves environments and games off the old builds onto the newest, then moves the old builds to the Trash.
    /// Only engines from Alloy's own packages, inside Alloy's Runtimes folder, are ever removed.
    func removeOldEngines(_ ids: [String]) {
        let old = runtimes.filter { ids.contains($0.id) }
        guard let first = old.first, let newest = EngineUpdate.newer(than: first, among: runtimes, managedDirectory: runtimesDirectory) else { return }
        let affected = ownPrefixes.filter { ids.contains($0.runtimeID ?? "") }
        if let busy = affected.first(where: isRunning(in:)) {
            alert = AlertItem(title: "Close what's running in \(busy.name) first",
                              message: "Quit the games and store apps running on the older game engine, then delete it.")
            answeredNudges.remove("engines:" + ids.joined(separator: ","))
            return
        }
        for prefix in affected {
            var p = prefix
            p.runtimeID = newest.id
            // Wine refreshes the environment for the new build when a game next starts in it (`needsWineUpdate`).
            do { try prefixManager.update(p) } catch { report(error, title: "Could not update \(prefix.name)"); return }
        }
        for game in games where ids.contains(game.runtimeID ?? "") {
            var g = game
            g.runtimeID = nil
            save(g)
        }
        if let id = settings.defaultRuntimeID, ids.contains(id) { settings.defaultRuntimeID = newest.id }
        refreshPrefixes()
        let managed = runtimesDirectory.standardizedFileURL.path + "/"
        var failed: [String] = []
        for runtime in old {
            let folder = runtime.root.deletingLastPathComponent().standardizedFileURL
            guard folder.path.hasPrefix(managed), EngineUpdate.marker(of: runtime) != nil else { continue }
            do { try FileManager.default.trashItem(at: folder, resultingItemURL: nil) }
            catch { failed.append(runtime.displayName) }
        }
        settings.keptEngines.removeAll { ids.contains($0) }
        saveSettings()
        if !failed.isEmpty {
            alert = AlertItem(title: "Some engines weren't deleted", message: "\(failed.joined(separator: ", ")) couldn't be moved to the Trash.")
        }
    }

    /// "Build 10" from "Alloy Game Engine (DXMT 0.80) · build 10 · Wine 11.0".
    static func shortEngineName(_ runtime: WineRuntime) -> String {
        if let range = runtime.displayName.range(of: #"build \d+"#, options: .regularExpression) {
            return runtime.displayName[range].capitalized
        }
        return runtime.displayName
    }

    nonisolated static func folderSize(_ url: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Environments left behind

    enum EnvironmentReason { case removed, missing }

    /// The game's own environment: one of Alloy's that no other library entry uses.
    func unsharedEnvironment(of game: Game) -> WinePrefix? {
        guard let prefix = prefix(game.prefixID),
              !games.contains(where: { $0.id != game.id && $0.prefixID == prefix.id }) else { return nil }
        return prefix
    }

    func offerToRemoveEnvironment(of game: Game, because reason: EnvironmentReason) {
        guard let prefix = unsharedEnvironment(of: game) ?? prefix(game.prefixID).flatMap({ p in
            // Already removed from the library: the environment is unused when no game is left in it.
            games.contains { $0.prefixID == p.id } ? nil : p
        }) else { return }
        show(Nudge(id: "env:\(prefix.id.uuidString)", kind: .removeEnvironment,
                   title: "Delete \(game.name)'s environment too?",
                   message: "“\(prefix.name)” is still on this Mac with Windows files and any saves kept in it. Alloy backs up the saves, then moves it to the Trash.",
                   action: "Move to Trash", gameID: game.id, prefixID: prefix.id))
    }

    /// Games whose folder is gone (deleted or moved). A folder on a disk that isn't plugged in doesn't count.
    func checkMissingGames() {
        pruneMessages()
        let fm = FileManager.default
        for game in games where !fm.fileExists(atPath: game.folder.path) {
            let parts = game.folder.standardizedFileURL.pathComponents
            if parts.count > 2, parts[1] == "Volumes", !fm.fileExists(atPath: "/Volumes/\(parts[2])") { continue }
            let environment = unsharedEnvironment(of: game)
            show(Nudge(id: "missing:\(game.id.uuidString)", kind: .missingGame,
                       title: "\(game.name)'s folder is gone",
                       message: environment == nil ? "Remove it from Alloy?"
                           : "Remove it from Alloy and move its environment “\(environment!.name)” to the Trash? Alloy backs up the saves first.",
                       action: "Remove", gameID: game.id, prefixID: environment?.id))
        }
    }

    // MARK: Artwork

    /// Looks a game's banner and box art up on Steam's store, once, when "Find game artwork online" is on.
    func lookUpArtwork(for game: Game) {
        guard settings.findArtworkOnline, !fetchingArtwork.contains(game.id), !game.isApp,
              GameStore.store(for: game) == nil || StoreLibraryScanner.startsAGame(game),
              !OnlineArtwork.wasLookedUp(game.id, supportDirectory: AppSettings.supportDirectory) else { return }
        fetchingArtwork.insert(game.id)
        let name = game.name, id = game.id, steamID = CoverArt.steamAppID(of: game).flatMap(Int.init)
        Task { [weak self] in
            _ = await OnlineArtwork.fetch(name: name, steamAppID: steamID, gameID: id, supportDirectory: AppSettings.supportDirectory)
            guard let self else { return }
            self.fetchingArtwork.remove(id)
            self.covers[id] = nil
            self.objectWillChange.send()
        }
    }

    // MARK: Graphics path, in one place

    /// Every graphics path a game can be put on: the ones its engine has, the ones another installed engine has, and
    /// D3DMetal when it can still be added from Apple's Game Porting Toolkit.
    enum BackendOption: Equatable { case here, otherEngine(WineRuntime), addD3DMetal }

    func backendOptions(for game: Game) -> [(kind: GraphicsBackendKind, option: BackendOption)] {
        let caps = capabilities(for: game)
        var out: [(GraphicsBackendKind, BackendOption)] = GraphicsBackendKind.allCases
            .filter { caps?.status(of: $0).isUsable == true }.map { ($0, .here) }
        // D3DMetal added beside the game's own engine keeps its environment (and a store game its store's), which
        // beats moving it onto the older Wine that comes with Apple's toolkit.
        let addHere = SystemCheck.isAppleSilicon && !out.contains(where: { $0.0 == .d3dMetal })
            && runtime(for: game).map { D3DMetalCompanion.canHave($0, managedRuntimesDirectory: runtimesDirectory) } == true
        // A store game stays in its store's environment, so other engines' paths aren't offered to it.
        let isStoreGame = StoreGameHome.home(of: game, among: ownPrefixes) != nil
        for other in backendsInOtherRuntimes(for: game) where !isStoreGame && !(addHere && other.kind == .d3dMetal) {
            out.append((other.kind, .otherEngine(other.runtime)))
        }
        if !out.contains(where: { $0.0 == .d3dMetal }), SystemCheck.isAppleSilicon { out.append((.d3dMetal, .addD3DMetal)) }
        return out
    }

    /// Puts the game on a graphics path straight away. One in another engine gets the game its own environment on that
    /// engine (set up when it next starts); D3DMetal not yet on this Mac is added from Apple's toolkit first.
    @discardableResult
    func chooseBackend(_ kind: GraphicsBackendKind, for game: Game) -> Game? {
        guard let option = backendOptions(for: game).first(where: { $0.kind == kind })?.option else { return nil }
        switch option {
        case .here:
            var g = game
            g.graphics.backend = kind
            save(g)
            return g
        case .otherEngine(let runtime):
            return switchBackend(kind, runtime: runtime, for: game)
        case .addD3DMetal:
            pendingBackendSwitch = (game.id, kind)
            // Added before (for an engine since replaced): Alloy's own copy is used, without asking for the toolkit again.
            if let engine = runtime(for: game), D3DMetalCompanion.canHave(engine, managedRuntimesDirectory: runtimesDirectory),
               let kept = D3DMetalImporter.keptCopy(supportDirectory: AppSettings.supportDirectory) {
                addD3DMetal(kept, to: [engine], alreadyKept: true)
            } else {
                importD3DMetal()
            }
            return nil
        }
    }

    // MARK: Counting Macs

    /// Adds this Mac to today's count, once a day, without anything that identifies it. Settings › Count my Mac.
    func countUseIfDue() {
        guard settings.countActiveUse, let endpoint = UsageCount.endpoint(from: FeedbackClient.builtInEndpoint) else { return }
        let store = JSONFileStore<UsageCount.Memory>(fileURL: AppSettings.supportDirectory.appendingPathComponent("usage-count.json"))
        var memory = store.load(default: UsageCount.Memory())
        guard let ping = UsageCount.due(memory: memory, version: Flake.version) else { return }
        Task.detached {
            guard await UsageCount.send(ping, to: endpoint) else { return }
            UsageCount.record(into: &memory)
            try? store.save(memory)
        }
    }

    // MARK: Sending diagnostics

    /// What "Send to Alloy" sends for a game, shown in full under Preview first.
    func supportReport(for game: Game, note: String) -> SupportReport {
        let runtime = runtime(for: game)
        let prefix = prefix(game.prefixID)
        let report = DiagnosticReport(game: game, runtime: runtime, prefix: prefix, state: states[game.id],
                                      findings: findings[game.id] ?? DiagnosticService.preflight(game: game, runtime: runtime, prefix: prefix),
                                      log: fullLog(for: game.id))
        let gameLog = GameOwnLog.find(executable: game.executableURL, prefix: prefix?.path, since: game.lastPlayed)
        let body = SupportReport.compose(report: report, alloyVersion: Flake.displayVersion, traits: traits[game.id] ?? scans.saved(for: game),
                                         runtime: runtime, prefix: prefix, graphics: game.graphics, gameLog: gameLog)
        return SupportReport(game: game.name, alloyVersion: Flake.displayVersion, note: note, body: body)
    }

    func sendDiagnostics(for game: Game, note: String, emailIfOffline: Bool = false) {
        var report = supportReport(for: game, note: note)
        let key = SupportReplies.newKey()
        report.replyKey = key
        diagnosticsSent[game.id] = .sending
        Task { [weak self] in
            do {
                let receipt = try await report.send(to: SupportReport.endpoint(from: FeedbackClient.builtInEndpoint))
                if let id = receipt.id, receipt.replies == true { self?.startConversation(id: id, key: key, game: game) }
                self?.diagnosticsSent[game.id] = .sent
                if emailIfOffline { self?.showDone("Thank you", "\(game.name)'s diagnostics reached Flake. If Flake replies, you'll find it under Messages.") }
            } catch {
                if emailIfOffline { self?.emailDiagnostics(for: game, note: note) }
                self?.diagnosticsSent[game.id] = .failed(error as? SupportReport.SendError == .noAddress
                    ? "This copy of Alloy has no address to send to."
                    : "Alloy couldn't reach flake.co.in. You can send it by email instead.")
            }
        }
    }

    /// The fallback: a new email to support with the report attached, in the person's Mail app.
    func emailDiagnostics(for game: Game, note: String) {
        let report = supportReport(for: game, note: note)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Alloy diagnostics – \(game.name.replacingOccurrences(of: "/", with: "-")).md")
        try? report.body.write(to: file, atomically: true, encoding: .utf8)
        let text = "\(report.note.isEmpty ? "" : report.note + "\n\n")Alloy \(report.alloyVersion), \(game.name). The diagnostic report is attached."
        if let service = NSSharingService(named: .composeEmail) {
            service.recipients = [Flake.supportEmail]
            service.subject = "Alloy diagnostics: \(game.name)"
            service.perform(withItems: [text, file])
        } else {
            NSWorkspace.shared.open(Flake.email(subject: "Alloy diagnostics: \(game.name)", body: text))
        }
    }
}
