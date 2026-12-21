import Foundation
import Testing
@testable import AlloyCore

@Suite struct GameRelocationTests {
    private let fm = FileManager.default

    /// An environment with Steam in it, one game installed, and an empty "other drive" folder.
    private func setUp(_ dir: TempDir) throws -> (prefix: URL, steam: URL, drive: URL) {
        let prefix = dir.url.appendingPathComponent("prefix")
        let steam = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        try fm.createDirectory(at: steam.appendingPathComponent("steamapps/common/My Game/data"), withIntermediateDirectories: true)
        try fm.createDirectory(at: steam.appendingPathComponent("config"), withIntermediateDirectories: true)
        try fm.createDirectory(at: prefix.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: prefix.appendingPathComponent("dosdevices/c:").path, withDestinationPath: "../drive_c")
        try fm.createSymbolicLink(atPath: prefix.appendingPathComponent("dosdevices/z:").path, withDestinationPath: "/")
        try Data("exe".utf8).write(to: steam.appendingPathComponent("steamapps/common/My Game/game.exe"))
        try Data("pak".utf8).write(to: steam.appendingPathComponent("steamapps/common/My Game/data/a.pak"))
        try Data("\"AppState\"\n{\n\t\"appid\"\t\t\"42\"\n\t\"installdir\"\t\t\"My Game\"\n}\n".utf8)
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_42.acf"))
        let list = "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"C:\\\\Program Files (x86)\\\\Steam\"\n\t\t\"apps\"\n\t\t{\n\t\t\t\"42\"\t\t\"7\"\n\t\t}\n\t}\n}\n"
        for file in ["config/libraryfolders.vdf", "steamapps/libraryfolders.vdf"] {
            try Data(list.utf8).write(to: steam.appendingPathComponent(file))
        }
        let drive = dir.url.appendingPathComponent("OtherDrive")
        try fm.createDirectory(at: drive, withIntermediateDirectories: true)
        return (prefix, steam, drive)
    }

    @Test func steamGetsALibraryOnTheOtherDrive() throws {
        let dir = TempDir()
        let (prefix, steam, drive) = try setUp(dir)
        let added = try SteamLibraryFolders.addLibrary(at: drive, steamFolder: steam, prefix: prefix, contentID: 123456)
        #expect(added.isNew && added.drive == "D:")
        #expect(added.folder.lastPathComponent == "SteamLibrary")
        #expect(try fm.destinationOfSymbolicLink(atPath: prefix.appendingPathComponent("dosdevices/d:").path) == drive.standardizedFileURL.path)
        #expect(fm.fileExists(atPath: drive.appendingPathComponent("SteamLibrary/steamapps/common").path))
        #expect(fm.fileExists(atPath: drive.appendingPathComponent("SteamLibrary/libraryfolder.vdf").path))
        for file in ["config/libraryfolders.vdf", "steamapps/libraryfolders.vdf"] {
            let text = try String(contentsOf: steam.appendingPathComponent(file), encoding: .utf8)
            #expect(SteamLibraryFolders.windowsPaths(inVDF: text) == [#"C:\Program Files (x86)\Steam"#, #"D:\SteamLibrary"#])
            #expect(text.contains("\t\"1\"\n\t{\n\t\t\"path\"\t\t\"D:\\\\SteamLibrary\"\n"))
            #expect(text.hasSuffix("}\n") && text.contains("\"42\"\t\t\"7\""))
        }
        // Alloy reads the new library, and its drive letter is one it keeps.
        let folders = SteamLibraryFolders.folders(steamFolder: steam, prefix: prefix)
        #expect(folders.count == 2 && folders[1].resolvingSymlinksInPath().path == added.folder.resolvingSymlinksInPath().path)
        #expect(SteamLibraryFolders.driveLetters(steamFolder: steam) == ["d:"])
        // Asking again changes nothing.
        let again = try SteamLibraryFolders.addLibrary(at: drive, steamFolder: steam, prefix: prefix, contentID: 99)
        #expect(!again.isNew && again.drive == "D:")
        #expect(SteamLibraryFolders.windowsPaths(inVDF: try String(contentsOf: steam.appendingPathComponent("config/libraryfolders.vdf"), encoding: .utf8)).count == 2)
        // A folder inside the environment is refused.
        #expect(throws: SteamLibraryFolders.AddProblem.insideEnvironment) {
            try SteamLibraryFolders.addLibrary(at: prefix.appendingPathComponent("drive_c/Games"), steamFolder: steam, prefix: prefix)
        }
    }

    @Test func aSteamInstallWithNoListYetGetsOne() throws {
        let dir = TempDir()
        let (prefix, steam, drive) = try setUp(dir)
        try fm.removeItem(at: steam.appendingPathComponent("config/libraryfolders.vdf"))
        try fm.removeItem(at: steam.appendingPathComponent("steamapps/libraryfolders.vdf"))
        _ = try SteamLibraryFolders.addLibrary(at: drive, steamFolder: steam, prefix: prefix, contentID: 5)
        let text = try String(contentsOf: steam.appendingPathComponent("config/libraryfolders.vdf"), encoding: .utf8)
        #expect(SteamLibraryFolders.windowsPaths(inVDF: text) == [#"C:\Program Files (x86)\Steam"#, #"D:\SteamLibrary"#])
    }

    @Test func aSteamGameMovesToTheOtherLibraryWithItsManifest() throws {
        let dir = TempDir()
        let (prefix, steam, drive) = try setUp(dir)
        let added = try SteamLibraryFolders.addLibrary(at: drive, steamFolder: steam, prefix: prefix, contentID: 1)
        let libraries = SteamLibraryFolders.folders(steamFolder: steam, prefix: prefix)
        let plan = try GameRelocation.planSteamMove(appID: 42, libraries: libraries, to: added.folder)
        #expect(plan.kind == .steam(appID: 42, installDir: "My Game", from: steam.standardizedFileURL, to: added.folder))
        #expect(try GameRelocation.run(plan) == nil)
        #expect(fm.fileExists(atPath: added.folder.appendingPathComponent("steamapps/common/My Game/data/a.pak").path))
        #expect(fm.fileExists(atPath: added.folder.appendingPathComponent("steamapps/appmanifest_42.acf").path))
        #expect(!fm.fileExists(atPath: steam.appendingPathComponent("steamapps/common/My Game").path))
        #expect(!fm.fileExists(atPath: steam.appendingPathComponent("steamapps/appmanifest_42.acf").path))
        #expect(SteamLibraryFolders.folder(holding: 42, steamFolder: steam, prefix: prefix).resolvingSymlinksInPath().path
                == added.folder.resolvingSymlinksInPath().path)
        // Already there, and a game Steam doesn't have.
        #expect(throws: GameRelocation.Problem.same) { try GameRelocation.planSteamMove(appID: 42, libraries: libraries, to: added.folder) }
        #expect(throws: GameRelocation.Problem.notInstalled) { try GameRelocation.planSteamMove(appID: 7, libraries: libraries, to: added.folder) }
    }

    @Test func aGameInsideItsEnvironmentLeavesALink() throws {
        let dir = TempDir()
        let (prefix, _, drive) = try setUp(dir)
        let folder = prefix.appendingPathComponent("drive_c/Games/Old Game")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("exe".utf8).write(to: folder.appendingPathComponent("old.exe"))
        let game = Game(name: "Old Game", folder: folder, executableRelativePath: "old.exe")
        let plan = try GameRelocation.planFolderMove(game: game, prefix: prefix, chosen: drive)
        guard case let .folder(from, to, leaveLink) = plan.kind else { Issue.record("not a folder move"); return }
        #expect(from.path == folder.standardizedFileURL.path && leaveLink)
        #expect(to.path == drive.standardizedFileURL.appendingPathComponent("Old Game").path)
        #expect(try GameRelocation.run(plan) == nil)
        #expect(fm.fileExists(atPath: drive.appendingPathComponent("Old Game/old.exe").path))
        #expect(GameRelocation.linkTarget(of: folder)?.path == drive.standardizedFileURL.appendingPathComponent("Old Game").path)
        #expect(fm.fileExists(atPath: game.executableURL.path))   // through the link
        // Moved on again: the link follows.
        let second = dir.url.appendingPathComponent("Second")
        try GameRelocation.run(try GameRelocation.planFolderMove(game: game, prefix: prefix, chosen: second))
        #expect(GameRelocation.linkTarget(of: folder)?.path == second.standardizedFileURL.appendingPathComponent("Old Game").path)
        #expect(fm.fileExists(atPath: game.executableURL.path) && !fm.fileExists(atPath: drive.appendingPathComponent("Old Game").path))
    }

    @Test func aGameInItsOwnFolderMovesAndWindowsFoldersDont() throws {
        let dir = TempDir()
        let (prefix, steam, drive) = try setUp(dir)
        let folder = dir.url.appendingPathComponent("Downloads/Solo")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("exe".utf8).write(to: folder.appendingPathComponent("solo.exe"))
        let game = Game(name: "Solo", folder: folder, executableRelativePath: "solo.exe")
        let moved = try GameRelocation.run(try GameRelocation.planFolderMove(game: game, prefix: prefix, chosen: drive))
        #expect(moved?.path == drive.standardizedFileURL.appendingPathComponent("Solo").path)
        #expect(!fm.fileExists(atPath: folder.path) && fm.fileExists(atPath: drive.appendingPathComponent("Solo/solo.exe").path))

        for shared in [prefix, prefix.appendingPathComponent("drive_c"), prefix.appendingPathComponent("drive_c/Program Files (x86)"),
                       prefix.appendingPathComponent("drive_c/windows/system32"), prefix.appendingPathComponent("drive_c/users/crossover")] {
            #expect(GameRelocation.isSharedWindowsFolder(shared, prefix: prefix))
        }
        #expect(!GameRelocation.isSharedWindowsFolder(steam, prefix: prefix))
        #expect(throws: GameRelocation.Problem.partOfWindows) {
            try GameRelocation.planFolderMove(game: Game(name: "W", folder: prefix.appendingPathComponent("drive_c"), executableRelativePath: "a.exe"),
                                              prefix: prefix, chosen: drive)
        }
        #expect(throws: GameRelocation.Problem.alreadyThere("Solo")) {
            let again = dir.url.appendingPathComponent("Elsewhere/Solo")
            try fm.createDirectory(at: again, withIntermediateDirectories: true)
            try GameRelocation.planFolderMove(game: Game(name: "Solo", folder: again, executableRelativePath: "solo.exe"), prefix: prefix, chosen: drive)
        }
    }

    @Test func aMovedGameOnAnUnpluggedDriveIsNotCalledGone() throws {
        let dir = TempDir()
        let folder = dir.url.appendingPathComponent("Linked")
        try fm.createSymbolicLink(atPath: folder.path, withDestinationPath: "/Volumes/No Such Disk 91/Games/Linked")
        let game = Game(name: "Linked", folder: folder, executableRelativePath: "a.exe")
        let result = GameFolderCheck.run(games: [game], environmentStorage: dir.url)
        #expect(result.gone.isEmpty && result.present.isEmpty)
        #expect(EnvironmentStorage.missingDisk(for: folder) == "No Such Disk 91")
    }
}

@Suite struct StoreGameProgramRuleTests {
    @Test func aStoreGameIsToldTheCardItsOwnProgramWants() {
        let steam = URL(fileURLWithPath: "/p/drive_c/Program Files (x86)/Steam/steam.exe")
        let game = URL(fileURLWithPath: "/p/drive_c/Program Files (x86)/Steam/steamapps/common/Battlefield V/bfv.exe")
        #expect(ReportedGraphicsCard.identity(.automatic, program: steam, nvidiaMode: false) == .amd)
        #expect(ReportedGraphicsCard.identity(.automatic, program: game, nvidiaMode: false) == .apple)
        var options = LaunchOptions()
        #expect(options.gameProgram == nil)
        options.gameProgram = game
        #expect(ReportedGraphicsCard.engineConfig(.automatic, program: options.gameProgram ?? steam, nvidiaMode: false).isEmpty)
    }
}
