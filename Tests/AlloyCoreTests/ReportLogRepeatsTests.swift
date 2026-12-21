import Foundation
import Testing
@testable import AlloyCore

/// Reports from 16 Dec 2026: Trailmakers' last 400 lines were all the same follow-on GPU error, so the first error was
/// lost; Forza Horizon 6's were the same three COM lines. And a DirectX 11 game on Alloy's engine was asked about
/// "DirectX 12" (Ori and the Blind Forest).
@Suite struct ReportLogRepeatsTests {
    static let ignored = #"err:   Device error at frame 11807: Error Domain=MTLCommandBufferErrorDomain Code=4 "Ignored (for causing prior/excessive GPU errors)" UserInfo={NSUnderlyingError=0x60000144b630}"#

    @Test func theFirstErrorSurvivesAFloodOfCopies() {
        var lines = ["[Alloy] Starting wine \"Trailmakers.exe\"", "info:  Maximum supported feature level: D3D_FEATURE_LEVEL_11_1",
                     #"err:   Device error at frame 9000: Error Domain=MTLCommandBufferErrorDomain Code=2 "Caused GPU Timeout Error""#]
        for frame in 0..<5_000 {
            lines.append(Self.ignored.replacingOccurrences(of: "11807", with: String(11807 + frame))
                .replacingOccurrences(of: "0x60000144b630", with: String(format: "0x6000%08x", frame)))
        }
        lines.append("[Alloy] Ran for 3 min 52 s")
        let kept = DiagnosticReport.withoutRepeats(lines)
        #expect(kept.count == 7)
        #expect(kept.contains { $0.contains("Caused GPU Timeout Error") })
        #expect(kept[5] == "[Alloy] … 4998 repeated lines left out …")
        #expect(kept.last == "[Alloy] Ran for 3 min 52 s")

        let report = DiagnosticReport(game: nil, runtime: nil, prefix: nil, state: nil, findings: [], log: lines.joined(separator: "\n"))
        #expect(report.logTail.contains { $0.contains("Caused GPU Timeout Error") })
        #expect(report.markdown().contains("repeats left out"))
    }

    @Test func aRepeatingGroupOfLinesIsKeptTwice() {
        let group = ["01f8:err:ole:com_get_class_object class {834366da} not registered",
                     "01f8:err:ole:create_server class {834366da} not registered"]
        let kept = DiagnosticReport.withoutRepeats(Array(repeating: group, count: 30).flatMap { $0 })
        #expect(kept == group + group + ["[Alloy] … 56 repeated lines left out …"])
    }

    @Test func differentLinesAndAlloysOwnAreAllKept() {
        let lines = ["fixme:a", "fixme:b", "[Alloy] x", "[Alloy] x", "[Alloy] x", "fixme:a"]
        #expect(DiagnosticReport.withoutRepeats(lines) == lines)
    }

    @Test func directX12MeansADirect3D12DeviceWasMade() {
        #expect(DirectX12Request.ranOnAlloyEngine(log: "info:  D3D12CreateDevice: Created a Direct3D 12 device"))
        // Unity looks at DirectX 12 and then draws with DirectX 11 (Timberborn).
        #expect(!DirectX12Request.ranOnAlloyEngine(log: "info:  D3D12CreateDevice: Created a Direct3D 12 device\ninfo:  Using feature level D3D_FEATURE_LEVEL_11_1"))
        #expect(DirectX12Request.ranOnAlloyEngine(log: "info:  Using feature level D3D_FEATURE_LEVEL_11_1\ninfo:  D3D12CreateDevice: Created a Direct3D 12 device"))
        // Ori and the Blind Forest on Alloy's engine: Direct3D 11 only.
        #expect(!DirectX12Request.ranOnAlloyEngine(log: "info:  Maximum supported feature level: D3D_FEATURE_LEVEL_11_1\ninfo:  Using feature level D3D_FEATURE_LEVEL_11_0"))
        #expect(!DirectX12Request.ranOnAlloyEngine(log: "err:   D3D12CreateDevice: Failed to create a device: 0x80004005"))
    }
}
