import Foundation
import Security

/// Replies from Flake to a diagnostic report, shown under Messages in the Alloy that sent the report.
///
/// When Alloy sends a report it makes a random key (32 bytes) and keeps it here, on this Mac only. The server stores
/// the key's SHA-256 hash with the report and nothing about who sent it (`server/feedback`). To read replies, Alloy
/// sends the report's number and the key; to answer, the same plus the text. So only the Mac that sent a report can
/// read or add to its conversation, and Flake never learns who it is talking to unless the person says so.
/// Alloy asks only while it has an open conversation: no reports sent, no requests.
public struct SupportThread: Codable, Identifiable, Equatable, Sendable {
    /// The report's number on the server.
    public var id: Int
    public var key: String
    public var game: String
    public var gameID: UUID?
    public var sentAt: Date
    public var messages: [SupportMessage] = []
    /// The newest message the person has seen, so newer ones from Flake count as unread.
    public var seenThrough = 0
    /// The server no longer has the report (Flake deleted it), so Alloy stops asking.
    public var closed = false

    public init(id: Int, key: String, game: String, gameID: UUID?, sentAt: Date = Date()) {
        self.id = id
        self.key = key
        self.game = game
        self.gameID = gameID
        self.sentAt = sentAt
    }

    public var lastActivity: Date {
        messages.compactMap { SupportMessage.date($0.createdAt) }.max().map { max($0, sentAt) } ?? sentAt
    }

    public var unread: Int { messages.filter { $0.fromFlake && $0.id > seenThrough }.count }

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

    public init(id: Int, from: String, body: String, createdAt: String) {
        self.id = id
        self.from = from
        self.body = body
        self.createdAt = createdAt
    }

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

    struct CheckRequest: Encodable { struct Thread: Encodable { let id: Int; let key: String }; let threads: [Thread] }
    public struct CheckResult: Decodable, Equatable, Sendable {
        public struct Thread: Decodable, Equatable, Sendable { public let id: Int; public let messages: [SupportMessage] }
        public let threads: [Thread]
        public let closed: [Int]
    }

    /// Asks for the conversations' messages. nil when offline or the server said no.
    public static func check(_ threads: [SupportThread], at endpoint: URL,
                             session: URLSession = AlloyHTTP.session) async -> CheckResult? {
        guard !threads.isEmpty else { return CheckResult(threads: [], closed: []) }
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(CheckRequest(threads: threads.prefix(50).map { .init(id: $0.id, key: $0.key) }))
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(CheckResult.self, from: data)
    }

    /// Applies what the server said. Returns how many messages from Flake are new.
    @discardableResult
    public static func merge(_ result: CheckResult, into threads: inout [SupportThread]) -> Int {
        var fresh = 0
        for t in result.threads {
            guard let i = threads.firstIndex(where: { $0.id == t.id }) else { continue }
            let known = Set(threads[i].messages.map(\.id))
            fresh += t.messages.filter { $0.fromFlake && !known.contains($0.id) }.count
            threads[i].messages = t.messages
        }
        for id in result.closed {
            if let i = threads.firstIndex(where: { $0.id == id }) { threads[i].closed = true }
        }
        return fresh
    }

    /// Drops conversations nobody has touched in 180 days.
    public static func prune(_ threads: inout [SupportThread], now: Date = Date()) {
        threads.removeAll { now.timeIntervalSince($0.lastActivity) > keptFor }
    }

    public enum SendError: Error, Equatable { case offline, rejected(Int, String?) }

    struct SendRequest: Encodable { let id: Int; let key: String; let body: String }
    struct SendResponse: Decodable { let message: SupportMessage }
    struct ErrorResponse: Decodable { let error: String }

    /// The person's answer in a conversation.
    public static func send(_ text: String, in thread: SupportThread, to endpoint: URL,
                            session: URLSession = AlloyHTTP.session) async throws -> SupportMessage {
        var request = URLRequest(url: endpoint.appendingPathComponent("send"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = String(LogRedactor.redact(text).prefix(maxMessageLength))
        request.httpBody = try JSONEncoder().encode(SendRequest(id: thread.id, key: thread.key, body: body))
        guard let (data, response) = try? await session.data(for: request) else { throw SendError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let sent = try? JSONDecoder().decode(SendResponse.self, from: data) else {
            throw SendError.rejected(status, (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error)
        }
        return sent.message
    }
}
