import Foundation
import AlloyCore

/// What's saved in messages.json: questions put off with Not Now.
private struct SavedMessages: Codable {
    var messages: [Nudge] = []
    var questions: [PendingFeedback] = []
}

extension AppModel {
    /// Agreed to an earlier version of the terms (so this is an update, not a first run).
    var acceptedOlderTerms: Bool { (settings.acceptedTermsVersion ?? 0) > 0 && (settings.acceptedTermsVersion ?? 0) < Terms.version }

    /// Questions waiting under Messages from Alloy.
    var messageCount: Int { messages.count + waitingQuestions.count + unreadReplies }

    private var messagesFile: URL { AppSettings.supportDirectory.appendingPathComponent("messages.json") }

    func loadMessages() {
        let saved = JSONFileStore<SavedMessages>(fileURL: messagesFile).load(default: SavedMessages())
        messages = saved.messages
        waitingQuestions = saved.questions
        pruneMessages()
    }

    func saveMessages() {
        // The screenshot mode works on the person's real library, so it must not change what's saved.
        guard ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] == nil else { return }
        try? JSONFileStore<SavedMessages>(fileURL: messagesFile)
            .save(SavedMessages(messages: messages, questions: waitingQuestions))
    }

    func keepForLater(_ nudge: Nudge) {
        messages.removeAll { $0.id == nudge.id }
        messages.insert(nudge, at: 0)
    }

    func keepForLater(_ question: PendingFeedback) {
        var question = question
        question.opensReview = false
        waitingQuestions.removeAll { $0.gameID == question.gameID }
        waitingQuestions.insert(question, at: 0)
        // Only the most recent few games are worth asking about.
        if waitingQuestions.count > 8 { waitingQuestions.removeLast(waitingQuestions.count - 8) }
    }

    /// The other answer to a message: keep the engines, the environment or the game, or just clear it.
    func decline(_ nudge: Nudge) {
        answeredNudges.insert(nudge.id)
        nudges.removeAll { $0.id == nudge.id }
        messages.removeAll { $0.id == nudge.id }
        saveMessages()
        // Play Anyway: the game that was about to start, starts.
        if nudge.kind == .installEngine, !nudge.isRequiredEngine, let game = game(nudge.gameID) { requestLaunch(game); return }
        if nudge.kind == .oldEngines {
            // Asked again only when an even newer engine arrives.
            settings.keptEngines = Array(Set(settings.keptEngines + nudge.engineIDs)).sorted()
            try? JSONFileStore<AppSettings>(fileURL: AppSettings.supportDirectory.appendingPathComponent("settings.json")).save(settings)
        }
    }

    /// Clears a game question without sending anything.
    func decline(_ question: PendingFeedback) {
        waitingQuestions.removeAll { $0.id == question.id }
        saveMessages()
    }

    static func declineLabel(for kind: Nudge.Kind, count: Int = 1) -> String {
        switch kind {
        case .oldEngines: count == 1 ? "Keep It" : "Keep Them"
        case .removeEnvironment: "Keep It"
        case .missingGame: "Keep in Library"
        case .directX12, .tryD3DMetal, .videoMemory, .alloyEngineFailed, .useAlloyEngine: "Not Now"
        case .installEngine: "Play Anyway"
        case .crashing, .done: "Dismiss"
        }
    }

    /// Drops messages about things that are gone: a removed game or environment, a deleted engine, a folder that's back.
    func pruneMessages() {
        let before = messages.count + waitingQuestions.count
        let fm = FileManager.default
        messages.removeAll { message in
            switch message.kind {
            case .oldEngines:
                return !runtimes.isEmpty && !message.engineIDs.allSatisfy { id in runtimes.contains { $0.id == id } }
            case .removeEnvironment:
                return prefix(message.prefixID) == nil
            case .missingGame:
                guard let game = game(message.gameID) else { return true }
                return fm.fileExists(atPath: game.folder.path)
            case .crashing:
                return game(message.gameID) == nil
            case .directX12:
                // Gone with the game, or answered by a switch made another way.
                return game(message.gameID).map { runsDirectX12($0) } ?? true
            case .videoMemory:
                return game(message.gameID) == nil
            case .tryD3DMetal, .alloyEngineFailed:
                return game(message.gameID).map { $0.graphics.backend == .d3dMetal } ?? true
            case .useAlloyEngine:
                // Gone with the game, moved to Alloy Engine another way, or no longer one to offer it to.
                return game(message.gameID).map { $0.graphics.backend == .dxmt || !mayOfferAlloyEngine($0) } ?? true
            case .installEngine:
                return true
            case .done:
                return true
            }
        }
        waitingQuestions.removeAll { game($0.gameID) == nil }
        if messages.count + waitingQuestions.count != before { saveMessages() }
    }
}
