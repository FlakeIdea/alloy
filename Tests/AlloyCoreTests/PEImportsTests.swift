import Foundation
import Testing
@testable import AlloyCore

struct PEImportsTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("PEFixtures")
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func aVulkanGameWithADirectX11ProgramBesideItIsOfferedThatOne() throws {
        let dir = TempDir()
        let vulkan = try Data(contentsOf: Self.fixtures.appendingPathComponent("vulkan-only.exe"))
        dir.write("BG3/bin/bg3.exe", vulkan)
        dir.write("BG3/bin/bg3_dx11.exe", PEFixture.make())
        let game = Game(name: "Baldur's Gate 3", folder: dir.url.appendingPathComponent("BG3"), executableRelativePath: "bin/bg3.exe")
        #expect(GameLauncherStub.realProgram(for: game) == "bin/bg3_dx11.exe")
        #expect(GameLauncherStub.finding(for: game, program: "bin/bg3_dx11.exe").title == "Baldur's Gate 3 has a DirectX 11 version")
        // Already on the DirectX 11 program, or no such program: nothing offered.
        let dx11 = Game(name: "BG3", folder: dir.url.appendingPathComponent("BG3"), executableRelativePath: "bin/bg3_dx11.exe")
        #expect(GameLauncherStub.realProgram(for: dx11) == nil)
        dir.write("Other/game.exe", vulkan)
        #expect(GameLauncherStub.realProgram(for: Game(name: "O", folder: dir.url.appendingPathComponent("Other"), executableRelativePath: "game.exe")) == nil)
    }

    /// A player's report: Baldur's Gate 3 on Vulkan closed while preparing its shaders; MoltenVK said the Mac's Metal compiler
    /// refused one. The finding offers the game's DirectX 11 program, which exists beside it.
    @Test func aRefusedVulkanShaderOffersTheDirectX11Program() throws {
        let log = """
        [mvk-error] VK_ERROR_OUT_OF_DEVICE_MEMORY: vkAllocateMemory(): Host-coherent VkDeviceMemory objects cannot be associated with optimal-tiling images.
        [mvk-error] VK_ERROR_INITIALIZATION_FAILED: Shader library compile failed (Error code 3):
        program_source:53:18: error: no viable conversion from 'matrix<[...], 4 aka 4, 3 aka 3>' to 'matrix<[...], 3, 4>'
        """
        let dir = TempDir()
        let vulkan = try Data(contentsOf: Self.fixtures.appendingPathComponent("vulkan-only.exe"))
        dir.write("BG3/bin/bg3.exe", vulkan)
        dir.write("BG3/bin/bg3_dx11.exe", PEFixture.make())
        let game = Game(name: "Baldur's Gate 3", folder: dir.url.appendingPathComponent("BG3"), executableRelativePath: "bin/bg3.exe")
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 1), ranFor: 40, requestedGraphics: .dxmt)
        let finding = try #require(found.first { $0.subject == "moltenvk-shader" })
        #expect(finding.title == "macOS refused one of the game's Vulkan shaders")
        #expect(finding.fixes == [.startGameProgram])
        #expect(DiagnosticFix.startGameProgram.applies(to: game, capabilities: nil, traits: nil, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: false))
    }

    @Test func readsTheImportTable() throws {
        let vk = try #require(PEImports.dlls(of: Self.fixtures.appendingPathComponent("vulkan-only.exe")))
        #expect(vk.contains("vulkan-1.dll") && vk.contains("kernel32.dll") && vk.contains("user32.dll"))
        #expect(PEImports.isVulkanOnly(vk))
        let both = try #require(PEImports.dlls(of: Self.fixtures.appendingPathComponent("d3d11-and-vulkan.exe")))
        #expect(both.contains("d3d11.dll") && both.contains("vulkan-1.dll"))
        #expect(!PEImports.isVulkanOnly(both))
        // A real 32-bit DLL (cnc-ddraw).
        let dll = try #require(PEImports.dlls(of: Self.repo.appendingPathComponent("Resources/cnc-ddraw/ddraw.dll")))
        #expect(dll.contains("kernel32.dll") && dll.contains("user32.dll"))
        #expect(PEImports.dlls(of: Self.repo.appendingPathComponent("Package.swift")) == nil)
    }

    @Test func vulkanGameIsNotCalledDirectX() throws {
        let dir = TempDir()
        let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("vulkan-only.exe"))
        let game = makeGame(in: dir, exe: "DOOMEternalx64vk.exe", data: data)
        // A DLL beside it that names Direct3D doesn't make it a DirectX game.
        dir.write("Game/helper.dll", Data("d3d11.dll".utf8))
        let traits = GameTraits.inspect(game)
        #expect(traits.vulkanOnly)
        // What was found stays for the graphics choice.
        #expect(traits.usage == .d3d11)
        // A program that also names Direct3D 12 (loaded at run time) isn't called Vulkan-only.
        var both = data
        both.append(contentsOf: Array("d3d12.dll".utf8))
        let dir2 = TempDir()
        #expect(!GameTraits.inspect(makeGame(in: dir2, exe: "Game.exe", data: both)).vulkanOnly)
        let found = DiagnosticService.afterRun(game: game, log: "[Alloy] Starting wine x", state: .exited(code: 3), ranFor: 9,
                                               requestedGraphics: .dxmt, vulkanOnly: true)
        #expect(found.contains { $0.subject == "vulkan" })
        #expect(!found.contains { $0.kind == .graphicsBackendNotConfirmed })
    }

    @Test func oldSavedTraitsStillRead() throws {
        let old = #"{"usage":4,"machine":"x86-64","dlss":0,"isUnreal":false,"shipsVisualCppInstaller":false,"importsVisualCpp":false,"isDotNet":false}"#
        let traits = try JSONDecoder().decode(GameTraits.self, from: Data(old.utf8))
        #expect(!traits.vulkanOnly && traits.usage == .d3d11)
    }
}

struct ForceDX11Tests {
    @Test func notPassedOnD3DMetal() {
        var g = GraphicsConfiguration()
        g.forceDX11 = true
        g.backend = .dxmt
        #expect(g.forceDX11Applies)
        g.backend = .d3dMetal
        #expect(!g.forceDX11Applies)
        #expect(g.forceDX11)   // kept for when the player switches back
    }
}

struct SteamOutsideLibraryTests {
    @Test func steamGameCopiedElsewhereIsSpotted() throws {
        // A program linking to steam_api64.dll, built like the Vulkan fixture.
        let fixture = PEImportsTests.fixtures.appendingPathComponent("steam-api.exe")
        try #require(FileManager.default.fileExists(atPath: fixture.path))
        let dir = TempDir()
        let game = makeGame(in: dir, exe: "Game.exe", data: try Data(contentsOf: fixture))
        #expect(!SteamLibrary.isInSteamLibrary(game.executableURL))
        #expect(SteamLibrary.linksToSteam(game.executableURL))
        let pre = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil)
        #expect(pre.contains { $0.subject == "steamlibrary" && $0.severity == .info })
        // Closed within a minute: Steam is named as the likely cause.
        let after = DiagnosticService.afterRun(game: game, log: "", state: .exited(code: 53), ranFor: 4, requestedGraphics: .dxmt)
        #expect(after.first?.title == "Probably needs Steam running")
        // Not for a program that doesn't use Steam.
        let otherDir = TempDir()
        let other = makeGame(in: otherDir, exe: "Game.exe",
                             data: try Data(contentsOf: PEImportsTests.fixtures.appendingPathComponent("vulkan-only.exe")))
        #expect(!DiagnosticService.preflight(game: other, runtime: nil, prefix: nil).contains { $0.subject == "steamlibrary" })
        #expect(SteamLibrary.isInCrossOverBottle(URL(fileURLWithPath: "/Users/a/Library/Application Support/CrossOver/Bottles/Steam/drive_c/x.exe")))
    }
}

struct ReadOnlyGameFolderTests {
    @Test func readOnlyFolderIsReported() throws {
        let dir = TempDir()
        let game = makeGame(in: dir)
        #expect(!GameFolderAccess.isReadOnly(game.folder))
        #expect(!DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).contains { $0.kind == .readOnlyGameFolder })
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: game.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: game.folder.path) }
        #expect(GameFolderAccess.isReadOnly(game.folder))
        #expect(DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).contains { $0.kind == .readOnlyGameFolder })
    }
}

struct GameLauncherStubTests {
    @Test func swat4LikeLauncherOffersTheGame() throws {
        let dir = TempDir()
        var game = makeGame(in: dir, exe: "GameLauncher.exe", data: PEFixture.make(machine: 0x014c, pe32Plus: false))
        dir.write("Game/Content/System/Swat4.exe", PEFixture.make(machine: 0x014c, pe32Plus: false))
        dir.write("Game/Content/System/D3DDrv.dll", Data("....d3d9.dll....".utf8))
        dir.write("Game/Content/System/UCC.exe", PEFixture.make(machine: 0x014c, pe32Plus: false, subsystem: 3))
        dir.write("Game/Support/vcredist_x86.exe", PEFixture.make(machine: 0x014c, pe32Plus: false))
        #expect(GameLauncherStub.realProgram(for: game) == "Content/System/Swat4.exe")
        let finding = try #require(DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.kind == .launcherStub })
        #expect(finding.fixes == [.startGameProgram])
        #expect(DiagnosticFix.startGameProgram.apply(to: &game))
        #expect(game.executableURL.lastPathComponent == "Swat4.exe")
        // The renderer DLL beside it now counts as Direct3D.
        #expect(DirectXUsage.detect(game: game).contains(.d3d9))
        // Once the game itself is started, nothing more is offered.
        #expect(GameLauncherStub.realProgram(for: game) == nil)
    }

    @Test func noGuessWithoutEvidence() {
        let dir = TempDir()
        let game = makeGame(in: dir, exe: "Launcher.exe", data: PEFixture.make())
        dir.write("Game/bin/Tool.exe", PEFixture.make())
        #expect(GameLauncherStub.realProgram(for: game) == nil)
        // A program not named a launcher is left alone.
        let dir2 = TempDir()
        let other = makeGame(in: dir2, exe: "Start.exe", data: PEFixture.make())
        dir2.write("Game/x/Real.exe", PEFixture.make())
        dir2.write("Game/x/D3D9Drv.dll", Data("d3d9.dll".utf8))
        #expect(GameLauncherStub.realProgram(for: other) == nil)
    }
}
