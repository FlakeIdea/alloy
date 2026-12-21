import Foundation

/// Epic's rebuilt launcher, the "Epic Games Launcher Preview" (from 14 Oct 2026; Epic's site calls it the new Epic Games
/// Launcher). The regular launcher offers it ("restart with new launcher"), and its installer puts it in each Windows
/// user's own folder, under AppData\Local\Epic Games\Launcher.
///
/// It can't be used in Alloy yet: it draws its whole window with Microsoft Edge WebView2, which draws from processes of
/// its own into the launcher's window, and Wine on a Mac can't show a picture drawn into another process's window. The
/// window stays white (tested 19 Dec: launcher 0.137.0, WebView2 159; its page had finished loading behind it; telling
/// Wine to report Windows 8 to WebView2 stops its graphics process restarting but still shows nothing). Once installed
/// it also takes over Epic's `com.epicgames.launcher://` links for the user, which the regular launcher and Epic's games
/// use to hand over to the launcher, so Epic never opened again (GitHub issue 4). The regular launcher works, so Alloy
/// keeps that one and offers to remove the new one with its own uninstaller.
public enum EpicLauncherPreview {
    /// Where its installer puts it, inside a Windows user's folder.
    static let pathInUserFolder = "AppData/Local/Epic Games/Launcher/EpicGamesLauncher.exe"

    /// Its installer's copy beside it, which is also its uninstaller ("EGLv2Setup.exe" in the first previews).
    static let uninstallerNames = ["EpicGamesLauncherSetup.exe", "EGLv2Setup.exe"]

    /// The new launcher's program in this environment, installed for any of its Windows users.
    public static func executable(in prefix: WinePrefix, fileManager: FileManager = .default) -> URL? {
        let users = prefix.path.appendingPathComponent("drive_c/users")
        guard let names = try? fileManager.contentsOfDirectory(atPath: users.path) else { return nil }
        return names.filter { $0 != "Public" && !$0.hasPrefix(".") }.sorted()
            .map { users.appendingPathComponent($0).appendingPathComponent(pathInUserFolder) }
            .first { fileManager.fileExists(atPath: $0.path) }
    }

    /// True for the new launcher's own program (the regular one lives under Program Files).
    public static func isPreview(_ program: URL) -> Bool {
        program.standardizedFileURL.path.lowercased().hasSuffix("/" + pathInUserFolder.lowercased())
            && program.standardizedFileURL.path.lowercased().contains("/drive_c/users/")
    }

    /// Its uninstaller run the way Windows' quiet uninstall runs it (`--silent --uninstall`): the launcher, its
    /// shortcuts and its link go, and the regular launcher's link counts again. Installed games stay (they only go
    /// with `--remove-games`, which Alloy never passes; its log says "remove_games=false"), and so does the regular
    /// launcher. Nil when the uninstaller isn't beside the launcher.
    public static func uninstaller(for preview: URL, prefix: WinePrefix, graphics: GraphicsConfiguration,
                                   fileManager: FileManager = .default) -> Game? {
        let folder = preview.deletingLastPathComponent()
        guard let name = uninstallerNames.first(where: { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) }) else {
            return nil
        }
        return Game(name: "Epic Games Launcher Preview Uninstall", folder: folder, executableRelativePath: name,
                    prefixID: prefix.id, arguments: ["--silent", "--uninstall"], graphics: graphics)
    }

    /// What Alloy says when it finds the new launcher in the environment of Epic's regular launcher.
    public static let explanation = "Epic Games works in Alloy with the regular Epic Games Launcher. Epic’s new launcher (the Epic Games Launcher Preview) is also installed here, and it can’t show its window on a Mac yet: it draws with Microsoft Edge WebView2, which Wine can’t show. While it’s installed, Epic opens it instead of the regular launcher, so Epic seems not to open.\n\nAlloy can remove the new launcher with its own uninstaller. Your games stay where they are. If Epic offers the new launcher again, keep the current one."
}
