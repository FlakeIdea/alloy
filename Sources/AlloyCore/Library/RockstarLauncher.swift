import Foundation

/// Rockstar's games (Grand Theft Auto V, Red Dead Redemption 2 and others) only start through the Rockstar Games
/// Launcher, whichever store they were bought in. Added to Alloy by their own program, with no launcher in the
/// environment, they close in a few seconds with nothing to say why (20 Dec reports: "i need a rockstar launcher").
/// Said on the game's page before the first start.
public enum RockstarLauncher {
    static let programs: Set<String> = ["gta5.exe", "gta5_enhanced.exe", "playgtav.exe", "rdr2.exe", "playrdr2.exe", "rdr.exe",
                                        "gtaiv.exe", "playgtaiv.exe", "lanoire.exe", "maxpayne3.exe", "playmaxpayne3.exe", "bully.exe"]

    public static func isRockstarGame(_ program: URL) -> Bool { programs.contains(program.lastPathComponent.lowercased()) }

    /// The launcher's own program in an environment, where its installer puts it.
    public static func launcher(in prefix: URL, fileManager: FileManager = .default) -> URL? {
        ["drive_c/Program Files/Rockstar Games/Launcher/Launcher.exe",
         "drive_c/Program Files (x86)/Rockstar Games/Launcher/Launcher.exe"]
            .map { prefix.appendingPathComponent($0) }.first { fileManager.fileExists(atPath: $0.path) }
    }

    /// Nil for anything but a Rockstar game added by its own program in an environment without the launcher. A game
    /// a store starts is left alone: the store installs the launcher with the game.
    public static func finding(for game: Game, prefix: URL?, fileManager: FileManager = .default) -> DiagnosticFinding? {
        guard GameStore.store(for: game) == nil, isRockstarGame(game.executableURL), let prefix,
              launcher(in: prefix, fileManager: fileManager) == nil else { return nil }
        return DiagnosticFinding(kind: .launcherStub, severity: .warning,
            title: "\(game.name) needs the Rockstar Games Launcher",
            detail: "Rockstar's games only start through the Rockstar Games Launcher, and this game's environment doesn't have it. Started by itself, \(game.executableURL.lastPathComponent) closes after a few seconds.",
            suggestion: "Start the game from the store it came from inside Alloy (Steam or Epic install the launcher with the game), or run Rockstar's launcher installer in this game's environment: More (•••) › Run a Program in This Environment.",
            subject: "rockstar-launcher", evidence: nil)
    }
}
