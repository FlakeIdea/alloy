import Foundation
import AlloyCore

/// Replies from Flake to diagnostics sent from this Mac (`SupportThread`). Alloy asks flake.co.in only while it has an
/// open conversation: when it opens, every 3 hours while it runs, and when Messages opens.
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
        supportThreads.removeAll { $0.id == id }
        supportThreads.append(SupportThread(id: id, key: key, game: game.name, gameID: game.id))
        saveSupportThreads()
    }

    func startCheckingForReplies() {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkForReplies()
                try? await Task.sleep(for: .seconds(3 * 3600))
            }
        }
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

    /// Messages is open: everything shown counts as seen.
    func markRepliesSeen() {
        var changed = false
        for i in supportThreads.indices {
            let newest = supportThreads[i].messages.map(\.id).max() ?? 0
            if supportThreads[i].seenThrough < newest { supportThreads[i].seenThrough = newest; changed = true }
        }
        if changed { saveSupportThreads() }
    }

    /// The person's answer. Returns an explanation when it couldn't be sent.
    func sendReply(_ text: String, in thread: SupportThread) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let endpoint = SupportReplies.endpoint(from: FeedbackClient.builtInEndpoint) else {
            return "This copy of Alloy has no address to send to."
        }
        do {
            let message = try await SupportReplies.send(trimmed, in: thread, to: endpoint)
            if let i = supportThreads.firstIndex(where: { $0.id == thread.id }) {
                supportThreads[i].messages.append(message)
                supportThreads[i].seenThrough = max(supportThreads[i].seenThrough, message.id)
                saveSupportThreads()
            }
            return nil
        } catch SupportReplies.SendError.rejected(404, _) {
            if let i = supportThreads.firstIndex(where: { $0.id == thread.id }) { supportThreads[i].closed = true; saveSupportThreads() }
            return "This conversation has ended. To reach Flake, send new diagnostics or email \(Flake.supportEmail)."
        } catch SupportReplies.SendError.rejected(_, let reason?) {
            return reason.prefix(1).uppercased() + reason.dropFirst() + "."
        } catch {
            return "Alloy couldn't reach flake.co.in. Try again in a moment."
        }
    }

    /// Removes a conversation from this Mac; Alloy stops asking about it.
    func removeConversation(_ thread: SupportThread) {
        supportThreads.removeAll { $0.id == thread.id }
        saveSupportThreads()
    }
}
