import Foundation

/// Who sent an answer or a diagnostics report (Alloy 3.1 and later), so the admin page can tell what Alloy sent by
/// itself from what the player chose to send. Says nothing about the player.
public enum FeedbackSender: String, Codable, Equatable, Sendable {
    /// Alloy sent it without a click at that moment: diagnostics after the player said a game ran badly (with
    /// "Send diagnostics when games run badly" on), after a checked test run, after the run the player agreed to on a
    /// card; and the follow-up note when the player uses a suggestion.
    case automatic
    /// The player answered "Did the game work well?" or clicked to send the report.
    case player
}

/// What a player sends after playing: the game's name, whether it worked well, and, if it didn't, what went wrong.
/// Nothing else about the player or the Mac is sent.
public struct GameReport: Codable, Equatable, Sendable {
    public static let maxGameLength = 200
    public static let maxReviewLength = 2000

    public var game: String
    public var worked: Bool
    public var review: String?
    /// With a "no" (3.0.3 and later): a random key made on this Mac, so Flake can answer under Messages. Left out of
    /// a "yes". The key identifies nobody: the server keeps only its hash (`SupportThread`).
    public var replyKey: String?
    /// With every answer (3.0.3 and later): Alloy's version and the name of the engine the game ran on ("Alloy
    /// Engine", "D3DMetal"), so Flake can tell a problem of an older version from one that is still there.
    public var alloyVersion: String?
    public var engine: String?
    /// Alloy 3.1 and later: whether the player answered, or Alloy wrote it by itself (a follow-up note).
    public var sentBy: FeedbackSender?
    /// Which game in the library this was about. Kept on this Mac only, never sent.
    public var gameID: UUID?

    enum CodingKeys: String, CodingKey { case game, worked, review, replyKey, alloyVersion, engine, sentBy }

    /// Trimmed and cut to the server's limits. A review is only kept when the game didn't work well.
    public init(game: String, worked: Bool, review: String? = nil) {
        self.game = String(game.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxGameLength))
        self.worked = worked
        let text = review?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.review = worked || text.isEmpty ? nil : String(text.prefix(Self.maxReviewLength))
    }
}

/// Which games were already asked about, and reports still waiting to be sent. Kept in `game-feedback.json`.
public struct FeedbackMemory: Codable, Equatable, Sendable {
    /// Game id (`UUID.uuidString`) → the setup (`FeedbackPolicy.setup`) the player answered for. String keys keep the
    /// file a plain JSON object.
    public var answered: [String: String] = [:]
    /// Reports that couldn't be sent yet (no network, server down), oldest first.
    public var outbox: [GameReport] = []

    public init() {}
}

public enum FeedbackPolicy {
    /// Reports kept for later at most; older ones are dropped first.
    public static let outboxLimit = 50

    /// What a game ran on: an answer for one engine and graphics path says little about another.
    public static func setup(runtimeID: String?, backend: String) -> String { "\(runtimeID ?? "default")|\(backend)" }

    /// The engine's name in a setup, as an answer says it: "Alloy Engine", "D3DMetal". nil for a setup Alloy can't read.
    public static func engineName(ofSetup setup: String) -> String? {
        setup.split(separator: "|").last.flatMap { GraphicsBackendKind(rawValue: String($0)) }?.shortName
    }

    /// Ask after a game ends unless the player turned it off or already answered for this game on this setup.
    /// Store apps (Steam and the like) aren't games, and setup programs aren't asked about.
    public static func shouldAsk(enabled: Bool, isStoreApp: Bool, gameID: UUID, setup: String, memory: FeedbackMemory) -> Bool {
        enabled && !isStoreApp && memory.answered[gameID.uuidString] != setup
    }

    /// Remembers that the player answered for this game on this setup.
    public static func record(gameID: UUID, setup: String, in memory: inout FeedbackMemory) {
        memory.answered[gameID.uuidString] = setup
    }
}

/// Sends reports to Flake. Requests go through `AlloyHTTP`, so they identify themselves only as "Alloy".
public struct FeedbackClient: Sendable {
    public enum SendError: Error, Equatable { case noAddress, rejected(Int) }

    public let endpoint: URL?
    public let session: URLSession

    public init(endpoint: URL?, session: URLSession = AlloyHTTP.session) {
        self.endpoint = endpoint
        self.session = session
    }

    /// The address the release was built with (Info.plist `AlloyFeedbackURL`), or `ALLOY_FEEDBACK_URL` for testing;
    /// nil in builds without one. Only https, or http to this Mac for a local test server.
    public static var builtInEndpoint: URL? {
        let value = ProcessInfo.processInfo.environment["ALLOY_FEEDBACK_URL"]
            ?? Bundle.main.object(forInfoDictionaryKey: "AlloyFeedbackURL") as? String
        return value.flatMap(allowedEndpoint)
    }

    public static func allowedEndpoint(_ value: String) -> URL? {
        guard let url = URL(string: value), let host = url.host, !host.isEmpty else { return nil }
        switch url.scheme {
        case "https": return url
        case "http" where host == "127.0.0.1" || host == "localhost": return url
        default: return nil
        }
    }

    public static func request(for report: GameReport, to endpoint: URL) throws -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(report)
        return request
    }

    struct Receipt: Decodable { let chat: Int? }

    /// Sends one answer. Returns the number of the conversation the server opened for it, when the answer carried a
    /// reply key and the server knows about those.
    @discardableResult
    public func send(_ report: GameReport) async throws -> Int? {
        guard let endpoint else { throw SendError.noAddress }
        let (data, response) = try await session.data(for: Self.request(for: report, to: endpoint))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SendError.rejected(status) }
        return (try? JSONDecoder().decode(Receipt.self, from: data))?.chat
    }

    /// Sends the outbox in order and returns what is left. A report the server refuses as invalid (400, 413, 415, 422)
    /// is dropped, since sending it again won't help. On any other failure, including "not found" while the server
    /// isn't set up yet, the rest waits for the next try.
    public func flush(_ outbox: [GameReport], opened: (@Sendable (GameReport, Int) async -> Void)? = nil) async -> [GameReport] {
        var left = outbox
        while let report = left.first {
            do {
                if let chat = try await send(report) { await opened?(report, chat) }
            } catch SendError.rejected(let status) where [400, 413, 415, 422].contains(status) {
                // Refused for good: drop it.
            } catch {
                return left
            }
            left.removeFirst()
        }
        return left
    }
}
