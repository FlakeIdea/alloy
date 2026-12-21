import Foundation
import Testing
@testable import AlloyCore

/// Answers a request with the next status code in `statuses`, and records each request body.
final class FeedbackStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var statuses: [Int] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status: Int? = Self.lock.withLock {
            Self.bodies.append(request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data())
            return Self.statuses.isEmpty ? nil : Self.statuses.removeFirst()
        }
        guard let status else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func read(_ stream: InputStream) -> Data {
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
        return data
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FeedbackStubProtocol.self]
        return URLSession(configuration: configuration)
    }
}

@Suite(.serialized) struct GameFeedbackTests {
    @Test func reportsAreTrimmedAndOnlyKeepAReviewWhenTheGameDidNotWork() {
        let bad = GameReport(game: "  Half-Life 2 \n", worked: false, review: "  Crashes on the first loading screen.  ")
        #expect(bad.game == "Half-Life 2")
        #expect(bad.review == "Crashes on the first loading screen.")
        #expect(GameReport(game: "Portal", worked: true, review: "ignored").review == nil)
        #expect(GameReport(game: "Portal", worked: false, review: "   ").review == nil)
        let long = GameReport(game: String(repeating: "g", count: 500), worked: false, review: String(repeating: "r", count: 5000))
        #expect(long.game.count == GameReport.maxGameLength)
        #expect(long.review?.count == GameReport.maxReviewLength)
    }

    @Test func asksOncePerGameAndSetup() {
        let game = UUID()
        let setup = FeedbackPolicy.setup(runtimeID: "alloy-dxmt-0.80-cx26.3-10", backend: "dxmt")
        var memory = FeedbackMemory()
        #expect(FeedbackPolicy.shouldAsk(enabled: true, isStoreApp: false, gameID: game, setup: setup, memory: memory))
        #expect(!FeedbackPolicy.shouldAsk(enabled: false, isStoreApp: false, gameID: game, setup: setup, memory: memory))
        #expect(!FeedbackPolicy.shouldAsk(enabled: true, isStoreApp: true, gameID: game, setup: setup, memory: memory))
        FeedbackPolicy.record(gameID: game, setup: setup, in: &memory)
        #expect(!FeedbackPolicy.shouldAsk(enabled: true, isStoreApp: false, gameID: game, setup: setup, memory: memory))
        let newEngine = FeedbackPolicy.setup(runtimeID: "alloy-dxmt-0.80-cx26.3-11", backend: "dxmt")
        #expect(FeedbackPolicy.shouldAsk(enabled: true, isStoreApp: false, gameID: game, setup: newEngine, memory: memory))
        #expect(FeedbackPolicy.shouldAsk(enabled: true, isStoreApp: false, gameID: UUID(), setup: setup, memory: memory))
    }

    @Test func memoryRoundTripsThroughItsFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var memory = FeedbackMemory()
        FeedbackPolicy.record(gameID: UUID(), setup: "rt|dxmt", in: &memory)
        memory.outbox = [GameReport(game: "Portal", worked: false, review: "No sound")]
        let store = JSONFileStore<FeedbackMemory>(fileURL: file)
        try store.save(memory)
        #expect(store.load(default: FeedbackMemory()) == memory)
        // A plain JSON object, readable and editable by hand.
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        #expect(saved?["answered"] is [String: String])
    }

    @Test func onlySendsToHTTPSOrThisMac() {
        #expect(FeedbackClient.allowedEndpoint("https://flake.co.in/api/feedback") != nil)
        #expect(FeedbackClient.allowedEndpoint("http://127.0.0.1:8787/api/feedback") != nil)
        #expect(FeedbackClient.allowedEndpoint("http://flake.co.in/api/feedback") == nil)
        #expect(FeedbackClient.allowedEndpoint("file:///etc/passwd") == nil)
        #expect(FeedbackClient.allowedEndpoint("https://") == nil)
    }

    @Test func sendsOnlyTheGameAnswerAndReview() throws {
        let request = try FeedbackClient.request(for: GameReport(game: "Portal", worked: false, review: "No sound"),
                                                 to: URL(string: "https://flake.co.in/api/feedback")!)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        #expect(Set(body.keys) == ["game", "worked", "review"])
        #expect(body["game"] as? String == "Portal" && body["worked"] as? Bool == false && body["review"] as? String == "No sound")
        let yes = try FeedbackClient.request(for: GameReport(game: "Portal", worked: true), to: URL(string: "https://x.test")!)
        let yesBody = try JSONSerialization.jsonObject(with: yes.httpBody!) as! [String: Any]
        #expect(Set(yesBody.keys) == ["game", "worked"])
    }

    /// 3.1: answers and diagnostics say whether Alloy sent them by itself or the player did, for the admin page's
    /// filter. An answer kept in the outbox by an older Alloy has no such field and still loads.
    @Test func answersAndDiagnosticsSayWhoSentThem() throws {
        var answer = GameReport(game: "Portal", worked: false, review: "No sound")
        answer.sentBy = .player
        var followUp = GameReport(game: "Portal", worked: false, review: "[Follow-up] Switched to D3DMetal.")
        followUp.sentBy = .automatic
        let json = { (report: GameReport) in
            try JSONSerialization.jsonObject(with: FeedbackClient.request(for: report, to: URL(string: "https://x.test")!).httpBody!) as! [String: Any]
        }
        #expect(try json(answer)["sentBy"] as? String == "player")
        #expect(try json(followUp)["sentBy"] as? String == "automatic")
        #expect(try Set(json(answer).keys) == ["game", "worked", "review", "sentBy"])

        let older = try JSONDecoder().decode(GameReport.self, from: Data(#"{"game":"Portal","worked":true}"#.utf8))
        #expect(older.sentBy == nil && older.game == "Portal")
        let kept = try JSONDecoder().decode(GameReport.self, from: JSONEncoder().encode(followUp))
        #expect(kept == followUp)

        var report = SupportReport(game: "G", alloyVersion: "3.1", note: "Sent automatically: …", body: "log")
        let unsaid = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as! [String: Any]
        #expect(unsaid["sentBy"] == nil)
        report.sentBy = .automatic
        let said = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as! [String: Any]
        #expect(said["sentBy"] as? String == "automatic")
        #expect(FeedbackSender(rawValue: "player") == .player && FeedbackSender(rawValue: "manual") == nil)
    }

    @Test func flushKeepsWhatCouldNotBeSentAndDropsWhatWasRefused() async {
        let client = FeedbackClient(endpoint: URL(string: "https://flake.test/api/feedback"), session: FeedbackStubProtocol.session())
        let a = GameReport(game: "A", worked: true), b = GameReport(game: "B", worked: false, review: "x"),
            c = GameReport(game: "C", worked: true)

        // Sent, refused for good (dropped), then offline: C waits.
        FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.statuses = [201, 400]; FeedbackStubProtocol.bodies = [] }
        #expect(await client.flush([a, b, c]) == [c])
        #expect(FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.bodies.count } == 3)

        // Server busy (503) or rate-limited (429): everything waits, in order.
        FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.statuses = [503] }
        #expect(await client.flush([a, b]) == [a, b])
        FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.statuses = [201, 429] }
        #expect(await client.flush([a, b]) == [b])

        // Not found or not allowed (the server isn't there yet): kept for later.
        FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.statuses = [404] }
        #expect(await client.flush([a, b]) == [a, b])
        FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.statuses = [405] }
        #expect(await client.flush([a]) == [a])

        FeedbackStubProtocol.lock.withLock { FeedbackStubProtocol.statuses = [201, 201] }
        #expect(await client.flush([a, b]) == [])
        #expect(await FeedbackClient(endpoint: nil).flush([a]) == [a])
    }

    @Test func settingDefaultsOnAndOlderSettingsFilesKeepIt() throws {
        #expect(AppSettings().askHowGamesRan)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings()))
        #expect(decoded.askHowGamesRan)
        var off = AppSettings(); off.askHowGamesRan = false
        #expect(try !JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off)).askHowGamesRan)
        // Sending diagnostics with a "didn't run well" answer: on for new and older settings, and kept off once unticked.
        #expect(AppSettings().sendDiagnosticsWhenGamesRunBadly)
        #expect(decoded.sendDiagnosticsWhenGamesRunBadly)
        var noDiagnostics = AppSettings(); noDiagnostics.sendDiagnosticsWhenGamesRunBadly = false
        #expect(try !JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(noDiagnostics)).sendDiagnosticsWhenGamesRunBadly)
    }
}
