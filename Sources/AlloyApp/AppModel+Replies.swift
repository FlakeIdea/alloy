import AppKit
import Foundation
import AlloyCore

/// Conversations with Flake (`SupportThread`): replies to diagnostics and answers sent from this Mac, and messages the
/// person wrote. Alloy asks flake.co.in only while it has an open conversation: when it opens, every few minutes
/// while it is open (`SupportReplies.interval`), when Messages opens and when a game closes. Never while a game runs.
extension AppModel {
    private var supportThreadsFile: URL { AppSettings.supportDirectory.appendingPathComponent("support-conversations.json") }

    /// Messages from Flake not seen yet.
    var unreadReplies: Int { supportThreads.reduce(0) { $0 + $1.unread } }

    /// The newest message from Flake not seen yet, with its conversation: what the card under Messages shows.
    var newestUnreadReply: (thread: SupportThread, message: SupportMessage)? {
        supportThreads
            .compactMap { thread in
                thread.messages.filter { $0.fromFlake && $0.id > thread.seenThrough }.max { $0.id < $1.id }.map { (thread, $0) }
            }
            .max { $0.message.id < $1.message.id }
    }

    /// Conversations worth showing: with at least one message, newest first.
    var visibleThreads: [SupportThread] {
        supportThreads.filter { !$0.messages.isEmpty }.sorted { $0.lastActivity > $1.lastActivity }
    }

    func loadSupportThreads() {
        supportThreads = JSONFileStore<[SupportThread]>(fileURL: supportThreadsFile).load(default: [])
        let before = supportThreads.count
        SupportReplies.prune(&supportThreads)
        if supportThreads.count != before { saveSupportThreads() }
    }

    func saveSupportThreads() {
        guard ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] == nil else { return }
        try? JSONFileStore<[SupportThread]>(fileURL: supportThreadsFile).save(supportThreads)
    }

    func startConversation(id: Int, key: String, game: Game) {
        supportThreads.removeAll { $0.id == id && !$0.isChat }
        supportThreads.append(SupportThread(id: id, key: key, game: game.name, gameID: game.id))
        saveSupportThreads()
    }

    func thread(_ ref: String?) -> SupportThread? { supportThreads.first { $0.ref == ref } }

    func changeThread(_ ref: String, _ change: (inout SupportThread) -> Void) {
        guard let i = supportThreads.firstIndex(where: { $0.ref == ref }) else { return }
        change(&supportThreads[i])
        saveSupportThreads()
    }

    /// A game is being played: something Alloy started is running and Alloy isn't the app in front, or what runs is a
    /// game and not just a store app left open. Alloy then leaves the network and the CPU to the game.
    var gameIsRunning: Bool {
        let running = games.filter { state(of: $0.id).isRunning }
        guard !running.isEmpty else { return false }
        if !NSApplication.shared.isActive { return true }
        return running.contains { GameStore.store(for: $0) == nil || StoreLibraryScanner.startsAGame($0) }
    }

    func startCheckingForReplies() {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkForRepliesIfDue()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    /// Asks when it is time to (`SupportReplies.interval`), and not while a game runs.
    func checkForRepliesIfDue() async {
        let interval = SupportReplies.interval(for: supportThreads, messagesOpen: showingMessages)
        guard SupportReplies.mayCheck(gameRunning: gameIsRunning, lastCheck: lastReplyCheck, interval: interval) else { return }
        await checkForReplies()
    }

    /// Fetches the open conversations. `soon`: skip if Alloy asked in the last minute (opening Messages).
    func checkForReplies(soon: Bool = false) async {
        if soon, let last = lastReplyCheck, Date().timeIntervalSince(last) < 60 { return }
        let active = supportThreads.filter { $0.isActive() }
        guard !active.isEmpty, let endpoint = SupportReplies.endpoint(from: FeedbackClient.builtInEndpoint) else { return }
        lastReplyCheck = Date()
        guard let result = await SupportReplies.check(active, at: endpoint) else { return }
        var threads = supportThreads
        SupportReplies.merge(result, into: &threads)
        if threads != supportThreads {
            supportThreads = threads
            saveSupportThreads()
        }
    }

    /// A conversation is open in Messages: what it shows counts as seen.
    func markRepliesSeen(in ref: String) {
        guard let thread = thread(ref) else { return }
        let newest = thread.messages.map(\.id).max() ?? 0
        if thread.seenThrough < newest { changeThread(ref) { $0.seenThrough = newest } }
    }

    /// The person's answer. Returns an explanation when it couldn't be sent.
    @discardableResult
    func sendReply(_ text: String, card: SupportCard? = nil, in thread: SupportThread) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let endpoint = SupportReplies.endpoint(from: FeedbackClient.builtInEndpoint) else {
            return "This copy of Alloy has no address to send to."
        }
        do {
            let message = try await SupportReplies.send(trimmed, card: card, in: thread, to: endpoint)
            changeThread(thread.ref) {
                $0.messages.append(message)
                $0.seenThrough = max($0.seenThrough, message.id)
            }
            return nil
        } catch SupportReplies.SendError.rejected(404, _) {
            changeThread(thread.ref) { $0.closed = true }
            return "This conversation has ended. To reach Flake, write a new message or email \(Flake.supportEmail)."
        } catch SupportReplies.SendError.rejected(_, let reason?) {
            return reason.prefix(1).uppercased() + reason.dropFirst() + "."
        } catch {
            return "Alloy couldn't reach flake.co.in. Try again in a moment."
        }
    }

    /// Removes a conversation from this Mac; Alloy stops asking about it.
    func removeConversation(_ thread: SupportThread) {
        supportThreads.removeAll { $0.ref == thread.ref }
        if openThread == thread.ref { openThread = nil }
        saveSupportThreads()
    }

    /// A new message to Flake that belongs to no report. Returns an explanation when it couldn't be sent.
    func startChat(_ text: String, about game: Game?) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let endpoint = SupportReplies.chatsEndpoint(from: FeedbackClient.builtInEndpoint) else {
            return "This copy of Alloy has no address to send to."
        }
        do {
            let thread = try await SupportReplies.start(trimmed, about: game, alloyVersion: Flake.displayVersion, at: endpoint)
            supportThreads.append(thread)
            saveSupportThreads()
            openThread = thread.ref
            return nil
        } catch SupportReplies.SendError.rejected(404, _), SupportReplies.SendError.rejected(405, _) {
            return "Flake's service can't take messages yet. Email \(Flake.supportEmail) instead."
        } catch SupportReplies.SendError.rejected(_, let reason?) {
            return reason.prefix(1).uppercased() + reason.dropFirst() + "."
        } catch {
            return "Alloy couldn't reach flake.co.in. Try again in a moment."
        }
    }

    /// The server opened a conversation for a "no" to "Did the game work well?". It stays out of sight until Flake
    /// writes in it; what the person wrote with the answer then shows as its first line.
    func answerOpenedConversation(_ report: GameReport, chat: Int) {
        guard let key = report.replyKey, !supportThreads.contains(where: { $0.isChat && $0.id == chat }) else { return }
        let gameID = report.gameID ?? games.first { $0.name == report.game }?.id
        supportThreads.append(SupportThread(id: chat, key: key, game: report.game, gameID: gameID, kind: .chat, opening: report.review))
        saveSupportThreads()
    }
}
