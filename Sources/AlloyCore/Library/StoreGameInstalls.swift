import Foundation

/// A game to install through a store's app, from a store link or Steam app ID the person pasted.
///
/// Stores keep the list of games someone owns behind their sign-in (Steam's Web API needs a key, Epic's library API
/// the launcher's token), and Alloy doesn't handle store credentials. So Alloy hands the game to the store app itself:
/// Steam opens its install dialog for the app ID, Epic's launcher opens the game's page with its Install button. The
/// store checks ownership and downloads into its environment; Alloy shows the progress and adds the game when done.
public struct StoreGameLink: Equatable, Sendable {
    public var store: GameStore
    /// Steam app ID, or Epic product slug.
    public var id: String

    /// What the store app is started with.
    public var address: String {
        switch store {
        case .epic: return "com.epicgames.launcher://store/product/\(id)"
        default: return "steam://install/\(id)"
        }
    }

    public var summary: String {
        switch store {
        case .epic: return "Epic Games Store: \(id)"
        default: return "Steam app \(id)"
        }
    }

    /// Accepts a Steam app ID, a Steam store, community or SteamDB link, a `steam://` link, an Epic Games Store
    /// link or a `com.epicgames.launcher://` store link. Anything else, or any character an ID can't have, is refused,
    /// because the result is passed to the store app.
    public static func parse(_ text: String) -> StoreGameLink? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func steamID(_ v: Substring?) -> StoreGameLink? {
            guard let v, (1...10).contains(v.count), v.allSatisfy({ $0.isASCII && $0.isNumber }), v != "0" else { return nil }
            return StoreGameLink(store: .steam, id: String(v))
        }
        func epicSlug(_ v: Substring?) -> StoreGameLink? {
            let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
            guard let v = v?.lowercased(), (1...100).contains(v.count), v.allSatisfy(allowed.contains),
                  v.first != "-" else { return nil }
            return StoreGameLink(store: .epic, id: v)
        }
        if let id = steamID(Substring(s)) { return id }
        let lower = s.lowercased()
        if lower.hasPrefix("steam://") {
            // steam://install/570, steam://run/570, steam://rungameid/570, steam://store/570
            let parts = s.dropFirst("steam://".count).split(separator: "/")
            guard parts.count >= 2, ["install", "run", "rungameid", "store"].contains(parts[0].lowercased()) else { return nil }
            return steamID(parts[1])
        }
        if lower.hasPrefix("com.epicgames.launcher://store/") {
            let parts = s.dropFirst("com.epicgames.launcher://store/".count).split(separator: "/")
            guard parts.count >= 2, ["product", "p"].contains(parts[0].lowercased()) else { return nil }
            return epicSlug(parts[1])
        }
        let withScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://") ? s : "https://" + s
        guard let url = URL(string: withScheme), let host = url.host?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        func after(_ marker: String) -> Substring? {
            guard let i = path.firstIndex(where: { $0.lowercased() == marker }), i + 1 < path.count else { return nil }
            return Substring(path[i + 1])
        }
        switch host {
        case "store.steampowered.com", "steamcommunity.com", "www.steamcommunity.com", "steamdb.info":
            return steamID(after("app"))
        case "store.epicgames.com", "www.epicgames.com", "epicgames.com":
            return epicSlug(after("p") ?? after("product"))
        default:
            return nil
        }
    }
}

/// A game a store app is downloading into its environment, read from the store's own files.
public struct StoreDownload: Equatable, Identifiable, Sendable {
    public var store: GameStore
    public var id: String
    public var name: String
    /// 0…1 when it can be told: from the bytes already on disk against the size the store expects.
    public var fraction: Double?
    public var paused: Bool
    /// Bytes on disk so far and the size when done, when known.
    public var doneBytes: Int64?
    public var totalBytes: Int64?

    public init(store: GameStore, id: String, name: String, fraction: Double?, paused: Bool,
                doneBytes: Int64? = nil, totalBytes: Int64? = nil) {
        self.store = store; self.id = id; self.name = name; self.fraction = fraction; self.paused = paused
        self.doneBytes = doneBytes; self.totalBytes = totalBytes
    }
}

public enum StoreDownloads {
    public static func current(of store: GameStore, in prefix: WinePrefix, fileManager: FileManager = .default) -> [StoreDownload] {
        switch store {
        case .steam: return steam(in: prefix, fileManager: fileManager)
        case .epic: return epic(in: prefix, fileManager: fileManager)
        default: return []
        }
    }

    /// Steam writes `steamapps/appmanifest_<id>.acf` as soon as a download starts and, while Steam runs, doesn't update
    /// its `BytesDownloaded` until the download ends or pauses, so that alone reads 0% throughout. The files Steam is
    /// writing grow on disk, though: in `steamapps/downloading/<id>` and, for a new install, in `common/<installdir>`.
    /// Steam creates them at full size first, so only the space really used counts (allocated, not apparent, size),
    /// measured against `BytesToStage`, the size once installed. Bit 4 of StateFlags means installed, 512 paused.
    static func steam(in prefix: WinePrefix, fileManager: FileManager) -> [StoreDownload] {
        guard let steam = StoreInstaller.executable(of: .steam, in: prefix) else { return [] }
        let apps = steam.deletingLastPathComponent().appendingPathComponent("steamapps")
        let files = (try? fileManager.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("appmanifest_") && $0.pathExtension == "acf" }
            .compactMap { url -> StoreDownload? in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let v = StoreLibraryScanner.vdfValues(text)
                guard let id = v["appid"], !id.isEmpty, id.allSatisfy(\.isNumber), id != "228980",
                      let flags = v["StateFlags"].flatMap(Int.init), flags & 4 == 0 else { return nil }
                let toDownload = v["BytesToDownload"].flatMap(Double.init) ?? 0
                let downloaded = v["BytesDownloaded"].flatMap(Double.init) ?? 0
                var fraction = toDownload > 0 ? min(1, downloaded / toDownload) : nil
                var done: Int64?, total: Int64?
                if let stage = v["BytesToStage"].flatMap(Int64.init), stage > 0 {
                    var onDisk = allocatedSize(apps.appendingPathComponent("downloading").appendingPathComponent(id), fileManager: fileManager)
                    // A new install (nothing on disk yet) also counts what Steam has already moved into place.
                    if v["SizeOnDisk"] == "0", let folder = v["installdir"], isPlainName(folder) {
                        onDisk += allocatedSize(apps.appendingPathComponent("common").appendingPathComponent(folder), fileManager: fileManager)
                    }
                    let measured = min(0.99, Double(onDisk) / Double(stage))
                    if measured > (fraction ?? 0) { fraction = measured; done = min(onDisk, stage); total = stage }
                }
                return StoreDownload(store: .steam, id: id, name: v["name"].flatMap { $0.isEmpty ? nil : $0 } ?? "Steam app \(id)",
                                     fraction: fraction, paused: flags & 512 != 0, doneBytes: done, totalBytes: total)
            }
            .sorted { $0.name < $1.name }
    }

    /// Epic's launcher writes the game's `.item` manifest when an install starts, with `bIsIncompleteInstall` set
    /// until it finishes. Progress is what is in its `InstallLocation` so far against its `InstallSize`.
    static func epic(in prefix: WinePrefix, fileManager: FileManager) -> [StoreDownload] {
        let folder = prefix.path.appendingPathComponent("drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests")
        let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "item" }
            .compactMap { url -> StoreDownload? in
                guard let data = try? Data(contentsOf: url),
                      let item = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      (item["bIsIncompleteInstall"] as? Bool) == true,
                      let name = item["DisplayName"] as? String, !name.isEmpty else { return nil }
                var fraction: Double?, done: Int64?, total: Int64?
                if let size = (item["InstallSize"] as? NSNumber)?.int64Value, size > 0,
                   let location = item["InstallLocation"] as? String, let folder = driveCFolder(location, in: prefix) {
                    let onDisk = allocatedSize(folder, fileManager: fileManager)
                    fraction = min(0.99, Double(onDisk) / Double(size))
                    done = min(onDisk, size); total = size
                }
                return StoreDownload(store: .epic, id: (item["AppName"] as? String) ?? name, name: name, fraction: fraction,
                                     paused: false, doneBytes: done, totalBytes: total)
            }
            .sorted { $0.name < $1.name }
    }

    /// Space really used by the files under `url`. Files a store creates at full size before filling them in take
    /// almost none, so this follows the download.
    static func allocatedSize(_ url: URL, fileManager: FileManager) -> Int64 {
        guard let walker = fileManager.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isSymbolicLinkKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { walker.skipDescendants(); continue }
            total += Int64(values?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains(":")
    }

    /// The folder in the environment for a `C:\…` path, or nil for any other drive or a path that climbs out.
    static func driveCFolder(_ windowsPath: String, in prefix: WinePrefix) -> URL? {
        guard windowsPath.lowercased().hasPrefix("c:") else { return nil }
        let parts = windowsPath.dropFirst(2).split(whereSeparator: { $0 == "\\" || $0 == "/" }).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains(":") }) else { return nil }
        return parts.reduce(prefix.path.appendingPathComponent("drive_c")) { $0.appendingPathComponent($1) }
    }
}
