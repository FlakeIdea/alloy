import Foundation
import Testing
@testable import AlloyCore

@Suite struct AlloyDX12CrashTests {
    let mhw = """
    [Alloy] Starting wine "MonsterHunterWorld.exe"
    info:  D3D12CreateDevice: Created a Direct3D 12 device
    wine: Unhandled page fault on write access to 0000000000000000 at address 0000000142219969 (thread 010c), starting debugger...
    [Alloy] Exited with code 5
    """
    let dx11Crash = """
    info:  Maximum supported feature level: D3D_FEATURE_LEVEL_11_1
    wine: Unhandled page fault on write access to 0000000000000000 at address 0000000142219969 (thread 010c), starting debugger...
    """

    @Test func alloyDX12CrashOffersD3DMetalNotCompatibilityMode() throws {
        let found = DiagnosticService.analyze(log: mhw, exitState: .exited(code: 5), requestedGraphics: .dxmt)
        let crash = try #require(found.first { $0.kind == .crash })
        #expect(!crash.fixes.contains(.compatibilityMode))
        #expect(crash.fixes.contains(.addD3DMetal))
        #expect(crash.suggestion.contains("DirectX 12 option in its own graphics settings"))
    }

    @Test func otherCrashesKeepCompatibilityMode() throws {
        let found = DiagnosticService.analyze(log: dx11Crash, exitState: .exited(code: 5), requestedGraphics: .dxmt)
        let crash = try #require(found.first { $0.kind == .crash })
        #expect(crash.fixes.contains(.compatibilityMode))
        #expect(!crash.suggestion.contains("DirectX 12"))
    }

    @Test func compatibilityModeReportSaysDX12RanOnAlloy() {
        let log = """
        info:  D3D12CreateDevice: Created a Direct3D 12 device
        wine: Unhandled exception 0x80000003 in thread 24 at address 0000000140CB9DD8 (thread 0024), starting debugger...
        """
        let found = DiagnosticService.analyze(log: log, exitState: .exited(code: 3), requestedGraphics: .wined3dOpenGL)
        #expect(found.contains { $0.title == "DirectX 12 ran on Alloy's engine" })
        #expect(!found.contains { $0.kind == .graphicsBackendNotConfirmed })
        #expect(found.allSatisfy { !$0.fixes.contains(.compatibilityMode) })
    }
}
