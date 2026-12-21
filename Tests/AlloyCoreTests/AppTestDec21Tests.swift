import Foundation
import Testing
@testable import AlloyCore

/// Found by testing Alloy Test build 512 in the real window on 21 Dec, with a DirectX 11 program that crashes on
/// Compatibility mode.
@Suite struct AppTestDec21Tests {
    /// The crash turned DLSS off and said "DLSS → MetalFX turned off" although Compatibility mode starts games without
    /// DLSS. Whether DLSS was on now comes from the launch's own environment.
    @Test func dlssCountsOnlyWhenTheLaunchSwitchedItOn() {
        #expect(MetalFXDLSS.isOn(in: ["DXMT_ENABLE_NVEXT": "1"], backend: .dxmt))
        #expect(MetalFXDLSS.isOn(in: ["D3DM_ENABLE_METALFX": "1"], backend: .d3dMetal))
        #expect(!MetalFXDLSS.isOn(in: [:], backend: .dxmt))
        #expect(!MetalFXDLSS.isOn(in: ["DXMT_ENABLE_NVEXT": "1"], backend: .wined3dOpenGL))
    }

    /// "Alloy's fixes below…" over an empty space: with no fix to offer the finding says so instead.
    @Test func crashFindingWithoutFixesSaysSo() {
        let log = "wine: Unhandled page fault on read access to 00000000000008FF at address 000000014000152E (thread 0024), starting debugger..."
        let crash = DiagnosticService.analyze(log: log).first { $0.kind == .crash }
        #expect(crash?.suggestion.contains(DiagnosticService.crashFixesNote) == true)
        let none = crash?.offering(fixes: 0)
        #expect(none?.suggestion.contains(DiagnosticService.crashNoFixNote) == true)
        #expect(none?.suggestion.contains("fixes") == false)
        #expect(crash?.offering(fixes: 2).suggestion == crash?.suggestion)
        #expect(!DiagnosticService.crashFixesNote.contains("below"))
    }

    /// Compatibility mode on Alloy's engine was logged as "WineD3D (OpenGL)" while DirectX 10 and up ran on the engine.
    @Test func compatibilityModeRunIsLabelledAsItRuns() {
        let dir = TempDir()
        dir.write("Wine Devel.app/Contents/Resources/wine/lib/wine/x86_64-windows/winemetal.dll", Data())
        dir.write("Wine Devel.app/Contents/Resources/wine/lib/wine/x86_64-unix/winemetal.so", Data())
        let engine = makeFakeRuntime(in: dir)
        let label = GraphicsBackendKind.wined3dOpenGL.runLabel(on: engine)
        #expect(label == "Compatibility mode: Alloy's engine, WineD3D for DirectX 1–9")
        // Short enough for the "Run this Windows program?" sheet's Graphics row with " (requested)" after it.
        #expect(label.count <= 60)
        #expect(DiagnosticReport.graphicsNote(.wined3dOpenGL, runtime: engine) == "Graphics: " + label)
        // Without DXMT in the engine, WineD3D really draws everything.
        #expect(GraphicsBackendKind.wined3dOpenGL.runLabel(on: nil) == GraphicsBackendKind.wined3dOpenGL.displayName)
        #expect(GraphicsBackendKind.dxmt.runLabel(on: engine) == GraphicsBackendKind.dxmt.displayName)
    }

    /// A .NET launcher added with Engine for new games on Best went on a 2022 Wine Devel in /Applications, the first
    /// Wine found, not on Alloy's engine.
    @Test func programWithoutModernDirectXGoesOnAlloysEngine() {
        let otherDir = TempDir(), engineDir = TempDir()
        let other = makeFakeRuntime(in: otherDir)
        engineDir.write("Wine Devel.app/Contents/Resources/wine/lib/wine/x86_64-windows/winemetal.dll", Data())
        engineDir.write("Wine Devel.app/Contents/Resources/wine/lib/wine/x86_64-unix/winemetal.so", Data())
        let engine = makeFakeRuntime(in: engineDir)
        let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in "11.20" })
        for usage: DirectXUsage in [[], [.d3d9]] {
            let choice = GraphicsDefaults.choose(usage: usage, machine: .x64, runtimes: [other, engine], preferredRuntime: nil, backend: backend)
            #expect(choice.runtime?.id == engine.id)
            #expect(choice.backend == .wined3dOpenGL)
        }
        // An engine picked in Settings still wins.
        let picked = GraphicsDefaults.choose(usage: [.d3d9], machine: .x64, runtimes: [other, engine], preferredRuntime: other, backend: backend)
        #expect(picked.runtime?.id == other.id)
    }
}
