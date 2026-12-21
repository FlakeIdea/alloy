import AppKit
import AlloyCore

/// A game's files on their way to another drive (the game's menu › Move to Another Drive).
struct GameMoveState: Equatable {
    var needed: Int64
    var copied: Int64

    /// "Moving… 42%"
    var buttonLabel: String {
        guard needed > 0 else { return "Moving…" }
        return "Moving… \(Int((Double(min(copied, needed)) / Double(needed) * 100).rounded(.down)))%"
    }
}

extension AppModel {
    /// "on this Mac" or "on “Drive name”", following a folder that is a link to where it really is.
    static func diskSummary(of folder: URL) -> String {
        let name = diskName(of: folder.resolvingSymlinksInPath())
        return name == "this Mac" ? "on this Mac" : "on \(name)"
    }

    private static func diskName(of folder: URL) -> String {
        let parts = folder.standardizedFileURL.pathComponents
        return parts.count > 2 && parts[1] == "Volumes" ? "“\(parts[2])”" : "this Mac"
    }

    /// The Steam page's menu › Install Games on Another Drive: gives Steam a library folder in the folder chosen.
    func addSteamLibrary(for store: Game) {
        guard let prefix = prefix(store.prefixID),
              let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() else {
            alert = AlertItem(title: "Steam isn't installed yet", message: "Install Steam from the Stores page first, then choose the drive for its games.")
            return
        }
        if isRunning(in: prefix) {
            alert = AlertItem(title: "Quit Steam first",
                              message: "Steam saves its list of drives when it quits, which would undo this. Quit Steam (Steam › Exit), then choose the drive again.")
            return
        }
        guard let chosen = AppModel.chooseFolder(prompt: "Install Steam Games Here") else { return }
        do {
            let added = try SteamLibraryFolders.addLibrary(at: chosen, steamFolder: steam, prefix: prefix.path)
            let disk = AppModel.diskName(of: added.folder)
            alert = AlertItem(title: added.isNew ? "Steam can now install games on \(disk)" : "Steam already installs games there",
                              message: "When you install a game, Steam's install window has a drive menu: choose drive \(added.drive) (“SteamLibrary”). "
                                + "Games already installed can be moved there from each game's page: More › Move to Another Drive. Keep the drive connected while you play.")
        } catch {
            alert = AlertItem(title: "Steam can't use that folder", message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// A game's menu › Move to Another Drive: asks for the folder, then moves the game's files there.
    func moveGame(_ game: Game) {
        guard gameMoves[game.id] == nil else { return }
        let prefix = prefix(game.prefixID)
        if let prefix, isRunning(in: prefix) {
            alert = AlertItem(title: "Close what's running first",
                              message: "Something is still running in “\(prefix.name)”. Quit the game, Steam or launcher, then move the game.")
            return
        }
        let appID = CoverArt.steamAppID(of: game).flatMap(UInt32.init)
        let steam = prefix.flatMap { StoreInstaller.executable(of: .steam, in: $0)?.deletingLastPathComponent() }
        guard let chosen = AppModel.chooseFolder(prompt: "Move Game Here") else { return }
        gameMoves[game.id] = GameMoveState(needed: 0, copied: 0)
        let id = game.id
        Task {
            let outcome = await Task.detached { () -> Result<(URL?, URL), Error> in
                do {
                    let plan: GameRelocation.Plan
                    var landed = chosen
                    if let appID {
                        guard let steam, let prefix else { throw GameRelocation.Problem.noSteam }
                        let libraries = SteamLibraryFolders.folders(steamFolder: steam, prefix: prefix.path)
                        // Checked before a library is made on the drive, so a game that can't move leaves nothing behind.
                        guard libraries.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("steamapps/appmanifest_\(appID).acf").path) })
                        else { throw GameRelocation.Problem.notInstalled }
                        let added = try SteamLibraryFolders.addLibrary(at: chosen, steamFolder: steam, prefix: prefix.path)
                        landed = added.folder
                        plan = try GameRelocation.planSteamMove(appID: appID, libraries: libraries, to: added.folder)
                    } else if GameStore.store(for: game) != nil {
                        // A game another store starts (Epic): its files are where the store's own list says. They move
                        // only when a link can stay behind in the environment, so the store still finds them.
                        guard let prefix, let installed = GameScanCache.scanned(game, in: prefix) else { throw GameRelocation.Problem.notInstalled }
                        plan = try GameRelocation.planFolderMove(game: installed, prefix: prefix.path, chosen: chosen)
                        if case .folder(_, _, let leaveLink) = plan.kind, !leaveLink { throw GameRelocation.Problem.outsideItsStore }
                    } else {
                        plan = try GameRelocation.planFolderMove(game: game, prefix: prefix?.path, chosen: chosen)
                    }
                    let needed = plan.needed
                    Task { @MainActor [weak self] in self?.gameMoves[id]?.needed = needed }
                    var last = Date.distantPast
                    let folder = try GameRelocation.run(plan, progress: { copied in
                        guard Date().timeIntervalSince(last) > 0.25 else { return }
                        last = Date()
                        Task { @MainActor [weak self] in self?.gameMoves[id]?.copied = copied }
                    })
                    return .success((folder, landed))
                } catch {
                    return .failure(error)
                }
            }.value
            gameMoves[id] = nil
            switch outcome {
            case .failure(let error):
                alert = AlertItem(title: "“\(game.name)” wasn't moved",
                                  message: "The game is still where it was. \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            case .success(let (folder, landed)):
                if let folder, GameStore.store(for: game) == nil, var changed = self.game(id) {
                    changed.folder = folder
                    save(changed)
                }
                alert = AlertItem(title: "“\(game.name)” moved",
                                  message: "Its files are now on \(AppModel.diskName(of: landed)). Keep that drive connected while you play.")
            }
        }
    }

    /// Where a game's files are, for the lists of games on store pages: nil when Alloy can't tell (a store whose
    /// list of installed games it doesn't read). Reads the store's files, so call it off the main thread.
    nonisolated static func installFolder(of game: Game, prefix: WinePrefix?) -> URL? {
        guard GameStore.store(for: game) != nil else { return game.folder }
        guard let prefix else { return nil }
        if let appID = CoverArt.steamAppID(of: game).flatMap(UInt32.init),
           let steam = StoreInstaller.executable(of: .steam, in: prefix)?.deletingLastPathComponent() {
            return SteamLibraryFolders.folders(steamFolder: steam, prefix: prefix.path)
                .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("steamapps/appmanifest_\(appID).acf").path) }
        }
        return GameScanCache.scanned(game, in: prefix)?.folder
    }

    /// Where new environments (and the games stores install in them) go, in words for Setup.
    var storageSummary: String {
        let folder = settings.prefixStorageLocation
        let disk = AppModel.diskName(of: folder)
        return disk == "this Mac" ? "On this Mac." : "On \(disk), in “\(folder.lastPathComponent)”."
    }
}
