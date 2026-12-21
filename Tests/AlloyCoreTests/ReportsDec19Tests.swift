import Foundation
import Testing
@testable import AlloyCore

/// Reports of 19 Dec 2026 (471–524).
struct ReportsDec19Tests {
    /// A player's report: Steam, opened for The Witcher 3, stayed open after the game, and the run went on until Steam closed.
    @Test func aGameBehindSteamHasClosedAfterTenSecondsGone() {
        var follow = GameBehindSteam()
        var answers: [Bool] = []
        // Steam still opening, signing in or asking something: the game was never there, so nothing has closed.
        for _ in 0..<20 { answers.append(follow.closed(afterLook: false)) }
        answers.append(follow.closed(afterLook: true))
        // Its launcher ending before the game shows up, or the game restarting itself: a few looks away isn't closed.
        for _ in 0..<4 { answers.append(follow.closed(afterLook: false)) }
        answers.append(follow.closed(afterLook: true))
        for _ in 0..<4 { answers.append(follow.closed(afterLook: false)) }
        #expect(!answers.contains(true))
        let fifth = follow.closed(afterLook: false)
        #expect(fifth)
    }

    /// Once the game closed behind Steam, the game can be started again while Steam stays open.
    @Test func aReleasedSessionNoLongerHoldsTheGame() throws {
        let dir = TempDir()
        let launcher = GameLauncher(logsDirectory: dir.url)
        let id = UUID()
        let steam = try launcher.launch(gameID: id, gameName: "Steam test",
                                        command: LaunchCommand(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"]))
        #expect(throws: AlloyError.self) {
            try launcher.launch(gameID: id, gameName: "Steam test",
                                command: LaunchCommand(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"]))
        }
        // Another session (a later run) isn't released by mistake.
        let other = LaunchSession(command: LaunchCommand(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: []), logFile: nil)
        launcher.release(gameID: id, session: other)
        #expect(launcher.session(for: id) === steam)
        launcher.release(gameID: id, session: steam)
        #expect(launcher.session(for: id) == nil)
        #expect(steam.state.isRunning)
        let again = try launcher.launch(gameID: id, gameName: "Steam test",
                                        command: LaunchCommand(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: []))
        _ = steam.stop()
        _ = again.waitUntilExit(timeout: 5)
    }

    /// A Windows DLL as far as the check reads it: a marker after the DOS header, then a version block.
    static func dll(builtin: Bool, version: [Int]) -> Data {
        var data = Data(count: 0x40)
        data.append(Data((builtin ? "Wine builtin DLL" : "This program can").utf8))
        data.append(Data(count: 32))
        data.append(Data([0xBD, 0x04, 0xEF, 0xFE, 0x00, 0x00, 0x01, 0x00]))
        for word in [version[0] << 16 | version[1], version[2] << 16 | version[3]] {
            data.append(Data((0..<4).map { UInt8((word >> (8 * $0)) & 0xFF) }))
        }
        return data
    }

    /// VOIN (players' reports): Microsoft's Visual C++ was in the environment (put there by another installer), Alloy
    /// hid Install Visual C++, and Wine still loaded its own 14.42 copies, which newer Unreal starters refuse.
    @Test func microsoftsVisualCppInTheEnvironmentIsUsedWhenNewerThanWines() throws {
        let dir = TempDir()
        let prefix = WinePrefix(name: "VOIN", path: dir.url.appendingPathComponent("prefix"))
        let engine = dir.url.appendingPathComponent("wine/lib/wine")
        dir.write("wine/lib/wine/x86_64-windows/msvcp140.dll", Self.dll(builtin: true, version: [14, 42, 34433, 0]))
        func put(_ version: [Int], builtin: Bool = false) {
            for name in ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"] {
                dir.write("prefix/drive_c/windows/system32/\(name)", Self.dll(builtin: builtin, version: version))
            }
        }
        // A new environment: Wine's own copies only.
        put([14, 42, 34433, 0], builtin: true)
        #expect(VisualCppRuntime.launchOverride(in: prefix, engineDLLs: engine) == nil)
        // Microsoft's 14.44 from a game's installer: used, every DLL of the runtime, Wine's as the fallback.
        put([14, 44, 35211, 0])
        #expect(VisualCppRuntime.fileVersion(of: prefix.path.appendingPathComponent("drive_c/windows/system32/msvcp140.dll")) == [14, 44, 35211, 0])
        let override = try #require(VisualCppRuntime.launchOverride(in: prefix, engineDLLs: engine))
        #expect(override.hasSuffix("=n,b") && override.contains("msvcp140_2") && override.contains("vcruntime140_1"))
        // An old 2015 runtime stays unused: Wine's own is newer.
        put([14, 0, 24215, 1])
        #expect(VisualCppRuntime.launchOverride(in: prefix, engineDLLs: engine) == nil)
    }

    // A player's report: a setup added as the game ran for 24 minutes and installed the game, and Play would only have run
    // the setup again. What it installed is found among the programs made since it started.
    @Test func findsTheGameASetupAddedAsAGameInstalled() throws {
        let dir = TempDir()
        let prefix = WinePrefix(name: "Umineko", path: dir.url.appendingPathComponent("prefix"))
        _ = dir.write("prefix/drive_c/Program Files/Old Tool/tool.exe", PEFixture.make())
        let before = GameInstaller.executables(in: prefix)
        #expect(before == ["Program Files/Old Tool/tool.exe"])
        // Installers date the files they write by when they were built, which on a Mac moves the creation date back.
        let game = dir.write("prefix/drive_c/Program Files/Umineko/Umineko.exe", PEFixture.make())
        _ = dir.write("prefix/drive_c/Program Files/Umineko/unins000.exe", PEFixture.make())
        let built = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: built, .creationDate: built], ofItemAtPath: game.path)
        let setup = Game(name: "Umineko", folder: dir.url.appendingPathComponent("Downloads"),
                         executableRelativePath: "UminekoSetup.exe", prefixID: prefix.id)

        let found = try #require(GameInstaller.gameInstalledBy(setup: setup, prefix: prefix, programsBefore: before))
        #expect(found.name == "Umineko")
        #expect(found.executableRelativePath == "Umineko.exe")
        #expect(found.folder.lastPathComponent == "Umineko")
        #expect(found.prefixID == prefix.id)

        // A setup named after itself gets the game's name from its file name, or from its own words.
        var named = setup
        named.name = "UminekoSetup"
        #expect(GameInstaller.gameInstalledBy(setup: named, prefix: prefix, programsBefore: before)?.name == "Umineko")
        #expect(GameInstaller.gameName(forSetupNamed: "Alloy Test Game Setup", file: "AlloyTestGameSetup.exe") == "Alloy Test Game")
        #expect(GameInstaller.gameName(forSetupNamed: "Setup", file: "setup_umineko_1.2.exe") == "Umineko")
        #expect(GameInstaller.gameName(forSetupNamed: "Umineko", file: "UminekoSetup.exe") == "Umineko")

        // A game that isn't a setup isn't asked about, and a setup that installed nothing new offers nothing.
        var plain = setup
        plain.executableRelativePath = "Umineko.exe"
        #expect(GameInstaller.gameInstalledBy(setup: plain, prefix: prefix, programsBefore: before) == nil)
        #expect(GameInstaller.gameInstalledBy(setup: setup, prefix: prefix, programsBefore: GameInstaller.executables(in: prefix)) == nil)
    }
}
