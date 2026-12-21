import Foundation
import Security

/// A conversation with Flake, shown under Messages in the Alloy that started it: replies to a diagnostic report, to
/// a "no" to "Did the game work well?", or a message the person wrote to Flake (the last two since 3.0.3, `Kind.chat`).
///
/// When Alloy sends a report it makes a random key (32 bytes) and keeps it here, on this Mac only. The server stores
/// the key's SHA-256 hash with the report and nothing about who sent it (`server/feedback`). To read replies, Alloy
/// sends the report's number and the key; to answer, the same plus the text. So only the Mac that sent a report can
/// read or add to its conversation, and Flake never learns who it is talking to unless the person says so.
/// Alloy asks only while it has an open conversation: no reports sent, no requests.
public struct SupportThread: Codable, Identifiable, Equatable, Sendable {
    /// Where the server keeps the conversation: with a diagnostic report, or on its own.
    public enum Kind: String, Codable, Sendable { case report, chat }

    /// The conversation's number on the server, within its kind: a report and a chat can share a number, so `ref`
    /// tells conversations apart, not this.
    public var id: Int
    /// Nil in files from before 3.0.3: a report's conversation.
    public var kind: Kind?
    public var key: String
    public var game: String
    public var gameID: UUID?
    public var sentAt: Date
    public var messages: [SupportMessage] = []
    /// The newest message the person has seen, so newer ones from Flake count as unread.
    public var seenThrough = 0
    /// The server no longer has the report (Flake deleted it), so Alloy stops asking.
    public var closed = false
    /// What the person wrote with a "no" to "Did the game work well?", shown as the conversation's first line. It
    /// went to Flake with that answer; the server keeps it there, not in the conversation.
    public var opening: String?
    /// Cards used on this Mac, by the number of the message that carried them (`CardState`).
    public var cards: [String: CardState]?
    /// Games whose next run's diagnostics go into this conversation: the person agreed to that on a card.
    public var sendAfterRun: [UUID]?

    public init(id: Int, key: String, game: String, gameID: UUID?, sentAt: Date = Date(), kind: Kind? = nil, opening: String? = nil) {
        self.id = id
        self.kind = kind == .report ? nil : kind
        self.opening = opening
        self.key = key
        self.game = game
        self.gameID = gameID
        self.sentAt = sentAt
    }

    public var lastActivity: Date {
        messages.compactMap { SupportMessage.date($0.createdAt) }.max().map { max($0, sentAt) } ?? sentAt
    }

    public var unread: Int { messages.filter { $0.fromFlake && $0.id > seenThrough }.count }

    public var isChat: Bool { kind == .chat }
    /// Tells conversations apart on this Mac.
    public var ref: String { (isChat ? "c" : "r") + String(id) }
    public var title: String { game.isEmpty ? "Flake" : "Flake about \(game)" }
    /// The last thing said, for the list of conversations.
    public var preview: String { messages.last.map { ($0.fromFlake ? "" : "You: ") + $0.body } ?? opening.map { "You: " + $0 } ?? "" }

    public func state(of message: SupportMessage) -> CardState { cards?[String(message.id)] ?? CardState() }
    public mutating func setState(_ state: CardState, of message: SupportMessage) {
        var all = cards ?? [:]
        all[String(message.id)] = state
        cards = all
    }

    /// Worth asking the server about: open, and something happened in the last 60 days.
    public func isActive(now: Date = Date()) -> Bool {
        !closed && now.timeIntervalSince(lastActivity) < SupportReplies.activeFor
    }
}

public struct SupportMessage: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    /// "flake" or "player".
    public var from: String
    public var body: String
    public var createdAt: String
    /// A box with a button (`SupportCard`). The text says the same in words.
    public var card: SupportCard?
    /// Sent by the server by itself (the reply to a report from an older Alloy), not written by a person.
    public var auto: Bool?

    public init(id: Int, from: String, body: String, createdAt: String, card: SupportCard? = nil, auto: Bool? = nil) {
        self.id = id
        self.from = from
        self.body = body
        self.createdAt = createdAt
        self.card = card
        self.auto = auto
    }

    enum CodingKeys: String, CodingKey { case id, from, body, createdAt, card, auto }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        from = try c.decode(String.self, forKey: .from)
        body = try c.decode(String.self, forKey: .body)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        // A card this Alloy can't read (a newer kind, an odd value) must not cost the message: the text stands.
        card = (try? c.decodeIfPresent(SupportCard.self, forKey: .card)) ?? nil
        auto = (try? c.decodeIfPresent(Bool.self, forKey: .auto)) ?? nil
    }

    /// The card, when it is one Alloy shows as a box.
    public var usableCard: SupportCard? { card.flatMap { $0.isUsable ? $0 : nil } }

    public var fromFlake: Bool { from == "flake" }

    public static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }
}

public enum SupportReplies {
    /// Conversations are checked for 60 days after their last message, and kept on the Mac for 180.
    public static let activeFor: TimeInterval = 60 * 86_400
    public static let keptFor: TimeInterval = 180 * 86_400
    public static let maxMessageLength = 4000

    /// 32 random bytes, base64url without padding: 43 characters.
    public static func newKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `…/api/feedback` → `…/api/feedback/replies`.
    public static func endpoint(from feedback: URL?) -> URL? { feedback?.appendingPathComponent("replies") }

    struct CheckRequest: Encodable { struct Thread: Encodable { let id: Int; let key: String; let kind: String? }; let threads: [Thread] }
    public struct CheckResult: Decodable, Equatable, Sendable {
        public struct Thread: Decodable, Equatable, Sendable {
            public let id: Int
            public let kind: String?
            public let messages: [SupportMessage]
            var isChat: Bool { kind == "chat" }

            public init(id: Int, kind: String? = nil, messages: [SupportMessage]) {
                self.id = id
                self.kind = kind
                self.messages = messages
            }
        }
        public let threads: [Thread]
        public let closed: [Int]
        public let closedChats: [Int]?

        public init(threads: [Thread], closed: [Int], closedChats: [Int]? = nil) {
            self.threads = threads
            self.closed = closed
            self.closedChats = closedChats
        }
    }

    // MARK: How often

    /// How long to wait before asking again. A conversation someone wrote in today is asked about every two minutes,
    /// so an answer arrives while the person is still there; older ones every fifteen. While Messages is open, every
    /// twenty seconds. (Before 3.0.3: every three hours.) Alloy doesn't ask at all while a game runs: `mayCheck`.
    public static func interval(for threads: [SupportThread], messagesOpen: Bool, now: Date = Date()) -> TimeInterval {
        let active = threads.filter { $0.isActive(now: now) }
        if active.isEmpty { return 1800 }
        if messagesOpen { return 20 }
        return active.contains { now.timeIntervalSince($0.lastActivity) < 86_400 } ? 120 : 900
    }

    /// Asking costs a little network and CPU, so it waits while a game is running and happens when the game closes.
    public static func mayCheck(gameRunning: Bool, lastCheck: Date?, interval: TimeInterval, now: Date = Date()) -> Bool {
        guard !gameRunning else { return false }
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }

    /// Asks for the conversations' messages. nil when offline or the server said no.
    public static func check(_ threads: [SupportThread], at endpoint: URL,
                             session: URLSession = AlloyHTTP.session) async -> CheckResult? {
        guard !threads.isEmpty else { return CheckResult(threads: [], closed: []) }
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(CheckRequest(threads: threads.prefix(50).map {
            .init(id: $0.id, key: $0.key, kind: $0.isChat ? "chat" : nil)
        }))
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(CheckResult.self, from: data)
    }

    /// Applies what the server said. Returns how many messages from Flake are new.
    @discardableResult
    public static func merge(_ result: CheckResult, into threads: inout [SupportThread]) -> Int {
        var fresh = 0
        for t in result.threads {
            guard let i = threads.firstIndex(where: { $0.id == t.id && $0.isChat == t.isChat }) else { continue }
            let known = Set(threads[i].messages.map(\.id))
            fresh += t.messages.filter { $0.fromFlake && !known.contains($0.id) }.count
            threads[i].messages = t.messages
        }
        // A conversation the server answered for is open, whatever else it says: a server from before 3.0.3 reads a
        // chat's number as a report's and calls it closed, which must not end the report's conversation of that number.
        let answered = Set(result.threads.map { ($0.isChat ? "c" : "r") + String($0.id) })
        for id in result.closed where !answered.contains("r" + String(id)) {
            if let i = threads.firstIndex(where: { $0.id == id && !$0.isChat }) { threads[i].closed = true }
        }
        for id in result.closedChats ?? [] where !answered.contains("c" + String(id)) {
            if let i = threads.firstIndex(where: { $0.id == id && $0.isChat }) { threads[i].closed = true }
        }
        return fresh
    }

    /// Drops conversations nobody has touched in 180 days.
    public static func prune(_ threads: inout [SupportThread], now: Date = Date()) {
        threads.removeAll { now.timeIntervalSince($0.lastActivity) > keptFor }
    }

    public enum SendError: Error, Equatable { case offline, rejected(Int, String?) }

    struct SendRequest: Encodable { let id: Int; let key: String; let body: String; let kind: String?; let card: SupportCard? }
    struct SendResponse: Decodable { let message: SupportMessage }
    struct StartRequest: Encodable { let key: String; let body: String; let alloyVersion: String; let game: String? }
    struct StartResponse: Decodable { let id: Int; let message: SupportMessage }
    struct ErrorResponse: Decodable { let error: String }

    /// The person's answer in a conversation.
    public static func send(_ text: String, card: SupportCard? = nil, in thread: SupportThread, to endpoint: URL,
                            session: URLSession = AlloyHTTP.session) async throws -> SupportMessage {
        var request = URLRequest(url: endpoint.appendingPathComponent("send"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = String(LogRedactor.redact(text).prefix(maxMessageLength))
        request.httpBody = try JSONEncoder().encode(SendRequest(id: thread.id, key: thread.key, body: body,
                                                                kind: thread.isChat ? "chat" : nil, card: card))
        guard let (data, response) = try? await session.data(for: request) else { throw SendError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let sent = try? JSONDecoder().decode(SendResponse.self, from: data) else {
            throw SendError.rejected(status, (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error)
        }
        return sent.message
    }

    /// `…/api/feedback` → `…/api/feedback/chats`.
    public static func chatsEndpoint(from feedback: URL?) -> URL? { feedback?.appendingPathComponent("chats") }

    /// A message to Flake that belongs to no report: opens a conversation. As with a report, Alloy makes a random key
    /// and keeps it on this Mac; the server keeps its hash and nothing about who wrote.
    public static func start(_ text: String, about game: Game?, alloyVersion: String, at endpoint: URL,
                             session: URLSession = AlloyHTTP.session) async throws -> SupportThread {
        let key = newKey()
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = String(LogRedactor.redact(text).prefix(maxMessageLength))
        request.httpBody = try JSONEncoder().encode(StartRequest(key: key, body: body, alloyVersion: alloyVersion, game: game?.name))
        guard let (data, response) = try? await session.data(for: request) else { throw SendError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let started = try? JSONDecoder().decode(StartResponse.self, from: data) else {
            throw SendError.rejected(status, (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error)
        }
        var thread = SupportThread(id: started.id, key: key, game: game?.name ?? "", gameID: game?.id, kind: .chat)
        thread.messages = [started.message]
        thread.seenThrough = started.message.id
        return thread
    }
}
