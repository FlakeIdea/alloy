import Foundation

/// What Steam knows about one game: which systems it is made for and how Steam starts it. Read from Steam's own
/// cache, `appcache/appinfo.vdf`, which the Steam client keeps up to date for every game in the account.
public struct SteamAppInfo: Equatable, Sendable {
    public struct Launch: Equatable, Sendable {
        public var executable: String
        public var arguments: String
        /// Steam's launch type: "default", "option1"…, "vr", "server", "editor", "none" or empty.
        public var type: String
        public var oslist: [String]
        public var workingDirectory: String
        public var betaKey: String
        public var needsDLC: Bool
        /// "64", "32" or empty: which Windows the entry is for. Steam on 64-bit Windows passes over "32" entries when
        /// the game has another; listed first, one used to win here and start the game's 32-bit program.
        public var osarch: String = ""
    }

    public var appID: UInt32
    public var oslist: [String]
    public var installDirectory: String
    public var launches: [Launch]
    /// Steam's store categories for the game ("category_8" and so on in its `common` section).
    public var categories: Set<Int> = []

    /// The game also has a native macOS version on Steam.
    public var hasMacVersion: Bool { oslist.contains("macos") }
    /// Category 8, "Valve Anti-Cheat enabled".
    public var usesValveAntiCheat: Bool { categories.contains(8) }
}

public enum SteamAppInfoReader {
    public enum Problem: Error { case unknownFormat, truncated }
    // (Format numbers: the magic's low byte, 0x27 = 39 … 0x2A = 42.)

    private static let cache = Cache()

    /// Every app in Steam's cache, read again only when its files change.
    ///
    /// Until late 2026 the cache was one file, `appcache/appinfo.vdf`. Format 42 splits it into 256 files in
    /// `appcache/appinfo/`, and Steam deletes the single file once it has written them: from that update on Alloy
    /// read nothing ("Steam's saved list of games is missing or Alloy can't read it" in four reports within four
    /// hours on 18 December), so a game started while Steam was open ran with Steam's settings instead of its own.
    public static func apps(steamFolder: URL, fileManager: FileManager = .default) -> [UInt32: SteamAppInfo] {
        let single = steamFolder.appendingPathComponent("appcache/appinfo.vdf")
        let folder = steamFolder.appendingPathComponent("appcache/appinfo", isDirectory: true)
        let shards = ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.lowercased().hasPrefix("appinfo_") && $0.pathExtension.lowercased() == "vdf" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        func changed(_ url: URL) -> Date? { (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil }
        let dates = ([single] + shards).compactMap(changed)
        guard let newest = dates.max() else { return [:] }
        // The newest change and how many files there are: a shard rewritten or added reads everything again.
        let stamp = "\(newest.timeIntervalSinceReferenceDate)/\(dates.count)"
        let key = steamFolder.path
        if let hit = cache.get(key, stamp) { return hit }
        var apps: [UInt32: SteamAppInfo] = [:]
        if let data = try? Data(contentsOf: single, options: .mappedIfSafe) { apps = parse(partsOf: data) }
        for shard in shards {
            guard let data = try? Data(contentsOf: shard, options: .mappedIfSafe) else { continue }
            apps.merge(parse(partsOf: data)) { _, new in new }
        }
        // Steam rewrites these files while it runs: a look that lands in the middle of a write and finds nothing
        // keeps what the last good look found.
        if apps.isEmpty, let last = cache.last(key) { return last }
        cache.set(key, stamp, apps)
        return apps
    }

    /// Reads one cache file, the single `appinfo.vdf` (formats 39 to 41) or a shard (format 42).
    public static func parse(_ data: Data) throws -> [UInt32: SteamAppInfo] {
        var problem: Problem?
        let apps = parse(partsOf: data, problem: &problem)
        if apps.isEmpty, let problem { throw problem }
        return apps
    }

    /// `parse`, keeping the games read before a file that is cut short or damaged further on.
    static func parse(partsOf data: Data) -> [UInt32: SteamAppInfo] {
        var problem: Problem?
        return parse(partsOf: data, problem: &problem)
    }

    static func parse(partsOf data: Data, problem: inout Problem?) -> [UInt32: SteamAppInfo] {
        var apps: [UInt32: SteamAppInfo] = [:]
        do {
            var reader = ByteReader(bytes: [UInt8](data))
            let magic = try reader.u32()
            guard magic >> 8 == 0x075644 else { throw Problem.unknownFormat }
            _ = try reader.u32()  // universe
            switch magic & 0xFF {
            case 0x27, 0x28: try readApps(&reader, strings: nil, headerSize: magic & 0xFF == 0x27 ? 40 : 60, into: &apps)
            case 0x29:
                // (A damaged file: a top bit set trapped the conversion, and Alloy with it at every scan.)
                guard let offset = Int(exactly: try reader.u64()), offset <= reader.bytes.count else { throw Problem.truncated }
                var table = ByteReader(bytes: reader.bytes, position: offset)
                let count = Int(try table.u32())
                guard count < 1_000_000 else { throw Problem.unknownFormat }
                let strings = try (0..<count).map { _ in try table.cString() }
                try readApps(&reader, strings: strings, headerSize: 60, into: &apps)
            case 0x2A: try readShard(&reader, into: &apps)
            default: throw Problem.unknownFormat
            }
        } catch {
            problem = error as? Problem ?? .unknownFormat
        }
        return apps
    }

    /// Formats 39 to 41: one entry after another, each with its size, until app 0. 40 added a second SHA-1.
    private static func readApps(_ reader: inout ByteReader, strings: [String]?, headerSize: Int,
                                 into apps: inout [UInt32: SteamAppInfo]) throws {
        while true {
            let appID = try reader.u32()
            if appID == 0 { break }
            let size = Int(try reader.u32())
            let end = reader.position + size
            guard end <= reader.bytes.count, size >= headerSize else { throw Problem.truncated }
            var values = ByteReader(bytes: reader.bytes, position: reader.position + headerSize)
            if let tree = try? values.keyValues(strings: strings), let info = info(appID: appID, tree: tree) {
                apps[appID] = info
            }
            reader.position = end
        }
    }

    /// Format 42, one of the 256 shard files: a header of eleven numbers, an index with one entry per game, the
    /// shard's own string table, then each game's data (a SHA-1, then the same key-values as format 41). The reader
    /// stands after the magic and the universe.
    private static func readShard(_ reader: inout ByteReader, into apps: inout [UInt32: SteamAppInfo]) throws {
        _ = try reader.u32()  // shard index
        _ = try reader.u32()  // shard count
        let appCount = Int(try reader.u32())
        let indexSize = Int(try reader.u32())
        let stringCount = Int(try reader.u32())
        let stringTableSize = Int(try reader.u32())
        _ = try reader.u32()  // data size
        _ = try reader.u32()  // CRC of the index and the string table
        _ = try reader.u32()  // CRC of the header
        let indexStart = reader.position
        let stringsStart = indexStart + indexSize
        let dataStart = stringsStart + stringTableSize
        guard dataStart <= reader.bytes.count, stringCount < 1_000_000, appCount < 1_000_000 else { throw Problem.truncated }
        var table = ByteReader(bytes: reader.bytes, position: stringsStart)
        let strings = try (0..<stringCount).map { _ in try table.cString() }
        for _ in 0..<appCount {
            guard reader.position + 16 <= stringsStart else { throw Problem.truncated }
            let appID = try reader.u32()
            let dataOffset = Int(try reader.u32())
            let dataSize = Int(try reader.u32())
            let summarySize = Int(try reader.u32())
            let next = reader.position + summarySize
            // The data: 20 bytes of SHA-1, then the key-values. One damaged game is passed over, not the shard.
            if dataSize > 20, dataStart + dataOffset + dataSize <= reader.bytes.count {
                var values = ByteReader(bytes: reader.bytes, position: dataStart + dataOffset + 20)
                if let tree = try? values.keyValues(strings: strings), let info = info(appID: appID, tree: tree) {
                    apps[appID] = info
                }
            }
            reader.position = next
        }
    }

    static func info(appID: UInt32, tree: [String: KeyValue]) -> SteamAppInfo? {
        let root = tree["appinfo"]?.section ?? tree
        let common = root["common"]?.section ?? [:]
        let config = root["config"]?.section ?? [:]
        let launches = (config["launch"]?.section ?? [:])
            .compactMap { key, value -> (Int, SteamAppInfo.Launch)? in
                guard let order = Int(key), let entry = value.section else { return nil }
                let settings = entry["config"]?.section ?? [:]
                return (order, SteamAppInfo.Launch(
                    executable: entry["executable"]?.text ?? "",
                    arguments: entry["arguments"]?.text ?? "",
                    type: (entry["type"]?.text ?? "").lowercased(),
                    oslist: list(settings["oslist"]?.text),
                    workingDirectory: entry["workingdir"]?.text ?? "",
                    betaKey: settings["betakey"]?.text ?? "",
                    needsDLC: settings["ownsdlc"] != nil,
                    osarch: settings["osarch"]?.text ?? ""))
            }
            .sorted { $0.0 < $1.0 }.map(\.1)
        let categories = Set((common["category"]?.section ?? [:]).compactMap { key, value -> Int? in
            guard key.lowercased().hasPrefix("category_"), value.text != "0" else { return nil }
            return Int(key.dropFirst("category_".count))
        })
        return SteamAppInfo(appID: appID, oslist: list(common["oslist"]?.text),
                            installDirectory: config["installdir"]?.text ?? "", launches: launches, categories: categories)
    }

    private static func list(_ text: String?) -> [String] {
        (text ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public enum KeyValue: Equatable, Sendable {
        case section([String: KeyValue]), string(String), number(Int64)
        var section: [String: KeyValue]? { if case .section(let s) = self { return s }; return nil }
        var text: String? {
            switch self {
            case .string(let s): return s
            case .number(let n): return String(n)
            case .section: return nil
            }
        }
    }

    struct ByteReader {
        var bytes: [UInt8]
        var position = 0

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard position >= 0, count >= 0, position <= bytes.count, count <= bytes.count - position else { throw Problem.truncated }
            defer { position += count }
            return bytes[position..<position + count]
        }
        mutating func u32() throws -> UInt32 { try take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        mutating func u64() throws -> UInt64 { try take(8).reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        mutating func cString() throws -> String {
            guard let end = bytes[position...].firstIndex(of: 0) else { throw Problem.truncated }
            let text = String(decoding: bytes[position..<end], as: UTF8.self)
            position = end + 1
            return text
        }

        /// Valve's binary KeyValues: a type byte, a key, then the value; type 8 ends a section.
        mutating func keyValues(strings: [String]?, depth: Int = 0) throws -> [String: KeyValue] {
            guard depth < 32 else { throw Problem.unknownFormat }
            var out: [String: KeyValue] = [:]
            while true {
                let type = try take(1).first!
                if type == 8 { return out }
                let key: String
                if let strings {
                    let index = Int(try u32())
                    guard index < strings.count else { throw Problem.unknownFormat }
                    key = strings[index]
                } else {
                    key = try cString()
                }
                switch type {
                case 0: out[key] = .section(try keyValues(strings: strings, depth: depth + 1))
                case 1: out[key] = .string(try cString())
                case 2, 4, 6: out[key] = .number(Int64(Int32(bitPattern: try u32())))
                case 3: _ = try u32(); out[key] = .number(0)    // float, unused here
                case 7, 10: out[key] = .number(Int64(bitPattern: try u64()))
                default: throw Problem.unknownFormat
                }
            }
        }
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: (String, [UInt32: SteamAppInfo])] = [:]
        func get(_ path: String, _ stamp: String) -> [UInt32: SteamAppInfo]? {
            lock.withLock { entries[path].flatMap { $0.0 == stamp ? $0.1 : nil } }
        }
        func last(_ path: String) -> [UInt32: SteamAppInfo]? { lock.withLock { entries[path]?.1 } }
        func set(_ path: String, _ stamp: String, _ apps: [UInt32: SteamAppInfo]) { lock.withLock { entries[path] = (stamp, apps) } }
    }
}

/// Starting a Steam game's own program instead of asking Steam to start it.
///
/// When Steam is already open, `steam.exe steam://rungameid/…` only hands the request to that Steam and exits, so
/// the game inherits the environment Steam was opened with: the graphics settings chosen for the game were not
/// used, and Alloy saw the game as closed after a fraction of a second. Starting the program Steam would start,
/// with the app id Steam gives it, keeps the game signed in to that running Steam and uses the game's own settings.
public enum SteamDirectLaunch {
    /// Why Alloy can't start a Steam game's own program, for the run's log: before, the log only said it "couldn't
    /// find how Steam starts this game", and 21 of 135 reports on 17 December had that line with no way to tell which
    /// of these it was.
    public enum Refusal: Error, Equatable, Sendable {
        case notASteamGame, cacheUnreadable, notInCache, noFolder, noWindowsLaunch, programNotInstalled

        /// Finishes "Alloy couldn't find how Steam starts this game in Steam's files: …".
        public var reason: String {
            switch self {
            case .notASteamGame: return "the entry has no Steam game number"
            case .cacheUnreadable: return "Steam's saved list of games is missing or Alloy can't read it"
            case .notInCache: return "the game isn't in Steam's saved list of games yet"
            case .noFolder: return "Steam's files don't say which folder the game is in"
            case .noWindowsLaunch: return "Steam's list has no plain Windows way to start it"
            case .programNotInstalled: return "the program Steam's list names isn't in the game's folder"
            }
        }
    }

    /// The launch Steam offers for playing on a Windows desktop: no VR, server, editor, beta or DLC-only entry.
    public static func choose(_ launches: [SteamAppInfo.Launch]) -> SteamAppInfo.Launch? { ranked(launches).first }

    /// Whether a launch entry is for the branch the game is installed from. Most entries name none and are for every
    /// branch. Steam writes the ordinary branch as "default" (Half-Life 2 lists `betakey default` beside
    /// `betakey steam_legacy`); "public" is the same branch by its other name. Read as a beta, "default" left such a
    /// game with no entry at all.
    static func isForBranch(_ launch: SteamAppInfo.Launch, activeBeta: String) -> Bool {
        let keys = launch.betaKey.lowercased().split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" }).map(String.init)
        if keys.isEmpty { return true }
        let active = activeBeta.lowercased()
        return ["", "default", "public"].contains(active) ? keys.contains("default") || keys.contains("public") : keys.contains(active)
    }

    /// The folder Steam starts a launch entry in, when the entry names one (`workingdir`, inside the game's folder):
    /// Portal and the other Source games start in `bin`. Nil when the entry names none, where the program's own
    /// folder is used, or names one that isn't a folder inside the game's.
    public static func workingFolder(of launch: SteamAppInfo.Launch, gameFolder: URL, fileManager: FileManager = .default) -> URL? {
        let relative = launch.workingDirectory.replacingOccurrences(of: "\\", with: "/")
        let parts = relative.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !relative.hasPrefix("/"), parts.allSatisfy(isPlainName),
              !parts.contains(where: { $0.contains(":") }) else { return nil }
        let folder = gameFolder.appendingPathComponent(parts.joined(separator: "/"), isDirectory: true)
        var isFolder: ObjCBool = false
        return fileManager.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue ? folder : nil
    }

    /// Every launch that could be the one for playing on a Windows desktop, the likeliest first. Steam's list can
    /// hold entries for programs only the developer's own branches have (Hogwarts Legacy lists a test program before
    /// the game), so the caller takes the first one whose program is installed.
    public static func ranked(_ launches: [SteamAppInfo.Launch], activeBeta: String = "") -> [SteamAppInfo.Launch] {
        let usable = launches.filter { launch in
            (launch.oslist.isEmpty || launch.oslist.contains("windows"))
                && isForBranch(launch, activeBeta: activeBeta) && !launch.needsDLC
                && !["vr", "server", "editor", "manual"].contains(launch.type)
                && launch.executable.lowercased().hasSuffix(".exe")
        }
        let rank = ["default": 0, "": 0, "option1": 1, "option2": 2, "option3": 3, "none": 4]
        return usable.enumerated().sorted { a, b in
            (rank[a.element.type] ?? 5, a.element.osarch == "32" ? 1 : 0, a.offset)
                < (rank[b.element.type] ?? 5, b.element.osarch == "32" ? 1 : 0, b.offset)
        }.map(\.element)
    }

    /// A copy of a library entry that starts its game through Steam, set to start the game's program directly.
    /// Nil when Steam's cache doesn't say how, or the path it gives would leave the game's folder.
    public static func directGame(for game: Game, steamFolder: URL, apps: [UInt32: SteamAppInfo],
                                  prefix: URL? = nil, fileManager: FileManager = .default) -> (game: Game, launch: SteamAppInfo.Launch)? {
        try? directGameOrRefusal(for: game, steamFolder: steamFolder, apps: apps, prefix: prefix, fileManager: fileManager).get()
    }

    /// `directGame`, with the reason when there is none.
    public static func directGameOrRefusal(for game: Game, steamFolder: URL, apps: [UInt32: SteamAppInfo], prefix: URL? = nil,
                                           fileManager: FileManager = .default) -> Result<(game: Game, launch: SteamAppInfo.Launch), Refusal> {
        guard let appID = CoverArt.steamAppID(of: game).flatMap(UInt32.init) else { return .failure(.notASteamGame) }
        guard let info = apps[appID] else { return .failure(apps.isEmpty ? .cacheUnreadable : .notInCache) }
        // The game may be in another of Steam's library folders, such as one on an external drive.
        let library = prefix.map { SteamLibraryFolders.folder(holding: appID, steamFolder: steamFolder, prefix: $0, fileManager: fileManager) } ?? steamFolder
        let manifest = library.appendingPathComponent("steamapps/appmanifest_\(appID).acf")
        let manifestValues = (try? String(contentsOf: manifest, encoding: .utf8)).map { StoreLibraryScanner.vdfValues($0) } ?? [:]
        // The branch the game is installed from: empty for the ordinary one.
        let activeBeta = manifestValues.first { $0.key.lowercased() == "betakey" }?.value ?? ""
        guard let installDirectory = manifestValues["installdir"] ?? (info.installDirectory.isEmpty ? nil : info.installDirectory),
              isPlainName(installDirectory) else { return .failure(.noFolder) }
        let folder = library.appendingPathComponent("steamapps/common/\(installDirectory)", isDirectory: true)
        // The likeliest launch whose program is installed: an entry for a program this copy doesn't have is passed over.
        func path(of launch: SteamAppInfo.Launch) -> String? {
            let relative = launch.executable.replacingOccurrences(of: "\\", with: "/")
            let parts = relative.split(separator: "/").map(String.init)
            guard !parts.isEmpty, !relative.hasPrefix("/"), parts.allSatisfy(isPlainName),
                  fileManager.fileExists(atPath: folder.appendingPathComponent(relative).path) else { return nil }
            return relative
        }
        let candidates = ranked(info.launches, activeBeta: activeBeta)
        guard !candidates.isEmpty else { return .failure(.noWindowsLaunch) }
        // An entry that names a folder to start in is used when that folder is there (`workingFolder`); one whose
        // folder isn't was refused before and still is.
        guard let launch = candidates.first(where: { path(of: $0) != nil }), let relative = path(of: launch),
              launch.workingDirectory.isEmpty || workingFolder(of: launch, gameFolder: folder, fileManager: fileManager) != nil
        else { return .failure(.programNotInstalled) }

        var direct = game
        direct.folder = folder
        direct.executableRelativePath = relative
        direct.arguments = splitArguments(launch.arguments) + LauncherSkip.arguments(forSteamApp: appID)
        // What Steam sets for a game it starts; steam_api then joins the running Steam instead of restarting the game through it.
        direct.environment["SteamAppId"] = String(appID)
        direct.environment["SteamGameId"] = String(appID)
        // Also set by Steam for a game it starts: the overlay and Steam Input read which game is running from these.
        direct.environment["SteamOverlayGameId"] = String(appID)
        direct.environment["SteamClientLaunch"] = "1"
        direct.environment["SteamEnv"] = "1"
        return .success((direct, launch))
    }

    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    /// Splits Steam's argument string the way Windows does for simple cases: spaces separate, quotes group.
    public static func splitArguments(_ text: String) -> [String] {
        var out: [String] = [], current = "", quoted = false, started = false
        for character in text {
            if character == "\"" { quoted.toggle(); started = true }
            else if character == " " && !quoted { if started { out.append(current) }; current = ""; started = false }
            else { current.append(character); started = true }
        }
        if started { out.append(current) }
        return out
    }

    /// Whether Steam has signed in since `since`, from its `logs/connection_log.txt`. Each state change is a line such
    /// as `[2026-11-07 19:45:47] [Logged On, 4, 7] [U:1:…] …`, stamped in local time; the latest one counts.
    public static func signedIn(connectionLog: String, since: Date, timeZone: TimeZone = .current) -> Bool {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var state: String?
        for line in connectionLog.split(whereSeparator: \.isNewline) {
            // "[<date>] [<state>, …]": the second bracket holds a state only when a comma follows its first word(s).
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]"),
                  let date = format.date(from: String(line[line.index(after: line.startIndex)..<close])),
                  date >= since.addingTimeInterval(-1) else { continue }
            let rest = line[line.index(after: close)...].drop { $0 == " " }
            guard rest.hasPrefix("["), let comma = rest.firstIndex(of: ","), let end = rest.firstIndex(of: "]"), comma < end
            else { continue }
            state = String(rest[rest.index(after: rest.startIndex)..<comma])
        }
        return state == "Logged On"
    }
}
