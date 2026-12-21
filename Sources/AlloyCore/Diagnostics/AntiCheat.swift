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

    /// Easy Anti-Cheat and BattlEye have Wine support, but only on Linux, through Valve's Proton runtime, and only for
    /// games whose developer turned it on (Elden Ring has). That runtime has no macOS version, so on a Mac they can't
    /// start. The others need Windows' own kernel, which Wine doesn't have.
    static let withLinuxWineSupport: Set<String> = ["Easy Anti-Cheat", "BattlEye"]

    /// What a person should know about the anti-cheat found, in plain words.
    public static func explanation(for names: [String]) -> String {
        let list = names.joined(separator: " and ")
        let proton = names.filter(withLinuxWineSupport.contains), kernel = names.filter { !withLinuxWineSupport.contains($0) }
        var parts = ["This game uses \(list)."]
        if !proton.isEmpty {
            parts.append("\(proton.joined(separator: " and ")) can work with Wine, but only on Linux through Valve’s Proton, and only when the game’s developer allows it. There’s no version of that for a Mac, so it can’t start here, and online modes that need it won’t open.")
        }
        if !kernel.isEmpty {
            parts.append("\(kernel.joined(separator: " and ")) runs inside Windows’ own system core, which Wine doesn’t have, so games that need it at start won’t run.")
        }
        parts.append("Offline and single-player modes often still work. Alloy does not get around anti-cheat.")
        return parts.joined(separator: " ")
    }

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
