import Foundation
import Testing
@testable import AlloyCore

@Suite struct SupportRepliesTests {
    @Test func replyKeysAreRandomAndURLSafe() {
        let a = SupportReplies.newKey(), b = SupportReplies.newKey()
        #expect(a != b)
        #expect(a.count == 43)
        #expect(a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    @Test func mergeCountsOnlyNewMessagesFromFlakeAndClosesDeletedReports() {
        var threads = [SupportThread(id: 1, key: "k", game: "A", gameID: nil), SupportThread(id: 2, key: "k", game: "B", gameID: nil)]
        let first = SupportReplies.CheckResult(threads: [.init(id: 1, messages: [
            SupportMessage(id: 10, from: "flake", body: "Try Balanced", createdAt: "2026-11-30T10:00:00.000Z"),
        ])], closed: [2])
        #expect(SupportReplies.merge(first, into: &threads) == 1)
        #expect(threads[0].unread == 1)
        #expect(threads[1].closed && !threads[1].isActive())
        // The same message again, plus the player's own answer: nothing new from Flake.
        let second = SupportReplies.CheckResult(threads: [.init(id: 1, messages: first.threads[0].messages + [
            SupportMessage(id: 11, from: "player", body: "Thanks", createdAt: "2026-11-30T10:05:00.000Z"),
        ])], closed: [])
        #expect(SupportReplies.merge(second, into: &threads) == 0)
        threads[0].seenThrough = 11
        #expect(threads[0].unread == 0)
    }

    @Test func conversationsStopBeingCheckedAfter60DaysAndAreDroppedAfter180() {
        let now = Date()
        var threads = [SupportThread(id: 1, key: "k", game: "A", gameID: nil, sentAt: now.addingTimeInterval(-61 * 86_400)),
                       SupportThread(id: 2, key: "k", game: "B", gameID: nil, sentAt: now.addingTimeInterval(-181 * 86_400)),
                       SupportThread(id: 3, key: "k", game: "C", gameID: nil, sentAt: now.addingTimeInterval(-86_400))]
        #expect(!threads[0].isActive(now: now) && threads[2].isActive(now: now))
        SupportReplies.prune(&threads, now: now)
        #expect(threads.map(\.id) == [1, 3])
    }

    @Test func theReportCarriesTheReplyKeyAndTheReceiptIsRead() throws {
        let report = SupportReport(game: "G", alloyVersion: "2.1", note: "", body: "x", replyKey: "abc")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]
        #expect(json?["replyKey"] as? String == "abc")
        let receipt = try JSONDecoder().decode(SupportReport.Receipt.self, from: Data(#"{"ok":true,"id":7,"emailed":false,"replies":true}"#.utf8))
        #expect(receipt == SupportReport.Receipt(id: 7, replies: true))
    }
}

@Suite struct DiagnosticReportReadabilityTests {
    @Test func directXIsWrittenInWords() {
        #expect(DirectXUsage(rawValue: 13).description == "DirectX 9, 11 and 12")
        #expect(DirectXUsage.d3d11.description == "DirectX 11")
        #expect(DirectXUsage([]).description == "none found")
    }

    @Test func runTimeIsReadable() {
        #expect(LaunchSession.duration(4.4) == "4 s")
        #expect(LaunchSession.duration(125) == "2 min 5 s")
        #expect(LaunchSession.duration(3_780) == "1 h 3 min")
    }

    @Test func theWindowsUserFolderNamedAfterTheMacAccountIsHidden() {
        let account = LogRedactor.userFolderPattern("jane")
        let text = #"C:/users/jane/AppData/LocalLow/X/Player.log and C:\users\Jane\Documents, but not C:/users/janet/x"#
        let out = LogRedactor.redact(text, homePath: "/Users/nobody", account: account)
        #expect(out == #"C:/users/<user>/AppData/LocalLow/X/Player.log and C:\users\<user>\Documents, but not C:/users/janet/x"#)
    }

    @Test func findsUnitysPlayerLogFromTheGamesAppInfo() throws {
        let dir = TempDir()
        let exe = dir.write("game/Postcards.exe", Data())
        dir.write("game/Postcards_Data/app.info", Data("Flake Test\nPostcards\n".utf8))
        let prefix = dir.url.appendingPathComponent("prefix")
        let log = dir.write("prefix/drive_c/users/jane/AppData/LocalLow/Flake Test/Postcards/Player.log",
                            Data((1...300).map { "line \($0)" }.joined(separator: "\n").utf8))
        let found = try #require(GameOwnLog.find(executable: exe, prefix: prefix, tailLines: 150))
        #expect(found.kind == "Unity Player.log")
        #expect(found.url.standardizedFileURL == log.standardizedFileURL)
        #expect(found.lines.count == 150 && found.lines.last == "line 300")
    }

    @Test func theUnrealGamesOwnLogWinsOverTheCrashReporters() throws {
        let dir = TempDir()
        let exe = dir.write("SH2/SHProto/Binaries/Win64/SHProto-Win64-Shipping.exe", Data())
        let game = dir.write("SH2/SHProto/Saved/Logs/SHProto.log", Data("Fatal error: the reason".utf8))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30)], ofItemAtPath: game.path)
        dir.write("SH2/SHProto/Saved/Logs/CrashReportClient.log", Data("crash reporter".utf8))
        let found = try #require(GameOwnLog.find(executable: exe, prefix: nil))
        #expect(found.url.standardizedFileURL == game.standardizedFileURL)
    }

    @Test func aStoreGameFindsTheUnityLogWrittenSinceItStarted() throws {
        let dir = TempDir()
        let steam = dir.write("prefix/drive_c/Program Files (x86)/Steam/steam.exe", Data())
        let prefix = dir.url.appendingPathComponent("prefix")
        let old = dir.write("prefix/drive_c/users/jane/AppData/LocalLow/A/Old/Player.log", Data("old".utf8))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: old.path)
        dir.write("prefix/drive_c/users/jane/AppData/LocalLow/B/New/Player.log", Data("new".utf8))
        let found = try #require(GameOwnLog.find(executable: steam, prefix: prefix, since: Date().addingTimeInterval(-600)))
        #expect(found.lines == ["new"])
        // Nothing written since a start in the future: no log, rather than another game's.
        #expect(GameOwnLog.find(executable: steam, prefix: prefix, since: Date().addingTimeInterval(600)) == nil)
    }

    @Test func aStoreGameNeverGetsAnotherGamesLog() throws {
        let dir = TempDir()
        let steam = dir.write("prefix/drive_c/Program Files (x86)/Steam/steam.exe", Data())
        let prefix = dir.url.appendingPathComponent("prefix")
        // Assetto Corsa Competizione's Unreal log (project AC2), written after The Last of Us Part I was started.
        dir.write("prefix/drive_c/users/crossover/AppData/Local/AC2/Saved/Logs/AC2.log",
                  Data("LogInit: Base Directory: C:/Program Files (x86)/Steam/steamapps/common/Assetto Corsa Competizione/AC2/Binaries/Win64/\nLogKsUI: Adding Tyres".utf8))
        let since = Date().addingTimeInterval(-600)
        #expect(GameOwnLog.find(executable: steam, prefix: prefix, since: since, gameName: "The Last of Us™ Part I") == nil)
        #expect(GameOwnLog.find(executable: steam, prefix: prefix, since: since, gameName: "Assetto Corsa Competizione")?.kind == "Unreal Engine log")
    }

    @Test func oldLogsAreLeftOut() throws {
        let dir = TempDir()
        let exe = dir.write("game/Proj/Binaries/Win64/Proj-Win64-Shipping.exe", Data())
        let log = dir.write("game/Proj/Saved/Logs/Proj.log", Data("unreal".utf8))
        #expect(GameOwnLog.find(executable: exe, prefix: nil)?.kind == "Unreal Engine log")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: log.path)
        #expect(GameOwnLog.find(executable: exe, prefix: nil) == nil)
    }
}

/// Answers every request with `response`, and keeps the last request's URL and body.
final class RepliesStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var response: (Int, String) = (200, "{}")
    nonisolated(unsafe) static var lastURL: URL?
    nonisolated(unsafe) static var lastBody: Data?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastURL = request.url
        Self.lastBody = request.httpBody ?? request.httpBodyStream.map(FeedbackStubProtocol.read)
        let r = HTTPURLResponse(url: request.url!, statusCode: Self.response.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.response.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    static var session: URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [RepliesStubProtocol.self]
        return URLSession(configuration: c)
    }
}

@Suite(.serialized) struct SupportRepliesNetworkTests {
    let endpoint = URL(string: "https://flake.co.in/api/feedback/replies")!
    let thread = SupportThread(id: 7, key: "K".repeat(43), game: "G", gameID: nil)

    @Test func checkSendsOnlyNumbersAndKeysAndReadsTheAnswer() async throws {
        RepliesStubProtocol.response = (200, #"{"threads":[{"id":7,"messages":[{"id":1,"from":"flake","body":"Hi","createdAt":"2026-11-30T10:00:00.000Z"}]}],"closed":[]}"#)
        let result = try #require(await SupportReplies.check([thread], at: endpoint, session: RepliesStubProtocol.session))
        #expect(result.threads.first?.messages.first?.body == "Hi")
        let sent = try JSONSerialization.jsonObject(with: try #require(RepliesStubProtocol.lastBody)) as? [String: [[String: Any]]]
        #expect(sent?["threads"]?.first?.keys.sorted() == ["id", "key"])
    }

    @Test func aReplyGoesToSendAndComesBackAsAMessage() async throws {
        RepliesStubProtocol.response = (201, #"{"ok":true,"message":{"id":2,"from":"player","body":"Thanks","createdAt":"2026-11-30T10:01:00.000Z"}}"#)
        let message = try await SupportReplies.send("  Thanks ", in: thread, to: endpoint, session: RepliesStubProtocol.session)
        #expect(message.id == 2 && !message.fromFlake)
        #expect(RepliesStubProtocol.lastURL?.path == "/api/feedback/replies/send")
        RepliesStubProtocol.response = (404, #"{"error":"no such conversation"}"#)
        await #expect(throws: SupportReplies.SendError.rejected(404, "no such conversation")) {
            try await SupportReplies.send("x", in: thread, to: endpoint, session: RepliesStubProtocol.session)
        }
    }
}

private extension String { func `repeat`(_ n: Int) -> String { String(repeating: self, count: n) } }
