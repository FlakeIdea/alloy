import Testing
@testable import AlloyCore

/// The engine prints these when it works around something a game does (fixes 105–110: inputs a shader reads but
/// nothing writes, output types that don't fit the render targets, input layouts without an input the shader lists,
/// border colours Metal doesn't have). The game keeps running and draws, so Alloy must not report them as a problem.
struct EngineWorkaroundWarningTests {
    @Test func workaroundWarningsAreNotFindings() {
        let log = """
        warn:  Pixel shader reads inputs the vertex shader doesn't write (register mask 4); they read as 0
        warn:  Pixel shader output types don't fit the render targets; they are written as the targets' types
        warn:  CreateInputLayout: Vertex shader reads TEXCOORD_3 but it's not in the input layout; it reads as 0
        warn:  CreateSamplerState: Unsupported border color (0.5, 0.5, 0.5, 0); using transparent black
        warn:  CreateSamplerState: Unsupported border color (0.2, 0.2, 0.2, 1); using opaque black
        warn:  CreateSamplerState: Unsupported border color (32, 32, 32, 32); using opaque white
        """
        #expect(DiagnosticService.analyze(log: log, exitState: .exited(code: 0)).isEmpty)
    }
}
