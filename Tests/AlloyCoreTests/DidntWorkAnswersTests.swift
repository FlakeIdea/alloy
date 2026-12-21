import Foundation
import Testing
@testable import AlloyCore

/// Fixes from the "didn't work" answers of 16–18 Dec 2026.
@Suite struct DidntWorkAnswersTests {
    let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })

    /// Pokémon Z, Allumeria, Battle Brothers, Dune: Spice Wars: a core OpenGL context without the forward-compatible
    /// flag, which Wine's Mac driver refused unless CrossOver's switch is on.
    @Test func everyGameGetsTheOpenGLSwitchUnlessItTurnsItOff() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        let prefix = makeInitializedPrefix(in: dir)
        let runtime = makeFakeRuntime(in: dir)
        let env = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions()).environment
        #expect(env[WineBackend.openGLForwardCompatibleVariable] == "1")
        game.environment[WineBackend.openGLForwardCompatibleVariable] = "0"
        let off = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions()).environment
        #expect(off[WineBackend.openGLForwardCompatibleVariable] == "0")
        // A game gets no store variables; GOG Galaxy's own app gets its Qt WebEngine switch unless the entry sets its own.
        #expect(env["QTWEBENGINE_CHROMIUM_FLAGS"] == nil)
        var galaxy = Game(name: "GOG Galaxy", folder: game.folder, executableRelativePath: "GalaxyClient.exe", prefixID: prefix.id)
        try FileManager.default.copyItem(at: game.executableURL, to: galaxy.executableURL)
        let galaxyEnv = try backend.launchCommand(for: galaxy, prefix: prefix, runtime: runtime, options: LaunchOptions()).environment
        #expect(galaxyEnv["QTWEBENGINE_CHROMIUM_FLAGS"] == "--disable-gpu")
        galaxy.environment["QTWEBENGINE_CHROMIUM_FLAGS"] = "--in-process-gpu"
        let own = try backend.launchCommand(for: galaxy, prefix: prefix, runtime: runtime, options: LaunchOptions()).environment
        #expect(own["QTWEBENGINE_CHROMIUM_FLAGS"] == "--in-process-gpu")
    }

    /// Age of Mythology: Retold ("Missing Feature: Shader model too low (Shader_Model_60)") and games that name 6.5.
    @Test func gamesThatSayTheirShaderModelIsTooLowAreTold66() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sm2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let low = dir.appendingPathComponent("low.exe"), sixFive = dir.appendingPathComponent("six5.exe")
        try Data("Missing Feature: Shader model too low".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }).write(to: low)
        try Data("requires Shader Model 6.5 and resource binding tier 3".utf8).write(to: sixFive)
        #expect(ShaderModel.reported(.automatic, program: low).value == "6.6")
        #expect(ShaderModel.reported(.automatic, program: sixFive).value == "6.6")
        let aom = dir.appendingPathComponent("AoMRT_s.exe")
        try Data(repeating: 2, count: 100).write(to: aom)
        #expect(ShaderModel.reported(.automatic, program: aom).value == "6.6")
    }

    /// Star Wars Zero Company started with -dx11: "not compiled for DX11". Alloy then turns Use DirectX 11 off itself.
    @Test func aGameMadeWithoutDirectX11SaysSo() throws {
        let finding = try #require(DiagnosticService.analyze(log: #"0128:trace:msgbox:MSGBOX_OnInit L"This game was not compiled for DX11. Please run it with DX12.""#).first { $0.kind == .gameMessage })
        #expect(finding.subject == "message-dx11")
        #expect(finding.fixes.first == .letGameChooseDirectX)
    }

    /// An environment nobody has started has no wineserver, so there is nothing to wait for.
    @Test func waitingForAStoppedEnvironmentReturnsAtOnce() {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let start = Date()
        #expect(WineServer.waitUntilStopped(prefix, timeout: 5))
        #expect(Date().timeIntervalSince(start) < 1)
    }
}

@Suite struct MixedModeDotNetTests {
    /// Mod Organizer 2 (17 Dec): Wine's assertion in corruntimehost.c, and the error line before it.
    @Test func wineStoppingAMixedModePartOffersDotNet() throws {
        for log in ["0024:err:mscoree:ReallyFixupVTable unable to fixup vtable, hr=80004005, status=0",
                    #"0024:trace:msgbox:MSGBOX_OnInit L"Assertion failed!\n\nProgram: C:\\Modding\\MO2\\ModOrganizer.exe\nFile: /tmp/alloy-build/sources/wine/dlls/mscoree/corruntimehost.c\nLine: 1337""#] {
            let finding = try #require(DiagnosticService.analyze(log: log).first { $0.subject == "mixed-mode" })
            #expect(finding.fixes == [.installDotNet, .installDotNetFramework])
        }
    }
}

@Suite struct AntiCheatExplanationTests {
    /// "Easy Anti-Cheat does not block Wine" (18 Dec): it supports Wine on Linux through Proton; the Mac has no such
    /// runtime. Kernel anti-cheat is a different case, and the text says which is which.
    @Test func easyAntiCheatIsExplainedAsLinuxOnlyWineSupport() {
        let eac = AntiCheat.explanation(for: ["Easy Anti-Cheat"])
        #expect(eac.contains("only on Linux through Valve’s Proton"))
        #expect(!eac.contains("system core"))
        let both = AntiCheat.explanation(for: ["BattlEye", "EA anticheat"])
        #expect(both.contains("BattlEye can work with Wine"))
        #expect(both.contains("EA anticheat runs inside Windows’ own system core"))
        #expect(both.hasSuffix("Alloy does not get around anti-cheat."))
    }
}

@Suite struct GitHubIssuesTests {
    /// Issue 4 (17 Dec): GOG Galaxy 2.1 is 64-bit and installs under Program Files, where Alloy didn't look.
    @Test func gogGalaxyIsFoundUnderProgramFiles() {
        let dir = TempDir()
        let prefix = WinePrefix(name: "GOG Galaxy", path: dir.url.appendingPathComponent("prefix"))
        #expect(StoreInstaller.executable(of: .gog, in: prefix) == nil)
        dir.write("prefix/drive_c/Program Files/GOG Galaxy/GalaxyClient.exe", Data("MZ".utf8))
        #expect(StoreInstaller.executable(of: .gog, in: prefix)?.path.hasSuffix("drive_c/Program Files/GOG Galaxy/GalaxyClient.exe") == true)
    }

    /// A store's app that its own update moved is followed, only when the saved program is gone.
    @Test func aMovedStoreAppIsFollowedOnlyWhenTheOldOneIsGone() {
        let dir = TempDir()
        let prefix = WinePrefix(name: "Epic Games", path: dir.url.appendingPathComponent("prefix"))
        let old = prefix.path.appendingPathComponent("drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64")
        var entry = Game(name: "Epic Games", folder: old, executableRelativePath: "EpicGamesLauncher.exe", prefixID: prefix.id)
        dir.write("prefix/drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe", Data("MZ".utf8))
        let moved = StoreInstaller.movedStoreApp(for: entry, in: prefix)
        #expect(moved?.path.hasSuffix("drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe") == true)
        // Still there: never swapped for the other copy.
        dir.write("prefix/drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe", Data("MZ".utf8))
        #expect(StoreInstaller.movedStoreApp(for: entry, in: prefix) == nil)
        // Not a store's app: left alone.
        entry.executableRelativePath = "Game.exe"
        #expect(StoreInstaller.movedStoreApp(for: entry, in: prefix) == nil)
    }

    /// A store's app that is gone says so in plain words.
    @Test func aMissingStoreAppIsExplained() {
        let text = AlloyError.missingExecutableText(path: "/tmp/x/drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
        #expect(text.hasPrefix("Epic Games Launcher isn't where it was installed any more"))
        #expect(text.hasSuffix("Install it again from its tile under Stores."))
        #expect(AlloyError.missingExecutableText(path: "/tmp/x/Game.exe").contains("could not be found"))
    }

    /// Issue 4 (17 Dec): "restart with new launcher" put Epic's new launcher in the environment, which can't show its
    /// window in Wine on a Mac, and Epic never opened again. Alloy finds it in a Windows user's folder.
    @Test func epicsNewLauncherIsFoundInAUserFolder() {
        let dir = TempDir()
        let prefix = WinePrefix(name: "Epic Games", path: dir.url.appendingPathComponent("prefix"))
        #expect(EpicLauncherPreview.executable(in: prefix) == nil)
        dir.write("prefix/drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe", Data("MZ".utf8))
        dir.write("prefix/drive_c/users/Public/AppData/Local/Epic Games/Launcher/EpicGamesLauncher.exe", Data("MZ".utf8))
        // The regular launcher, and anything under Public, isn't the new one.
        #expect(EpicLauncherPreview.executable(in: prefix) == nil)
        dir.write("prefix/drive_c/users/crossover/AppData/Local/Epic Games/Launcher/EpicGamesLauncher.exe", Data("MZ".utf8))
        let preview = EpicLauncherPreview.executable(in: prefix)
        #expect(preview?.path.hasSuffix("drive_c/users/crossover/AppData/Local/Epic Games/Launcher/EpicGamesLauncher.exe") == true)
        #expect(preview.map(EpicLauncherPreview.isPreview) == true)
        let regular = prefix.path.appendingPathComponent("drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
        #expect(!EpicLauncherPreview.isPreview(regular))
        // Both are Epic's launcher to the library.
        #expect(GameStore.store(for: Game(name: "Epic", folder: preview!.deletingLastPathComponent(),
                                          executableRelativePath: "EpicGamesLauncher.exe", prefixID: prefix.id)) == .epic)
    }

    /// Its own uninstaller, run quietly, keeps installed games: Alloy never passes --remove-games.
    @Test func epicsNewLauncherIsRemovedKeepingGames() throws {
        let dir = TempDir()
        let prefix = WinePrefix(name: "Epic Games", path: dir.url.appendingPathComponent("prefix"))
        dir.write("prefix/drive_c/users/crossover/AppData/Local/Epic Games/Launcher/EpicGamesLauncher.exe", Data("MZ".utf8))
        let preview = try #require(EpicLauncherPreview.executable(in: prefix))
        // No uninstaller beside it: Alloy doesn't guess.
        #expect(EpicLauncherPreview.uninstaller(for: preview, prefix: prefix, graphics: GraphicsConfiguration()) == nil)
        dir.write("prefix/drive_c/users/crossover/AppData/Local/Epic Games/Launcher/EpicGamesLauncherSetup.exe", Data("MZ".utf8))
        let uninstaller = try #require(EpicLauncherPreview.uninstaller(for: preview, prefix: prefix, graphics: GraphicsConfiguration()))
        #expect(uninstaller.executableURL.lastPathComponent == "EpicGamesLauncherSetup.exe")
        #expect(uninstaller.arguments == ["--silent", "--uninstall"])
        #expect(!uninstaller.arguments.contains { $0.hasPrefix("--remove") })
        #expect(uninstaller.prefixID == prefix.id)
    }

    /// WebView2's updater, which Epic's new launcher brings along, starts two minutes into every session and never ends,
    /// so Alloy's steps that waited for every program never finished. Found only when installed and not turned off.
    @Test func edgeUpdaterServicesAreFoundUntilTurnedOff() throws {
        let dir = TempDir()
        let prefix = WinePrefix(name: "Epic Games", path: dir.url.appendingPathComponent("prefix"))
        let registry = #"""
        [System\\ControlSet001\\Services\\edgeupdate] 1797619787
        #time=1dc6f17c4d2a1e0
        "DelayedAutoStart"=dword:00000001
        "Start"=dword:00000002
        "Type"=dword:00000010

        [System\\ControlSet001\\Services\\edgeupdate\\Security] 1797619787
        "Start"=dword:00000002

        [System\\ControlSet001\\Services\\edgeupdatem] 1797619787
        "Start"=dword:00000003

        [System\\ControlSet001\\Services\\eventlog] 1797619787
        "Start"=dword:00000002
        """#
        dir.write("prefix/system.reg", Data(registry.utf8))
        // No updater program: the registry isn't read.
        #expect(EdgeUpdater.servicesOn(in: prefix).isEmpty)
        dir.write("prefix/drive_c/Program Files (x86)/Microsoft/EdgeUpdate/MicrosoftEdgeUpdate.exe", Data("MZ".utf8))
        #expect(EdgeUpdater.servicesOn(in: prefix) == ["edgeupdate", "edgeupdatem"])
        let off = registry.replacingOccurrences(of: #""Start"=dword:00000002"#, with: #""Start"=dword:00000004"#)
            .replacingOccurrences(of: #""Start"=dword:00000003"#, with: #""Start"=dword:00000004"#)
        #expect(EdgeUpdater.servicesOn(registry: off).isEmpty)
        let command = EdgeUpdater.turnOffCommand("edgeupdate", like: LaunchCommand(executable: URL(fileURLWithPath: "/wine"), arguments: [],
                                                                                      environment: ["WINEPREFIX": prefix.path.path]))
        #expect(command.arguments == ["reg", "add", #"HKLM\System\CurrentControlSet\Services\edgeupdate"#, "/v", "Start", "/t", "REG_DWORD", "/d", "4", "/f"])
        #expect(command.environment["WINEPREFIX"] == prefix.path.path)
    }

    /// Issue 5 (18 Dec): Microsoft Flight Simulator 2024 stops with "Shader Model 6.7 is not supported by this device!".
    @Test func flightSimulator2024IsToldShaderModel67() throws {
        let dir = TempDir()
        let msfs = dir.url.appendingPathComponent("FlightSimulator2024.exe")
        try Data(repeating: 1, count: 1000).write(to: msfs)
        #expect(ShaderModel.reported(.automatic, program: msfs) == ("6.7", true))
        let asks67 = dir.url.appendingPathComponent("asks67.exe")
        try Data("Shader Model 6.6 is fine, but Shader Model 6.7 is required".utf8).write(to: asks67)
        #expect(ShaderModel.reported(.automatic, program: asks67) == ("6.7", true))
        let asks66 = dir.url.appendingPathComponent("asks66.exe")
        try Data(Array("Shader Model 6.6 support not detected".utf8).flatMap { [$0, 0] }).write(to: asks66)
        #expect(ShaderModel.reported(.automatic, program: asks66) == ("6.6", true))
        #expect(ShaderModel.reported(.highest, program: asks66).value == "6.7")
        #expect(ShaderModel.Setting.allCases.map(\.title) == ["Automatic", "6.7", "6.6", "6.0"])
        #expect(ShaderModel.note(for: "6.7") == "The game's program asks for Shader Model 6.7, so it is told the Mac has 6.7.")
    }

    @Test func aGameAskingForShaderModel67IsOffered67() throws {
        let msfs = try #require(DiagnosticService.analyze(log: "0024:trace:msgbox:MSGBOX_OnInit L\"Shader Model 6.7 is not supported by this device! Maximum Shader Model supported is 6.0\"").first { $0.kind == .shaderModelTooOld })
        #expect(msfs.fixes == [.highestShaderModel, .addD3DMetal])
        let got = try #require(DiagnosticService.analyze(log: "Shader Model 6.6 support not detected").first { $0.kind == .shaderModelTooOld })
        #expect(got.fixes == [.newerShaderModel, .addD3DMetal])
        let past = try #require(DiagnosticService.analyze(log: "This game requires Shader Model 6.8").first { $0.kind == .shaderModelTooOld })
        #expect(past.fixes == [.addD3DMetal])
        var game = Game(name: "MSFS", folder: URL(fileURLWithPath: "/tmp"), executableRelativePath: "FlightSimulator2024.exe")
        game.graphics.backend = .dxmt
        #expect(DiagnosticFix.highestShaderModel.apply(to: &game))
        #expect(game.graphics.shaderModel == .highest)
    }
}

@Suite struct ValveAntiCheatTests {
    /// Issue 1 (Counter-Strike 2, "VAC was unable to verify your game session"): games with Valve Anti-Cheat are told
    /// apart by Steam's own data (category 8), so Steam starts them itself.
    @Test func steamCategoryEightMeansValveAntiCheat() throws {
        typealias KV = SteamAppInfoReader.KeyValue
        let cs2: [String: KV] = ["appinfo": .section([
            "common": .section(["oslist": .string("windows,linux"),
                                "category": .section(["category_1": .string("1"), "category_8": .string("1")])]),
            "config": .section(["installdir": .string("Counter-Strike Global Offensive")])])]
        let info = try #require(SteamAppInfoReader.info(appID: 730, tree: cs2))
        #expect(info.usesValveAntiCheat)
        #expect(info.categories == [1, 8])
        let plain: [String: KV] = ["appinfo": .section(["common": .section(["category": .section(["category_2": .number(1)])])])]
        #expect(SteamAppInfoReader.info(appID: 400, tree: plain)?.usesValveAntiCheat == false)
    }
}
