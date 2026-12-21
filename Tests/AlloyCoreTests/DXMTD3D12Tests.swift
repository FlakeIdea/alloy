import Foundation
import Testing
@testable import AlloyCore

/// Alloy Game Engine DirectX 1–12, the test engine: DXMT's own d3d12.dll in place of Wine's, so DXMT runs DirectX 12 games there.
@Suite struct DXMTD3D12Tests {
    let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
    static let lib = "Wine Devel.app/Contents/Resources/wine/lib/wine/"

    /// An engine with DXMT (winemetal) and, when `dxmtD3D12`, a d3d12.dll that imports winemetal.dll as DXMT's does.
    func engine(in dir: TempDir, dxmtD3D12: Bool) -> WineRuntime {
        dir.write(Self.lib + "x86_64-windows/winemetal.dll", Data())
        dir.write(Self.lib + "x86_64-unix/winemetal.so", Data())
        // Wine's own d3d12 (vkd3d) never names winemetal.dll.
        dir.write(Self.lib + "x86_64-windows/d3d12.dll", Data((dxmtD3D12 ? "MZ\0KERNEL32.dll\0winemetal.dll\0" : "MZ\0KERNEL32.dll\0").utf8))
        return makeFakeRuntime(in: dir)
    }

    /// The stand-in for a game's AMD library counts only when it is Alloy's own (it forwards to d3d12.dll) and the
    /// engine's d3d12.dll is DXMT's.
    @Test func fidelityFXStandInIsReadFromTheEngine() {
        let plainDir = TempDir(), amdDir = TempDir(), ownDir = TempDir(), wineDir = TempDir()
        #expect(!engine(in: plainDir, dxmtD3D12: true).hasFidelityFXStandIn)
        amdDir.write(Self.lib + "x86_64-windows/" + FidelityFXStandIn.fileName, Data("MZ\0ffxCreateContext\0".utf8))
        #expect(!engine(in: amdDir, dxmtD3D12: true).hasFidelityFXStandIn)
        ownDir.write(Self.lib + "x86_64-windows/" + FidelityFXStandIn.fileName, Data("MZ\0d3d12.ffxCreateContext\0".utf8))
        #expect(engine(in: ownDir, dxmtD3D12: true).hasFidelityFXStandIn)
        wineDir.write(Self.lib + "x86_64-windows/" + FidelityFXStandIn.fileName, Data("MZ\0d3d12.ffxCreateContext\0".utf8))
        #expect(!engine(in: wineDir, dxmtD3D12: false).hasFidelityFXStandIn)
    }

    /// The stand-in for a game's NVIDIA Streamline library, by the same rule; and where the engine has one, it is the
    /// file that loads, not the one in the game's folder.
    @Test func streamlineStandInIsReadFromTheEngineAndLoaded() throws {
        let plainDir = TempDir(), nvidiaDir = TempDir(), ownDir = TempDir(), wineDir = TempDir()
        #expect(!engine(in: plainDir, dxmtD3D12: true).hasStreamlineStandIn)
        nvidiaDir.write(Self.lib + "x86_64-windows/" + StreamlineStandIn.fileName, Data("MZ\0slInit\0".utf8))
        #expect(!engine(in: nvidiaDir, dxmtD3D12: true).hasStreamlineStandIn)
        ownDir.write(Self.lib + "x86_64-windows/" + StreamlineStandIn.fileName, Data("MZ\0d3d12.slInit\0".utf8))
        let own = engine(in: ownDir, dxmtD3D12: true)
        #expect(own.hasStreamlineStandIn)
        wineDir.write(Self.lib + "x86_64-windows/" + StreamlineStandIn.fileName, Data("MZ\0d3d12.slInit\0".utf8))
        #expect(!engine(in: wineDir, dxmtD3D12: false).hasStreamlineStandIn)

        guard SystemCheck.isAppleSilicon else { return }
        var game = makeGame(in: ownDir)
        let prefix = makeInitializedPrefix(in: ownDir)
        game.graphics.backend = .dxmt
        let with = try backend.launchCommand(for: game, prefix: prefix, runtime: own, options: LaunchOptions()).environment["WINEDLLOVERRIDES"] ?? ""
        #expect(with.split(separator: ";").contains("sl.interposer=b"))
        let without = try backend.launchCommand(for: game, prefix: prefix, runtime: engine(in: plainDir, dxmtD3D12: true), options: LaunchOptions())
            .environment["WINEDLLOVERRIDES"] ?? ""
        #expect(!without.contains("sl.interposer"))
        // The game page says so: DLSS Frame Generation works there whatever Alloy's DLSS switch says.
        #expect(backend.capabilities(of: own).dlssFrameGenerationByEngine == [.dxmt])
        #expect(backend.capabilities(of: engine(in: plainDir, dxmtD3D12: true)).dlssFrameGenerationByEngine.isEmpty)
        #expect(DLSSUsage.streamlineNoteOnAlloyEngine.contains("with this switch on or off"))
    }

    @Test func dxmtsOwnD3D12IsReadFromTheEngine() {
        // Each engine's folder is held for the whole test: a TempDir removes its files when it goes away.
        let releasedDir = TempDir(), mainDir = TempDir()
        let released = engine(in: releasedDir, dxmtD3D12: false)
        #expect(released.hasDXMT && !released.hasDXMTD3D12)
        #expect(!GraphicsBackendKind.dxmt.runsDirectX12(on: released))
        let main = engine(in: mainDir, dxmtD3D12: true)
        #expect(main.hasDXMTD3D12)
        #expect(GraphicsBackendKind.dxmt.runsDirectX12(on: main))
        // Only DXMT gains it; the others are as before, with or without an engine.
        #expect(!GraphicsBackendKind.wined3dOpenGL.runsDirectX12(on: main))
        #expect(GraphicsBackendKind.d3dMetal.runsDirectX12(on: nil))
        #expect(!GraphicsBackendKind.dxmt.runsDirectX12(on: nil))
        // The picker names it, so the test engine's DirectX 12 can be found and chosen.
        #expect(GraphicsBackendKind.dxmt.displayName(on: main) == "Alloy Game Engine DirectX 1–12")
        #expect(GraphicsBackendKind.dxmt.directXVersions(on: main) == "DirectX 10–11, DirectX 12 experimental")
        #expect(GraphicsBackendKind.dxmt.displayName(on: released) == GraphicsBackendKind.dxmt.displayName)
        #expect(GraphicsBackendKind.dxmt.directXVersions(on: released) == "DirectX 10–11")
        #expect(GraphicsBackendKind.d3dMetal.displayName(on: main) == GraphicsBackendKind.d3dMetal.displayName)
        if SystemCheck.isAppleSilicon {
            #expect(backend.capabilities(of: main).status(of: .dxmt).isUsable)
        }
        // Compatibility mode on an engine whose DirectX 10+ is DXMT's never names WineD3D or OpenGL as the drawer.
        #expect(GraphicsBackendKind.wined3dOpenGL.isPlainDXMT(on: released))
        #expect(GraphicsBackendKind.wined3dOpenGL.displayName(on: main) == "Compatibility mode")
        #expect(!GraphicsBackendKind.wined3dOpenGL.pathLabel(on: main).contains("OpenGL"))
        #expect(GraphicsBackendKind.wined3dOpenGL.directXVersions(on: main).hasPrefix("Alloy's engine for DirectX 10–11 and experimental 12"))
        #expect(!GraphicsBackendKind.wined3dOpenGL.isPlainDXMT(on: nil))
        #expect(GraphicsBackendKind.wined3dOpenGL.displayName(on: nil) == GraphicsBackendKind.wined3dOpenGL.displayName)
    }

    @Test func aDirectX12OnlyGameGoesToDXMTOnThatEngine() throws {
        guard SystemCheck.isAppleSilicon else { return }
        let mainDir = TempDir(), releasedDir = TempDir()
        let main = engine(in: mainDir, dxmtD3D12: true)
        let dx12 = GraphicsDefaults.choose(usage: [.d3d12], machine: .x64, runtimes: [main], preferredRuntime: nil, backend: backend)
        #expect(dx12.backend == .dxmt && dx12.runtime?.id == main.id)
        // 32-bit programs have no Direct3D 12 in DXMT's build (it's 64-bit only).
        let x86 = GraphicsDefaults.choose(usage: [.d3d12], machine: .x86, runtimes: [main], preferredRuntime: nil, backend: backend)
        #expect(x86.backend != .dxmt)
        // Without it, DirectX 12-only games still don't go to DXMT.
        let released = engine(in: releasedDir, dxmtD3D12: false)
        let before = GraphicsDefaults.choose(usage: [.d3d12], machine: .x64, runtimes: [released], preferredRuntime: nil, backend: backend)
        #expect(before.backend != .dxmt)
    }

    @Test func aFrameRateCapReachesDXMTsD3D12() throws {
        guard SystemCheck.isAppleSilicon else { return }
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.graphics.graphicsCard = .apple   // this test reads the other engine settings; the card has its own test
        let prefix = makeInitializedPrefix(in: dir)
        let main = engine(in: dir, dxmtD3D12: true)
        game.graphics.backend = .dxmt
        game.graphics.frameRateCap = .fixed(60)
        let at120 = LaunchOptions(displayRefreshRate: 120)
        // That engine is also told the video memory to report: Alloy's pick for this Mac, or the person's.
        let keep = "d3d12.keepMemoryMB=\(MemoryKeeper.automaticMB());d3d12.shaderModel=6.0"
        let auto = "dxgi.videoMemoryMB=\(VideoMemory.automaticMB());\(keep)"
        #expect(try backend.launchCommand(for: game, prefix: prefix, runtime: main, options: at120).environment["DXMT_CONFIG"]
                == "\(auto);d3d11.preferredMaxFrameRate=60;d3d12.preferredMaxFrameRate=60")
        game.graphics.videoMemoryMB = 6144
        #expect(try backend.launchCommand(for: game, prefix: prefix, runtime: main, options: at120).environment["DXMT_CONFIG"]
                == "dxgi.videoMemoryMB=6144;\(keep);d3d11.preferredMaxFrameRate=60;d3d12.preferredMaxFrameRate=60")
        // DirectX 12 games are told Shader Model 6.6 only when chosen or when their program asks for it (below).
        game.graphics.shaderModel = .newest
        #expect(try backend.launchCommand(for: game, prefix: prefix, runtime: main, options: at120).environment["DXMT_CONFIG"]?
                    .contains("d3d12.shaderModel=6.6") == true)
        game.graphics.shaderModel = .automatic
        game.graphics.keepMemoryMB = 0
        #expect(try backend.launchCommand(for: game, prefix: prefix, runtime: main, options: at120).environment["DXMT_CONFIG"]?
                    .contains("d3d12.keepMemoryMB=0;") == true)
        game.graphics.keepMemoryMB = nil
        game.graphics.videoMemoryMB = nil
        let releasedDir = TempDir()
        let released = engine(in: releasedDir, dxmtD3D12: false)
        #expect(try backend.launchCommand(for: game, prefix: prefix, runtime: released, options: at120).environment["DXMT_CONFIG"]
                == "d3d11.preferredMaxFrameRate=60")
    }

    @Test func dxmtsD3D12DeviceIsEvidenceAndItsFailureIsExplained() throws {
        // As written by DXMT main's d3d12 with patches/dxmt-main/0004, measured in the test engine.
        let made = "info:  Found config env: dxgi.maxFrameLatency=2\ninfo:  D3D12CreateDevice: Created a Direct3D 12 device\n"
        let confirmed = try #require(GraphicsVerifier.verify(backend: .dxmt, log: made))
        #expect(confirmed.kind == .graphicsBackendConfirmed)
        let failed = DiagnosticService.analyze(log: "err:   D3D12CreateDevice: Failed to create a device: 0x80004005",
                                               exitState: .exited(code: 1), requestedGraphics: .dxmt)
        let finding = try #require(failed.first { $0.kind == .directX12Unsupported })
        #expect(finding.title == "Alloy's engine couldn't start this game with DirectX 12")
        #expect(finding.evidence == "err:   D3D12CreateDevice: Failed to create a device: 0x80004005")
        #expect(DiagnosticService.analyze(log: made, exitState: .exited(code: 0), requestedGraphics: .dxmt)
            .allSatisfy { $0.kind != .directX12Unsupported })
    }
}
