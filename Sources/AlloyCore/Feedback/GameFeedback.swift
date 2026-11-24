import Foundation

/// What a player sends after playing: the game's name, whether it worked well, and, if it didn't, what went wrong.
/// Nothing else about the player or the Mac is sent.
public struct GameReport: Codable, Equatable, Sendable {
    public static let maxGameLength = 200
    public static let maxReviewLength = 2000

    public var game: String
    public var worked: Bool
    public var review: String?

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

    public func send(_ report: GameReport) async throws {
        guard let endpoint else { throw SendError.noAddress }
        let (_, response) = try await session.data(for: Self.request(for: report, to: endpoint))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SendError.rejected(status) }
    }

    /// Sends the outbox in order and returns what is left. A report the server refuses as invalid (400, 413, 415, 422)
    /// is dropped, since sending it again won't help. On any other failure, including "not found" while the server
    /// isn't set up yet, the rest waits for the next try.
    public func flush(_ outbox: [GameReport]) async -> [GameReport] {
        var left = outbox
        while let report = left.first {
            do {
                try await send(report)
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
