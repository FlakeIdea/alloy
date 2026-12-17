import Foundation

/// Anti-cheat a game ships, found by the folders and files it installs. Shown before the first start, so people know
/// why an online mode may refuse to run. Alloy never alters or gets around anti-cheat.
public enum AntiCheat {
    static let markers: [(name: String, entries: Set<String>)] = [
        ("Easy Anti-Cheat", ["easyanticheat", "easyanticheat_eos", "easyanticheat_eos_setup.exe", "easyanticheat_setup.exe",
                             "start_protected_game.exe"]),
        ("BattlEye", ["battleye", "beservice.exe", "beservice_x64.exe"]),
        ("Riot Vanguard", ["vgc.exe", "vgk.sys"]),
        ("EA anticheat", ["eaanticheat.gameservicelauncher.exe", "eaanticheat.installer.exe", "eaanticheat.gameservice.dll"]),
        ("nProtect GameGuard", ["gameguard.des", "gameguard"]),
        ("XIGNCODE3", ["xigncode", "x3.xem"]),
        ("Tencent ACE", ["anticheatexpert", "ace-base.sys", "ace-base64.dll"]),
    ]

    /// Names of the anti-cheat systems found within five levels of the game folder. Stops after some thousand
    /// entries so a huge folder stays quick.
    public static func detect(in folder: URL, fileManager: FileManager = .default) -> [String] {
        guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [String] = []
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > 12000 { break }
            // Unreal games keep it under <Project>/Binaries/Win64, five levels down.
            if walker.level >= 5 { walker.skipDescendants() }
            // Game data is never where anti-cheat lives, and is most of the files.
            if ["content", "paks", "data", "assets", "movies", "localization", "shadercache", "streamingassets"].contains(url.lastPathComponent.lowercased()) {
                walker.skipDescendants(); continue
            }
            let name = url.lastPathComponent.lowercased()
            for marker in markers where !found.contains(marker.name) && marker.entries.contains(name) {
                found.append(marker.name)
            }
            if found.count == markers.count { break }
        }
        return markers.map(\.name).filter(found.contains)
    }
}
