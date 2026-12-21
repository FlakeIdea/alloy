import Foundation

/// A game that starts through a store (Steam, Epic…) lives in the store's environment: the store, its sign-in and the
/// game's files are all there. Running it from any other environment breaks the store's start-up, so it stays put.
public enum StoreGameHome {
    /// The Alloy environment that holds the game's files, for a game that starts through a store.
    public static func home(of game: Game, among prefixes: [WinePrefix]) -> WinePrefix? {
        guard StoreLibraryScanner.startsAGame(game) else { return nil }
        let folder = game.folder.standardizedFileURL.path
        return prefixes.first { prefix in
            (folder + "/").hasPrefix(prefix.path.standardizedFileURL.path + "/")
        }
    }

    /// Store games that were moved to another environment go back to the one holding their files, and entries that
    /// are then the same game twice are merged into the first one added (keeping the latest play date).
    /// Returns the entries to save and the ids of the duplicates to remove.
    public static func repair(_ games: [Game], prefixes: [WinePrefix]) -> (changed: [Game], removed: [UUID]) {
        var changed: [UUID: Game] = [:]
        var current = games
        for index in current.indices {
            guard let home = home(of: current[index], among: prefixes), current[index].prefixID != home.id else { continue }
            current[index].prefixID = home.id
            current[index].runtimeID = nil
            changed[current[index].id] = current[index]
        }
        var removed: [UUID] = []
        var firstOfKind: [String: Int] = [:]
        for index in current.indices.sorted(by: { current[$0].dateAdded < current[$1].dateAdded }) {
            let game = current[index]
            guard StoreLibraryScanner.startsAGame(game), let prefixID = game.prefixID else { continue }
            let key = [prefixID.uuidString, game.folder.standardizedFileURL.path, game.executableRelativePath.lowercased()]
                .joined(separator: "|") + "|" + game.arguments.joined(separator: " ")
            guard let keep = firstOfKind[key] else { firstOfKind[key] = index; continue }
            if let played = game.lastPlayed, played > (current[keep].lastPlayed ?? .distantPast) {
                current[keep].lastPlayed = played
                changed[current[keep].id] = current[keep]
            }
            removed.append(game.id)
            changed[game.id] = nil
        }
        return (Array(changed.values), removed)
    }
}

/// Launchers that a game opens before itself and that don't run under Wine, with the arguments the game takes to
/// skip them. Cyberpunk 2077's REDlauncher (a Qt web view) crashes under Wine; `--launcher-skip` starts the game
/// straight away, which is also how CD Projekt documents skipping it.
public enum LauncherSkip {
    static let steamArguments: [UInt32: [String]] = [
        1091500: ["--launcher-skip"],   // Cyberpunk 2077
        292030: ["--launcher-skip"],    // The Witcher 3: Wild Hunt
    ]

    /// CD Projekt's REDprelauncher, when a game is added by that program: it takes the same argument, and starts the
    /// game it is set up for (The Witcher 3's launcher-configuration.json picks DirectX 11 or 12) without the launcher.
    public static func arguments(forProgram program: URL, current: [String]) -> [String] {
        let name = program.lastPathComponent.lowercased()
        // Nightdive's KEX engine (Rise of the Triad: Ludicrous Edition) picks Vulkan or OpenGL by itself, neither of
        // which is Alloy's engine: its reports showed no Direct3D device at all. The engine's own setting asks for
        // Direct3D 11. (From players' notes on KEX games; not run here, no copy.)
        if name == "rottex.exe" {
            return current.contains(where: { $0.lowercased() == "+r_rhirenderfamily" }) ? [] : ["+r_rhirenderfamily", "d3d11"]
        }
        guard name == "redprelauncher.exe",
              !current.contains(where: { $0.lowercased() == "--launcher-skip" }) else { return [] }
        return ["--launcher-skip"]
    }

    /// Arguments to add when starting the Steam app `appID`.
    public static func arguments(forSteamApp appID: UInt32) -> [String] { steamArguments[appID] ?? [] }

    /// A store entry's arguments, changed so Steam passes the skip arguments on: `steam://rungameid/<id>` can't carry
    /// arguments, `-applaunch <id> <arguments>` can.
    public static func steamStartArguments(_ arguments: [String]) -> [String] {
        guard let index = arguments.firstIndex(where: { $0.lowercased().hasPrefix("steam://rungameid/") }),
              let id = UInt32(arguments[index].dropFirst("steam://rungameid/".count).prefix { $0.isNumber }) else { return arguments }
        let extra = Self.arguments(forSteamApp: id)
        guard !extra.isEmpty else { return arguments }
        var out = arguments
        out.replaceSubrange(index...index, with: ["-applaunch", String(id)] + extra)
        return out
    }

    /// steam.exe's arguments with everything after `steam://rungameid/<id>` handed to the game: Steam ignores what
    /// follows the address, so a game's "Use DirectX 11" (-dx11) reached Steam, not the game (StarRupture, report
    /// 513, still started on DirectX 12). `-applaunch <id> <arguments>` gives them to the game, whether or not Steam
    /// is open. What comes before the address stays Steam's own (-silent, -cef-disable-gpu).
    public static func steamGameArguments(_ arguments: [String]) -> [String] {
        guard let index = arguments.firstIndex(where: { $0.lowercased().hasPrefix("steam://rungameid/") }),
              index < arguments.count - 1,
              let id = UInt32(arguments[index].dropFirst("steam://rungameid/".count).prefix { $0.isNumber }),
              String(id) == arguments[index].dropFirst("steam://rungameid/".count) else { return arguments }
        return Array(arguments[..<index]) + ["-applaunch", String(id)] + arguments[(index + 1)...]
    }
}
