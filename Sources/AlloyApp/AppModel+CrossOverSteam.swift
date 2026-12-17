import Foundation
import AlloyCore

/// Steam games already downloaded in CrossOver, played through Steam in Alloy (`CrossOverSteam`).
extension AppModel {
    /// Alloy's Steam folder (holding steam.exe) and its environment, when Steam is installed in Alloy.
    var alloySteam: (folder: URL, prefix: WinePrefix)? {
        guard let entry = storeEntry(.steam), let prefix = prefix(entry.prefixID),
              let exe = StoreInstaller.executable(of: .steam, in: prefix) else { return nil }
        return (exe.deletingLastPathComponent(), prefix)
    }

    /// Reads CrossOver's bottles (only when the person asks) for Steam libraries with installed games.
    func findCrossOverSteamGames() async -> [CrossOverSteam.Library] {
        await Task.detached { CrossOverSteam.libraries() }.value
    }

    /// Reads a folder the person chose (another Wine wrapper's bottle, a Steam folder or library) for Steam games.
    func findSteamGames(in folder: URL) async -> [CrossOverSteam.Library] {
        await Task.detached { CrossOverSteam.libraries(in: folder) }.value
    }

    /// Adds the libraries to Steam in Alloy, then lists their games in the library. Steam must be quit: it rewrites
    /// its list of folders when it closes. Returns what happened, shown in the store window (an alert from the main
    /// window can't appear while that window is open).
    func addCrossOverSteamGames(_ libraries: [CrossOverSteam.Library], from source: String = "CrossOver") -> (ok: Bool, message: String) {
        guard let steam = alloySteam else {
            return (false, "Steam isn't installed in Alloy yet. Install it above, sign in once and quit it, then add your games from \(source).")
        }
        guard !steamProgramRunning(in: steam.prefix) else {
            return (false, "Steam in Alloy is open. Quit it (Steam › Exit), then try again: Steam rewrites its list of game folders as it closes.")
        }
        do {
            let added = try CrossOverSteam.add(libraries, toSteamFolder: steam.folder)
            importStoreGames()
            let count = libraries.reduce(0) { $0 + $1.games.count }
            return (true, added == 0
                ? "Steam in Alloy already has these folders, so the games are in your library."
                : "\(count) game\(count == 1 ? "" : "s") from \(source) \(count == 1 ? "is" : "are") in your library and start through Steam in Alloy, without downloading again. The first time, Steam checks the files. Steam in Alloy and \(source) now share these games: open only one of the two Steams at a time, and either may update them.")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
