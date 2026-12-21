import Foundation
import Testing
@testable import AlloyCore

/// Conversations with Flake in 3.0.3: several at once, boxes in messages, and how often Alloy asks for answers.
@Suite struct SupportCardsTests {
    private func game() -> Game { Game(name: "G", folder: URL(fileURLWithPath: "/tmp/g"), executableRelativePath: "g.exe") }

    @Test func aChatAndAReportWithTheSameNumberStayApart() {
        var threads = [SupportThread(id: 7, key: "k", game: "A", gameID: nil),
                       SupportThread(id: 7, key: "k", game: "", gameID: nil, kind: .chat)]
        #expect(threads.map(\.ref) == ["r7", "c7"])
        #expect(threads[1].title == "Flake" && threads[0].title == "Flake about A")
        let result = SupportReplies.CheckResult(threads: [
            .init(id: 7, kind: "chat", messages: [SupportMessage(id: 1, from: "flake", body: "Hello", createdAt: "2026-12-18T10:00:00.000Z")]),
        ], closed: [], closedChats: nil)
        #expect(SupportReplies.merge(result, into: &threads) == 1)
        #expect(threads[0].messages.isEmpty && threads[1].messages.count == 1)
        #expect(threads[1].preview == "Hello")
    }

    @Test func anOlderServerCannotCloseAConversationItAnsweredFor() {
        // A server from before 3.0.3 reads a chat's number as a report's and lists it as closed.
        var threads = [SupportThread(id: 3, key: "k", game: "A", gameID: nil), SupportThread(id: 4, key: "k", game: "", gameID: nil, kind: .chat)]
        let result = SupportReplies.CheckResult(threads: [.init(id: 3, kind: nil, messages: [])], closed: [3, 4])
        SupportReplies.merge(result, into: &threads)
        #expect(!threads[0].closed && !threads[1].closed)
        SupportReplies.merge(SupportReplies.CheckResult(threads: [], closed: [], closedChats: [4]), into: &threads)
        #expect(!threads[0].closed && threads[1].closed)
    }

    @Test func alloyAsksOftenWhileSomeoneIsWaitingAndNeverDuringAGame() {
        let now = Date()
        let fresh = SupportThread(id: 1, key: "k", game: "A", gameID: nil, sentAt: now.addingTimeInterval(-600))
        let old = SupportThread(id: 2, key: "k", game: "B", gameID: nil, sentAt: now.addingTimeInterval(-3 * 86_400))
        #expect(SupportReplies.interval(for: [], messagesOpen: false, now: now) == 1800)
        #expect(SupportReplies.interval(for: [fresh, old], messagesOpen: false, now: now) == 120)
        #expect(SupportReplies.interval(for: [old], messagesOpen: false, now: now) == 900)
        #expect(SupportReplies.interval(for: [old], messagesOpen: true, now: now) == 20)
        // Three hours was the wait before 3.0.3: every case is now well under it.
        #expect(SupportReplies.interval(for: [old], messagesOpen: false, now: now) < 3 * 3600)
        #expect(SupportReplies.mayCheck(gameRunning: false, lastCheck: nil, interval: 120, now: now))
        #expect(SupportReplies.mayCheck(gameRunning: false, lastCheck: now.addingTimeInterval(-121), interval: 120, now: now))
        #expect(!SupportReplies.mayCheck(gameRunning: false, lastCheck: now.addingTimeInterval(-60), interval: 120, now: now))
        #expect(!SupportReplies.mayCheck(gameRunning: true, lastCheck: nil, interval: 120, now: now))
        #expect(!SupportReplies.mayCheck(gameRunning: true, lastCheck: now.addingTimeInterval(-86_400), interval: 20, now: now))
    }

    @Test func aMessageSurvivesABoxThisAlloyCannotRead() throws {
        let json = #"{"id":5,"from":"flake","body":"Try this","createdAt":"2026-12-18T10:00:00.000Z","card":{"type":"hologram","depth":3}}"#
        let message = try JSONDecoder().decode(SupportMessage.self, from: Data(json.utf8))
        #expect(message.body == "Try this")
        #expect(message.usableCard == nil)
        let broken = #"{"id":6,"from":"flake","body":"And this","createdAt":"2026-12-18T10:00:00.000Z","card":"not a box"}"#
        #expect(try JSONDecoder().decode(SupportMessage.self, from: Data(broken.utf8)).body == "And this")
        let update = #"{"id":7,"from":"flake","body":"Update","createdAt":"2026-12-18T10:00:00.000Z","auto":true,"card":{"type":"update","version":"3.0.3"}}"#
        let decoded = try JSONDecoder().decode(SupportMessage.self, from: Data(update.utf8))
        #expect(decoded.auto == true && decoded.usableCard?.kind == .update && decoded.usableCard?.version == "3.0.3")
    }

    @Test func boxesOnlyOfferWhatAlloyAllows() {
        #expect(SupportCard(type: .setting, setting: "advancedDiagnostics").isUsable)
        #expect(SupportCard(type: .setting, setting: "dlss").isUsable)
        // Not a switch, and not a setting at all.
        #expect(!SupportCard(type: .setting, setting: "arguments").isUsable)
        #expect(!SupportCard(type: .setting, setting: "environment").isUsable)
        #expect(SupportCard(type: .engine, backend: GraphicsBackendKind.d3dMetal.rawValue).offeredBackend == .d3dMetal)
        #expect(!SupportCard(type: .engine, backend: "anything").isUsable)
        #expect(SupportCard(type: .settings, changes: ["dlss": .bool(true), "frameRateCap": .number(60)]).isUsable)
        // One value Alloy doesn't accept makes the whole box unusable: it is never half applied.
        #expect(!SupportCard(type: .settings, changes: ["dlss": .bool(true), "environment": .text("A=B")]).isUsable)
        #expect(!SupportCard(type: .settings, changes: ["frameRateCap": .number(100_000)]).isUsable)
        #expect(!SupportCard(type: .settings, changes: ["arguments": .text(String(repeating: "a", count: GameSetting.maxArguments + 1))]).isUsable)
        #expect(!SupportCard(type: .settings, changes: [:]).isUsable)
    }

    @Test func recommendedSettingsAreAppliedAndPutBackExactly() {
        var original = game()
        original.graphics.dlss = false
        original.graphics.frameRateCap = .displayMaximum
        original.arguments = ["-windowed"]
        let recommended: [String: CardValue] = ["dlss": .bool(true), "frameRateCap": .number(60), "arguments": .text("-dx11 -novid"),
                                                "metalHUD": .bool(original.graphics.metalHUD)]
        let changes = RecommendedSettings.changes(recommended, for: original)
        // What the game already has is not listed as a change.
        #expect(changes.map(\.setting) == [.dlss, .frameRateCap, .arguments])
        #expect(changes[1].before == "The display's refresh rate" && changes[1].after == "60 frames a second")
        let (changed, before) = RecommendedSettings.apply(recommended, to: original)
        #expect(changed.graphics.dlss && changed.graphics.frameRateCap == .fixed(60) && changed.arguments == ["-dx11", "-novid"])
        #expect(Set(before.keys) == ["dlss", "frameRateCap", "arguments"])
        #expect(RecommendedSettings.changes(recommended, for: changed).isEmpty)
        // The saved values survive being stored with the conversation.
        var state = CardState()
        state.applied = true
        state.saved = [.init(gameID: original.id, gameName: original.name, before: before)]
        let stored = try! JSONDecoder().decode(CardState.self, from: JSONEncoder().encode(state))
        let reverted = RecommendedSettings.revert(stored.saved[0].before ?? [:], in: changed)
        #expect(reverted.graphics.dlss == false && reverted.graphics.frameRateCap == .displayMaximum && reverted.arguments == ["-windowed"])
        #expect(reverted == original)
    }

    @Test func aBoxStateIsKeptWithItsConversation() throws {
        var thread = SupportThread(id: 1, key: "k", game: "G", gameID: nil, kind: .chat)
        let message = SupportMessage(id: 9, from: "flake", body: "Try", createdAt: "2026-12-18T10:00:00.000Z",
                                     card: SupportCard(type: .diagnostics))
        thread.messages = [message]
        #expect(!thread.state(of: message).sent)
        var state = thread.state(of: message)
        state.sent = true
        thread.setState(state, of: message)
        let stored = try JSONDecoder().decode(SupportThread.self, from: JSONEncoder().encode(thread))
        #expect(stored.state(of: message).sent && stored.isChat && stored.ref == "c1")
        // A conversation saved by Alloy before 3.0.3 has none of the new fields and still opens.
        let old = #"{"id":4,"key":"k","game":"G","sentAt":786000000,"messages":[],"seenThrough":0,"closed":false}"#
        let decoded = try JSONDecoder().decode(SupportThread.self, from: Data(old.utf8))
        #expect(decoded.ref == "r4" && decoded.cards == nil)
    }

    @Test func aNoCarriesTheKeyAndVersionButNeverTheLocalGameID() throws {
        var report = GameReport(game: "G", worked: false, review: "Crashed")
        report.replyKey = "key"
        report.alloyVersion = "3.0.3"
        report.engine = FeedbackPolicy.engineName(ofSetup: FeedbackPolicy.setup(runtimeID: "engine-1", backend: GraphicsBackendKind.dxmt.rawValue))
        report.gameID = UUID()
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(json.contains("\"replyKey\":\"key\"") && json.contains("\"alloyVersion\":\"3.0.3\""))
        #expect(json.contains("\"engine\":\"Alloy Engine\""))
        #expect(!json.contains("gameID") && !json.contains("engine-1"))
        #expect(FeedbackPolicy.engineName(ofSetup: "default|d3dMetal") == "D3DMetal")
        #expect(FeedbackPolicy.engineName(ofSetup: "nonsense") == nil)
    }
}
