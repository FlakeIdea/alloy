import Foundation
import Testing
@testable import AlloyCore

/// What Alloy decides when a game is added: fixes from the 17 Dec audit of real folder layouts.
struct OvernightDetectionTests {
    let x86 = PEFixture.make(machine: 0x14c, pe32Plus: false)

    @Test func aProgramInABinFolderBelongsToTheGamesFolder() {
        let dir = TempDir()
        let exe = dir.write("SteamLibrary/steamapps/common/The Witcher 3/bin/x64_dx12/witcher3.exe", PEFixture.make())
        let home = GameNaming.gameFolder(forProgram: exe)
        #expect(home.folder.lastPathComponent == "The Witcher 3")
        #expect(home.relativePath == "bin/x64_dx12/witcher3.exe")
        // A program in its game's own folder, or in a folder games share, stays where it is.
        let plain = dir.write("Games/Hades/Hades.exe", PEFixture.make())
        #expect(GameNaming.gameFolder(forProgram: plain).folder.lastPathComponent == "Hades")
        #expect(GameNaming.gameFolder(forProgram: plain).relativePath == "Hades.exe")
        let loose = dir.write("Downloads/bin/tool.exe", PEFixture.make())
        #expect(GameNaming.gameFolder(forProgram: loose).folder.lastPathComponent == "bin")
        // Unreal: up to the folder that holds Engine.
        dir.write("HL/Engine/Binaries/Win64/CrashReportClient.exe", PEFixture.make())
        let shipping = dir.write("HL/Phoenix/Binaries/Win64/HogwartsLegacy.exe", PEFixture.make())
        #expect(GameNaming.gameFolder(forProgram: shipping).folder.lastPathComponent == "HL")
        #expect(GameNaming.gameFolder(forProgram: shipping).relativePath == "Phoenix/Binaries/Win64/HogwartsLegacy.exe")
    }

    @Test func theDirectX12ProgramIsOfferedItsDirectX11Twin() throws {
        let dir = TempDir()
        dir.write("W3/bin/x64/witcher3.exe", PEFixture.make())
        dir.write("W3/bin/x64_dx12/witcher3.exe", PEFixture.make())
        // Added from the game's folder.
        var game = Game(name: "The Witcher 3", folder: dir.url.appendingPathComponent("W3"), executableRelativePath: "bin/x64_dx12/witcher3.exe")
        game.graphics.backend = .dxmt
        #expect(GameLauncherStub.realProgram(for: game) == "bin/x64/witcher3.exe")
        #expect(GameLauncherStub.finding(for: game, program: "bin/x64/witcher3.exe").title == "The Witcher 3 has a DirectX 11 version")
        #expect(DiagnosticFix.startGameProgram.apply(to: &game))
        #expect(game.executableRelativePath == "bin/x64/witcher3.exe")
        #expect(GameLauncherStub.realProgram(for: game) == nil)
        // On D3DMetal the DirectX 12 program is the right one.
        var onD3DMetal = Game(name: "W", folder: dir.url.appendingPathComponent("W3"), executableRelativePath: "bin/x64_dx12/witcher3.exe")
        onD3DMetal.graphics.backend = .d3dMetal
        #expect(GameLauncherStub.realProgram(for: onD3DMetal) == nil)

        // Added by Alloy 3.0.1 from the program itself: folder and name are "x64_dx12" (the report, 16 Dec).
        var old = Game(name: "x64_dx12", folder: dir.url.appendingPathComponent("W3/bin/x64_dx12"), executableRelativePath: "witcher3.exe")
        old.graphics.backend = .dxmt
        #expect(GameLauncherStub.realProgram(for: old) == "../x64/witcher3.exe")
        #expect(DiagnosticFix.startGameProgram.apply(to: &old))
        #expect(old.folder.lastPathComponent == "W3")
        #expect(old.executableRelativePath == "bin/x64/witcher3.exe")
        #expect(old.name == "W3")
        #expect(FileManager.default.fileExists(atPath: old.executableURL.path))
    }

    @Test func aThirtyTwoBitStarterGivesWayToItsSixtyFourBitGame() {
        let dir = TempDir()
        dir.write("BeamNG.drive/BeamNG.drive.exe", x86)
        dir.write("BeamNG.drive/Bin64/BeamNG.drive.x64.exe", PEFixture.make())
        dir.write("BeamNG.drive/Bin64/BeamNG.drive.x64.crashreport.exe", PEFixture.make())
        let game = Game(name: "BeamNG.drive", folder: dir.url.appendingPathComponent("BeamNG.drive"), executableRelativePath: "BeamNG.drive.exe")
        #expect(GameLauncherStub.realProgram(for: game)?.lowercased() == "bin64/beamng.drive.x64.exe")
        // A 64-bit game is nobody's starter.
        let plain = Game(name: "G", folder: dir.url.appendingPathComponent("BeamNG.drive"), executableRelativePath: "Bin64/BeamNG.drive.x64.exe")
        #expect(GameLauncherStub.realProgram(for: plain) == nil)
        // "be" and "crash" are helpers only as whole names.
        #expect(!DirectXUsage.isNotTheGame("BeamNG.drive.x64"))
        #expect(!DirectXUsage.isNotTheGame("CrashBandicootNSaneTrilogy"))
        #expect(DirectXUsage.isNotTheGame("BE") && DirectXUsage.isNotTheGame("CrashReportClient") && DirectXUsage.isNotTheGame("UnityCrashHandler64"))
    }

    @Test func unitysCrashHandlerAndInstallersAreNeverTheBestGuess() {
        let dir = TempDir()
        dir.write("Valheim/valheim.exe", PEFixture.make())
        dir.write("Valheim/UnityCrashHandler64.exe", PEFixture.make())
        dir.write("Valheim/UnityPlayer.dll", PEFixture.make(dll: true))
        dir.write("Valheim/game_install_helper.exe", PEFixture.make())
        let found = ExecutableScanner.scan(folder: dir.url.appendingPathComponent("Valheim"))
        #expect(found.first?.relativePath == "valheim.exe")
        #expect(found.filter { $0.score >= 0 }.map(\.relativePath) == ["valheim.exe"])
        let game = Game(name: "Valheim", folder: dir.url.appendingPathComponent("Valheim"), executableRelativePath: "valheim.exe")
        #expect(GameTraits.inspect(game).isUnity)
        #expect(!GameTraits.inspect(makeGame(in: dir)).isUnity)
    }

    @Test func directX11IsForcedOnlyWhereTheGameHasIt() {
        var unreal = GameTraits(usage: [.d3d11, .d3d12], machine: .x64, isUnreal: true)
        #expect(GraphicsDefaults.forcesDX11(unreal, on: .dxmt))
        #expect(GraphicsDefaults.forcesDX11(unreal, on: .dxmt, program: "Jusant-Win64-Shipping.exe"))
        // Measured on Alloy's DirectX 12: left there, with its ray tracing options and frame generation.
        #expect(!GraphicsDefaults.forcesDX11(unreal, on: .dxmt, program: "HogwartsLegacy.exe"))
        #expect(!GraphicsDefaults.forcesDX11(unreal, on: .d3dMetal))
        // A DirectX 12-only Unreal game would only show "DX11 … lack of" and quit.
        unreal.usage = [.d3d12]
        #expect(!GraphicsDefaults.forcesDX11(unreal, on: .dxmt))
        var game = Game(name: "G", folder: URL(fileURLWithPath: "/g"), executableRelativePath: "g.exe")
        game.graphics.backend = .dxmt
        #expect(!DiagnosticFix.forceDX11.applies(to: game, capabilities: nil, traits: unreal, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: true))
        unreal.usage = [.d3d11, .d3d12]
        #expect(DiagnosticFix.forceDX11.applies(to: game, capabilities: nil, traits: unreal, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: true))
    }

    @Test func aVulkanGameIsNotSentFromEngineToEngine() {
        let dir = TempDir()
        let plain = makeFakeRuntime(in: dir)
        var dxmt = plain; dxmt.hasDXMT = true; dxmt.hasDXMTD3D12 = true
        let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
        // Enshrouded: Vulkan, with DLSS files that name Direct3D 12.
        let traits = GameTraits(usage: [.d3d12], machine: .x64, dlss: [.upscaling], isUnreal: false, vulkanOnly: true)
        let choice = GraphicsDefaults.choose(traits: traits, runtimes: [dxmt], preferredRuntime: nil, backend: backend)
        #expect(choice.reason.hasPrefix("Draws with Vulkan"))
        #expect(!choice.dlss && !choice.forceDX11)
        // Known by name even when its files say otherwise.
        dir.write("Enshrouded/enshrouded.exe", PEFixture.make())
        let game = Game(name: "Enshrouded", folder: dir.url.appendingPathComponent("Enshrouded"), executableRelativePath: "enshrouded.exe")
        #expect(GameTraits.inspect(game).vulkanOnly)
        #expect(!GameTraits.inspect(makeGame(in: dir)).vulkanOnly)
    }

    @Test func antiCheatIsFoundWhereUnrealKeepsIt() {
        let dir = TempDir()
        dir.write("Game/Project/Binaries/Win64/BattlEye/BEService_x64.exe", PEFixture.make())
        dir.write("Game/EAAntiCheat.GameServiceLauncher.exe", PEFixture.make())
        dir.write("Game/Project/Content/Paks/EasyAntiCheat/ignored.txt", Data())
        #expect(AntiCheat.detect(in: dir.url.appendingPathComponent("Game")) == ["BattlEye", "EA anticheat"])
    }
}
