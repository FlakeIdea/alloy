import Foundation

/// The game program behind a library entry that starts a game through its store. The entry itself runs the store app
/// (steam.exe, the Epic launcher), whose files name every DirectX version, so reading them would make every store game
/// look like DirectX 11 and hide which ones need D3DMetal or have frame generation. Used only to read the game's files.
public enum StoreGameProgram {
    /// The entry with its folder and program set to the game's own. Nil for a store app, or when the store's files
    /// don't say where the game is (not installed yet, or the store hasn't written its cache).
    public static func game(for entry: Game, in prefix: WinePrefix, fileManager: FileManager = .default) -> Game? {
        guard StoreLibraryScanner.startsAGame(entry), let store = GameStore.store(for: entry) else { return nil }
        switch store {
        case .steam:
            guard let steam = StoreInstaller.executable(of: .steam, in: prefix, fileManager: fileManager)?.deletingLastPathComponent()
            else { return nil }
            return SteamDirectLaunch.directGame(for: entry, steamFolder: steam, apps: SteamAppInfoReader.apps(steamFolder: steam),
                                                fileManager: fileManager)?.game
        case .epic:
            return epicGame(for: entry, in: prefix, fileManager: fileManager)
        default:
            return nil
        }
    }

    /// Epic's `.item` manifest for the game named in the entry's launch address gives its folder and program.
    static func epicGame(for entry: Game, in prefix: WinePrefix, fileManager: FileManager) -> Game? {
        guard let address = entry.arguments.last, let appName = epicAppName(in: address) else { return nil }
        let folder = prefix.path.appendingPathComponent("drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests")
        let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension.lowercased() == "item" {
            guard let data = try? Data(contentsOf: url),
                  let item = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (item["AppName"] as? String) == appName,
                  let location = item["InstallLocation"] as? String,
                  let launch = item["LaunchExecutable"] as? String,
                  let installFolder = StoreDownloads.driveCFolder(location, in: prefix) else { continue }
            let relative = launch.replacingOccurrences(of: "\\", with: "/")
            let parts = relative.split(separator: "/").map(String.init)
            guard !parts.isEmpty, !relative.hasPrefix("/"), parts.allSatisfy(SteamDirectLaunch.isPlainName),
                  !parts.contains(where: { $0.contains(":") }),
                  fileManager.fileExists(atPath: installFolder.appendingPathComponent(relative).path) else { return nil }
            var game = entry
            game.folder = installFolder
            game.executableRelativePath = relative
            return game
        }
        return nil
    }

    /// `com.epicgames.launcher://apps/<namespace>%3A<catalog>%3A<app>?action=launch…` → `<app>`.
    static func epicAppName(in address: String) -> String? {
        guard address.hasPrefix("com.epicgames.launcher://apps/") else { return nil }
        let path = address.dropFirst("com.epicgames.launcher://apps/".count).split(separator: "?").first.map(String.init) ?? ""
        let name = path.components(separatedBy: "%3A").last ?? ""
        return name.isEmpty ? nil : name
    }
}
