import Foundation
import Testing
@testable import AlloyCore

/// From the second batch of reports on 18 December (409 to 457).
struct ReportsDec18BTests {
    /// Lesta Game Center: "LestaErrorMonitor.exe" came before "lgc.exe" by the alphabet, capital before small.
    @Test func anErrorMonitorLosesToTheLauncherBesideIt() {
        let dir = TempDir()
        dir.write("GameCenter/LestaErrorMonitor.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        dir.write("GameCenter/lgc.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        let found = ExecutableScanner.scan(folder: dir.url.appendingPathComponent("GameCenter"))
        #expect(found.first?.relativePath == "lgc.exe")
    }

    /// Silver Palace: the 64-bit monitor came before the 32-bit launcher.
    @Test func a64BitMonitorLosesToA32BitLauncher() {
        let dir = TempDir()
        dir.write("SP/1.2.8/SilverPalaceMonitorGlobal.exe", PEFixture.make())
        dir.write("SP/1.2.8/SilverPalaceLauncherGlobal.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        let found = ExecutableScanner.scan(folder: dir.url.appendingPathComponent("SP"))
        #expect(found.first?.relativePath == "1.2.8/SilverPalaceLauncherGlobal.exe")
    }

    /// Players' reports (19 Dec batch): entries made after installing Epic's launcher started Epic's overlay renderer.
    @Test func epicsOverlayLosesToItsLauncher() {
        let dir = TempDir()
        dir.write("Epic Games/Launcher/Portal/Extras/Overlay/EOSOverlayRenderer-Win64-Shipping.exe", PEFixture.make())
        dir.write("Epic Games/Launcher/Portal/Extras/Overlay/EOSOverlayRenderer-Win32-Shipping.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        dir.write("Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe", PEFixture.make())
        dir.write("Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        let folder = dir.url.appendingPathComponent("Epic Games")
        #expect(ExecutableScanner.scan(folder: folder).first?.relativePath == "Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
        var game = Game(name: "Epic", folder: folder, executableRelativePath: "Launcher/Portal/Extras/Overlay/EOSOverlayRenderer-Win64-Shipping.exe")
        #expect(GameLauncherStub.realProgram(for: game) == "Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
        #expect(DiagnosticFix.startGameProgram.apply(to: &game))
        #expect(game.executableRelativePath == "Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe")
    }

    @Test func aHelperThatIsTheOnlyProgramStillCounts() {
        let dir = TempDir()
        dir.write("Tool/SystemMonitor.exe", PEFixture.make())
        let found = ExecutableScanner.scan(folder: dir.url.appendingPathComponent("Tool"))
        #expect(found.first.map { $0.score >= 0 } == true)
    }

    @Test func anEntryAlreadyOnTheMonitorIsOfferedTheLauncher() {
        let dir = TempDir()
        dir.write("GameCenter/LestaErrorMonitor.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        dir.write("GameCenter/lgc.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        var game = Game(name: "Lesta", folder: dir.url.appendingPathComponent("GameCenter"), executableRelativePath: "LestaErrorMonitor.exe")
        #expect(GameLauncherStub.realProgram(for: game) == "lgc.exe")
        let finding = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "launcher" }
        #expect(finding?.title == "LestaErrorMonitor.exe isn't the game")
        #expect(finding?.fixes == [.startGameProgram])
        #expect(DiagnosticFix.startGameProgram.apply(to: &game))
        #expect(game.executableRelativePath == "lgc.exe")
        #expect(GameLauncherStub.realProgram(for: game) == nil)
    }

    @Test func aMonitorWithNothingBetterBesideItIsLeftAlone() {
        let dir = TempDir()
        dir.write("Tool/SystemMonitor.exe", PEFixture.make())
        dir.write("Tool/unins000.exe", PEFixture.make())
        let game = Game(name: "Tool", folder: dir.url.appendingPathComponent("Tool"), executableRelativePath: "SystemMonitor.exe")
        #expect(GameLauncherStub.realProgram(for: game) == nil)
    }

    /// A setup program in Downloads, added by choosing the folder, became a game called "Downloads".
    @Test func anEntryNamedAfterDownloadsGetsItsProgramsName() {
        let dir = TempDir()
        dir.write("Downloads/SilverPalace_1.2.8_2345.exe", PEFixture.make())
        let folder = dir.url.appendingPathComponent("Downloads")
        let game = Game(name: "Downloads", folder: folder, executableRelativePath: "SilverPalace_1.2.8_2345.exe")
        #expect(GameNaming.betterName(for: game) == "SilverPalace 1.2.8 2345")
        #expect(GameNaming.suggestedName(folder: folder) == "Downloads")
        #expect(GameNaming.suggestedName(folder: folder, executable: "SilverPalace_1.2.8_2345.exe") == "SilverPalace 1.2.8 2345")
        // A name a person could have typed stays.
        let home = Game(name: "Home", folder: folder, executableRelativePath: "SilverPalace_1.2.8_2345.exe")
        #expect(GameNaming.betterName(for: home) == nil)
    }

    /// PEAK through Steam: a Direct3D 12 device (Steam's browser), no Direct3D 12 frame, and the report said DirectX 12.
    @Test func aSteamRunCountsAsDirectX12OnlyWhenFramesWentOutThroughIt() {
        let made = "info:  D3D12CreateDevice: Created a Direct3D 12 device\n"
        let steam = "[Alloy] Starting wine \"~/Prefixes/steam-1/drive_c/Program Files (x86)/Steam/steam.exe\" steam://rungameid/3527290\n"
        // Steam's browser asked last, after its own Direct3D 11 device: still not the game.
        #expect(!DirectX12Request.ranOnAlloyEngine(log: steam + "info:  Using feature level D3D_FEATURE_LEVEL_11_1\n" + made))
        #expect(DirectX12Request.ranOnAlloyEngine(log: steam + made + "info:  D3D12 swap chain: 1 frames presented\n"))
        // Frames through Direct3D 12 count even when something made a Direct3D 11 device later (Steam's overlay).
        #expect(DirectX12Request.ranOnAlloyEngine(log: steam + made + "info:  D3D12 swap chain: 60 frames presented\ninfo:  Using feature level D3D_FEATURE_LEVEL_11_1\n"))
        // A game started by itself that ends before its first frame still counts, as before.
        let direct = "[Alloy] Starting wine \"/Games/X/x.exe\"\n"
        #expect(DirectX12Request.ranOnAlloyEngine(log: direct + made))
        #expect(!DirectX12Request.ranOnAlloyEngine(log: direct + made + "info:  Using feature level D3D_FEATURE_LEVEL_11_0\n"))
    }

    /// Dynasty Warriors: Origins: WebM videos, no decoder in the engine's video library.
    @Test func aVideoFormatWithoutADecoderIsNamed() {
        let log = "winegstreamer error: decodebin0: Your GStreamer installation is missing a plug-in.\nno suitable plugins found:\nMissing decoder: WebM (video/webm)\n"
        let f = DiagnosticService.analyze(log: log).first { $0.subject == "video-format" }
        #expect(f?.title == "The game has videos Alloy can't play yet: WebM")
        #expect(f?.detail.contains("video/webm") == true)
    }

    /// Allumeria (OpenTK): "WGL: Failed to create OpenGL context".
    @Test func anOpenGLGameThatCannotGetItsVersionIsToldSo() {
        let log = "Unhandled exception. OpenTK.Windowing.GraphicsLibraryFramework.GLFWException: WGL: Failed to create OpenGL context\n"
        let f = DiagnosticService.analyze(log: log).first { $0.subject == "opengl-version" }
        #expect(f?.title == "The game needs a newer OpenGL than a Mac has")
        #expect(f?.severity == .error)
        #expect(DiagnosticService.analyze(log: "info:  Using feature level D3D_FEATURE_LEVEL_11_1").allSatisfy { $0.subject != "opengl-version" })
    }

    /// The Last of Us Part I: installed by Alloy's Steam, added again by its program, told to install Steam.
    @Test func aGameAddedFromInsideAlloysSteamIsOfferedSteam() {
        let dir = TempDir()
        dir.write("drive_c/Program Files (x86)/Steam/steam.exe", PEFixture.make(machine: 0x14c, pe32Plus: false))
        dir.write("drive_c/Program Files (x86)/Steam/steamapps/common/The Last of Us Part I/tlou-i.exe", PEFixture.make())
        dir.write("drive_c/Program Files (x86)/Steam/steamapps/appmanifest_1888930.acf",
                  Data("\"AppState\"\n{\n\t\"appid\"\t\t\"1888930\"\n\t\"name\"\t\t\"The Last of Us Part I\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"The Last of Us Part I\"\n}\n".utf8))
        let steam = dir.url.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        var game = Game(name: "The Last of Us Part I", folder: steam.appendingPathComponent("steamapps/common/The Last of Us Part I"),
                        executableRelativePath: "tlou-i.exe")
        let finding = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "steamlibrary" }
        #expect(finding?.fixes == [.startThroughSteam])
        #expect(finding?.suggestion.hasPrefix("Click Start It Through Steam") == true)
        #expect(DiagnosticFix.startThroughSteam.apply(to: &game))
        #expect(game.executableURL.standardizedFileURL.path == steam.appendingPathComponent("steam.exe").standardizedFileURL.path)
        #expect(game.arguments == ["steam://rungameid/1888930"])
        #expect(StoreLibraryScanner.startsAGame(game))
        // Now a Steam entry: nothing more to change.
        #expect(!DiagnosticFix.startThroughSteam.apply(to: &game))
    }

    /// A library folder on a drive has no Steam of its own: the advice stays as it was.
    @Test func aLibraryFolderWithoutSteamBesideItKeepsTheOldAdvice() {
        let dir = TempDir()
        dir.write("SteamLibrary/steamapps/common/Uncharted/tll-l.exe", PEFixture.make())
        dir.write("SteamLibrary/steamapps/appmanifest_1659420.acf", Data("\"AppState\"\n{\n\t\"appid\"\t\t\"1659420\"\n\t\"installdir\"\t\t\"Uncharted\"\n}\n".utf8))
        let game = Game(name: "Uncharted", folder: dir.url.appendingPathComponent("SteamLibrary/steamapps/common/Uncharted"), executableRelativePath: "tll-l.exe")
        let finding = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "steamlibrary" }
        #expect(finding != nil && finding?.fixes.isEmpty == true)
        #expect(SteamLibrary.steamEntry(forProgram: game.executableURL) == nil)
    }

    /// PUBG: only BattlEye's starter was in the log, and the finding was a crash with graphics advice.
    @Test func battlEyeStarterIsNamed() {
        let log = "sandbox_extension_issue_file_to_process failed for /var/folders/x/T//winetemp-1/TslGame_BE.exe.app: 1 (Operation not permitted)"
        let found = DiagnosticService.analyze(log: log, exitState: nil, requestedGraphics: .d3dMetal)
        #expect(found.contains { $0.title == "Anti-cheat detected: BattlEye" && $0.detail.contains("TslGame_BE.exe") })
    }

    /// Grand Theft Auto V through Steam (third batch, 18 December): the finding offered "Start It with
    /// --in-process-gpu", which went to steam.exe and changed nothing.
    @Test func aLauncherStartedBySteamGetsNoArgumentFix() {
        let swapchain = "err:   CreateSwapChain: cross-process swapchain not supported yet"
        let steam = "[Alloy] Starting wine \"~/Library/Application Support/Alloy/Prefixes/steam-1/drive_c/Program Files (x86)/Steam/steam.exe\" steam://rungameid/271590"
        let helper = "sandbox_extension_issue_file_to_process failed for /var/folders/x/T//winetemp-1/SocialClubHelper.exe.app: 1 (Operation not permitted)"

        let rockstar = DiagnosticService.analyze(log: [steam, helper, swapchain].joined(separator: "\n"))
        #expect(rockstar.contains { $0.title == "The Rockstar Games Launcher can't show its window" && $0.fixes.isEmpty })
        #expect(!rockstar.contains { $0.fixes.contains(.inProcessGPU) })

        let other = DiagnosticService.analyze(log: [steam, swapchain].joined(separator: "\n"))
        #expect(other.contains { $0.title == "The game's launcher can't show its window" && $0.fixes.isEmpty })

        // A game Alloy starts itself keeps the one-click fix.
        let own = DiagnosticService.analyze(log: ["[Alloy] Starting wine \"~/Games/Thing/Game.exe\"", swapchain].joined(separator: "\n"))
        #expect(own.contains { $0.title == "The game's picture can't reach its window" && $0.fixes.contains(.inProcessGPU) })
    }
}
