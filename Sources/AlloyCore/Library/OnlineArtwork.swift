import Foundation

/// Banner, box art and logo for games that have none on the Mac, from Steam's public store. Only the game's name is
/// sent (to Steam's store search), and only when "Find game artwork online" is on in Settings; the images are kept in
/// Alloy's folder so each game is looked up once.
public enum OnlineArtwork {
    public static let searchEndpoint = URL(string: "https://store.steampowered.com/api/storesearch/")!
    public static let imageHost = URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/")!

    /// The images Alloy keeps for each game, by what they are used for.
    public enum Kind: String, CaseIterable, Sendable {
        case hero = "library_hero.jpg"
        case portrait = "library_600x900_2x.jpg"
        case logo = "logo.png"
        case header = "header.jpg"
        var fileName: String {
            switch self {
            case .hero: return "hero.jpg"
            case .portrait: return "portrait.jpg"
            case .logo: return "logo.png"
            case .header: return "header.jpg"
            }
        }
    }

    /// Where a game's downloaded images live.
    public static func folder(for gameID: UUID, supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent("Artwork/\(gameID.uuidString)", isDirectory: true)
    }

    /// The images already downloaded for a game.
    public static func saved(for gameID: UUID, supportDirectory: URL, fileManager: FileManager = .default) -> CoverArt.Images {
        let dir = folder(for: gameID, supportDirectory: supportDirectory)
        func file(_ kind: Kind) -> URL? {
            let url = dir.appendingPathComponent(kind.fileName)
            return fileManager.fileExists(atPath: url.path) ? url : nil
        }
        return CoverArt.Images(portrait: file(.portrait), hero: file(.hero) ?? file(.header), logo: file(.logo))
    }

    /// True once a lookup ran for this game (found or not), so it isn't asked again every launch.
    public static func wasLookedUp(_ gameID: UUID, supportDirectory: URL, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: folder(for: gameID, supportDirectory: supportDirectory).appendingPathComponent("lookup.json").path)
    }

    public struct SearchItem: Decodable, Equatable, Sendable {
        public var type: String?
        public var name: String
        public var id: Int
    }
    struct SearchResult: Decodable { var items: [SearchItem] }

    /// The search address for a game's name: the name only, nothing about the Mac or the person.
    public static func searchURL(for name: String) -> URL {
        var parts = URLComponents(url: searchEndpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "term", value: searchTerm(for: name)),
                            URLQueryItem(name: "cc", value: "US"), URLQueryItem(name: "l", value: "english")]
        return parts.url!
    }

    /// Words like "(DXMT)" or "Launcher" that Alloy or the person added are left out of the search.
    static func searchTerm(for name: String) -> String {
        var term = name.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
        for suffix in [" launcher", " (x64)", " x64", ".exe"] where term.lowercased().hasSuffix(suffix) {
            term = String(term.dropLast(suffix.count))
        }
        return term.trimmingCharacters(in: .whitespaces)
    }

    static func normalized(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// The search result that is this game: the same name (ignoring case, spaces and punctuation), else the first
    /// app whose name starts with it. Nothing when no result is close enough, so a wrong game's art never shows.
    public static func bestMatch(for name: String, in items: [SearchItem]) -> SearchItem? {
        let wanted = normalized(searchTerm(for: name))
        guard !wanted.isEmpty else { return nil }
        let apps = items.filter { ($0.type ?? "app") == "app" }
        if let exact = apps.first(where: { normalized($0.name) == wanted }) { return exact }
        return apps.first { candidate in
            let n = normalized(candidate.name)
            return n.hasPrefix(wanted) && wanted.count >= 4 && n.count - wanted.count <= 12
        }
    }

    public static func decodeSearch(_ data: Data) -> [SearchItem] {
        (try? JSONDecoder().decode(SearchResult.self, from: data))?.items ?? []
    }

    public static func imageURL(appID: Int, kind: Kind) -> URL {
        imageHost.appendingPathComponent("\(appID)/\(kind.rawValue)")
    }

    /// Looks the game up and downloads what Steam has for it. `steamAppID` skips the search for Steam games.
    public static func fetch(name: String, steamAppID: Int?, gameID: UUID, supportDirectory: URL,
                             session: URLSession = AlloyHTTP.session, fileManager: FileManager = .default) async -> CoverArt.Images {
        let dir = folder(for: gameID, supportDirectory: supportDirectory)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        var appID = steamAppID
        if appID == nil {
            var request = URLRequest(url: searchURL(for: name), timeoutInterval: 15)
            request.setValue("Alloy", forHTTPHeaderField: "User-Agent")
            if let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
                appID = bestMatch(for: name, in: decodeSearch(data))?.id
            } else {
                return saved(for: gameID, supportDirectory: supportDirectory)  // offline: try again another time
            }
        }
        if let appID {
            for kind in Kind.allCases {
                let target = dir.appendingPathComponent(kind.fileName)
                guard !fileManager.fileExists(atPath: target.path) else { continue }
                var request = URLRequest(url: imageURL(appID: appID, kind: kind), timeoutInterval: 30)
                request.setValue("Alloy", forHTTPHeaderField: "User-Agent")
                guard let (data, response) = try? await session.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1024, data.count < 20_000_000 else { continue }
                try? data.write(to: target, options: .atomic)
            }
        }
        let record = ["name": name, "steamAppID": appID.map(String.init) ?? "", "at": ISO8601DateFormatter().string(from: Date())]
        if let data = try? JSONSerialization.data(withJSONObject: record) {
            try? data.write(to: dir.appendingPathComponent("lookup.json"), options: .atomic)
        }
        return saved(for: gameID, supportDirectory: supportDirectory)
    }

    /// Forgets a game's downloaded images (when the game is removed, or to look it up again).
    public static func forget(_ gameID: UUID, supportDirectory: URL, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: folder(for: gameID, supportDirectory: supportDirectory))
    }
}
