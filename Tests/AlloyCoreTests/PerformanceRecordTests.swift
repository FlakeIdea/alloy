import Foundation
import Testing
@testable import AlloyCore

@Suite struct PerformanceRecordTests {
    /// The start of a line the Metal HUD wrote for a Direct3D 11 test program in Alloy's DXMT engine at 120 Hz.
    static let hudLine = "2026-11-30 17:23:47.057 d3d11loop.exe[41162:1021929] metal-HUD: 109,7.39,144.42,32.45,0.08,8.33,0.08,8.33,0.09,16.67,0.08"

    @Test func readsFrameTimesFromTheHUDsLine() throws {
        let frames = try #require(PerformanceRecord.frames(in: Self.hudLine))
        #expect(frames.map(\.interval) == [32.45, 8.33, 8.33, 16.67])
        #expect(frames.map(\.gpu) == [0.08, 0.08, 0.09, 0.08])
        #expect(PerformanceRecord.frames(in: "info:  Using feature level D3D_FEATURE_LEVEL_11_0") == nil)
        // A line cut short isn't read.
        #expect(PerformanceRecord.frames(in: "metal-HUD: 109,7.39,144.42,32.45") == nil)
        // A frame after a pause isn't a frame rate.
        #expect(PerformanceRecord.frames(in: "metal-HUD: 1,0,0,4000,0.1,10,0.1")?.map(\.interval) == [10])
    }

    @Test func framesBecomeFPSOncePerSample() throws {
        let tally = PerformanceRecord.FrameTally()
        tally.add(Array(repeating: (interval: 16.0, gpu: 2.0), count: 59) + [(interval: 56.0, gpu: 4.0)])
        let taken = try #require(tally.take())
        #expect(abs(taken.fps - 60) < 0.01)
        #expect(abs(taken.gpu - 2.0333) < 0.001)
        #expect(taken.slowest == 56)
        #expect(tally.take() == nil)
    }

    @Test func rowsSayWhatWasMeasured() {
        let shown = PerformanceRecord.Sample(elapsed: 95, fps: 14.4, gpuMilliseconds: 6.12, slowestFrameMilliseconds: 120,
                                             cpuCores: 1.84, memoryBytes: 3_435_973_837, thermal: .fair, lowPowerMode: true)
        #expect(PerformanceRecord.row(shown, change: "FPS fell from 60 to 14") ==
                "Performance 1:35 · 14 FPS (GPU 6.1 ms, slowest frame 120 ms) · CPU 1.8 cores · memory 3.2 GB · thermal warm · Low Power Mode on ← FPS fell from 60 to 14")
        let hidden = PerformanceRecord.Sample(elapsed: 3725)
        #expect(PerformanceRecord.row(hidden) == "Performance 1:02:05 · FPS not measured (metrics not shown) · thermal normal · Low Power Mode off")
    }

    @Test func sharpChangesAreNamed() {
        let a = PerformanceRecord.Sample(elapsed: 30, fps: 60, memoryBytes: 2 << 30)
        #expect(PerformanceRecord.change(from: nil, to: a) == nil)
        #expect(PerformanceRecord.change(from: a, to: .init(elapsed: 35, fps: 52, memoryBytes: 2 << 30)) == nil)
        #expect(PerformanceRecord.change(from: a, to: .init(elapsed: 35, fps: 14, memoryBytes: 2 << 30)) == "FPS fell from 60 to 14")
        #expect(PerformanceRecord.change(from: .init(elapsed: 35, fps: 14), to: .init(elapsed: 40, fps: 60)) == "FPS rose from 14 to 60")
        // Small games at low rates jitter; under 20 FPS isn't called a fall.
        #expect(PerformanceRecord.change(from: .init(elapsed: 1, fps: 18), to: .init(elapsed: 2, fps: 9)) == nil)
        #expect(PerformanceRecord.change(from: a, to: .init(elapsed: 35, fps: 60, memoryBytes: 2 << 30, thermal: .serious, lowPowerMode: true))
                == "thermal normal → hot, slowed down, Low Power Mode turned on")
        #expect(PerformanceRecord.change(from: a, to: .init(elapsed: 35, fps: 60, memoryBytes: 4 << 30)) == "memory up 2.0 GB")
    }

    @Test func aRowEveryThirtySecondsAndAtEveryChange() {
        let recorder = PerformanceRecord.Recorder(prefix: nil, frames: .init(), spacing: 30)
        let written = stride(from: 5.0, through: 90, by: 5).filter { t in
            recorder.decide(.init(elapsed: t, fps: t == 50 ? 10 : 60)) != nil
        }
        // 30 and 60 on time, 50 and 55 for the fall and the recovery, 85 thirty seconds after that.
        #expect(written == [30, 50, 55, 85])
        let later = PerformanceRecord.Recorder(prefix: nil, frames: .init(), spacing: 30)
        let afterAnHour = stride(from: 3600.0, through: 3900, by: 5).filter { later.decide(.init(elapsed: $0)) != nil }
        #expect(afterAnHour == [3600, 3720, 3840])
    }

    @Test func theReportListsTheRowsFromTheWholeLog() {
        let rows = (1...3).map { "[Alloy] Performance 0:\($0 * 3)0 · 60 FPS · thermal normal · Low Power Mode off" }
        let log = ([rows[0]] + Array(repeating: "fixme:ntdll:stub", count: 500) + Array(rows.dropFirst())).joined(separator: "\n")
        let report = DiagnosticReport(game: nil, runtime: nil, prefix: nil, state: .exited(code: 0), findings: [], log: log)
        #expect(report.duringPlay == rows.map { String($0.dropFirst("[Alloy] Performance ".count)) })
        #expect(!report.logTail.contains { $0.contains("Performance") })
        let text = report.markdown()
        #expect(text.contains("## During play"))
        #expect(text.contains("\n0:30 · 60 FPS"))
        let plain = DiagnosticReport(game: nil, runtime: nil, prefix: nil, state: nil, findings: [], log: "fixme")
        #expect(!plain.markdown().contains("During play"))
    }

    @Test func measuresThisProcess() {
        let usage = PerformanceRecord.usage(of: [getpid()])
        #expect(usage.cpuNanoseconds > 0)
        #expect(usage.residentBytes > 1_000_000)
        #expect(PerformanceRecord.usage(of: [-1]) == .init(cpuNanoseconds: 0, residentBytes: 0))
    }
}

@Suite(.serialized) struct PerformanceRecordWatchTests {
    @Test func hudLinesFeedTheRecordAndStayOutOfTheLog() throws {
        let hud = "metal-HUD: 1,0,0" + String(repeating: ",20.0,1.0", count: 50)
        // After its lines the program runs on until the test lets it close (a file appears): the record is only
        // written while the program runs, and on a busy Mac its first sample can come later than the 1.5 seconds the
        // lines take. A program that had closed by then got no row (about 1 run in 8 beside the other tests).
        let dir = TempDir()
        let close = dir.url.appendingPathComponent("close")
        let script = "for i in 1 2 3 4 5 6; do echo '\(hud)' >&2; echo plain; sleep 0.25; done; while [ ! -e \"$0\" ]; do sleep 0.05; done"
        let session = LaunchSession(command: LaunchCommand(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script, close.path]),
                                    logFile: nil)
        PerformanceRecord.watch(session, prefix: nil, every: 0.5, rowSpacing: 0.5)
        try session.start()
        func rowWritten() -> Bool {
            session.lines.contains { $0.text.hasPrefix("[Alloy] Performance ") && $0.text.contains("50 FPS (GPU 1.0 ms, slowest frame 20 ms)") }
        }
        let deadline = Date().addingTimeInterval(60)
        while !rowWritten(), Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        FileManager.default.createFile(atPath: close.path, contents: nil)
        session.waitUntilExit(timeout: 30)
        let text = session.lines.map(\.text)
        // Alloy's own "Starting sh -c …" line quotes the script.
        #expect(!session.lines.contains { $0.stream != .alloy && $0.text.contains("metal-HUD") })
        #expect(text.filter { $0 == "plain" }.count == 6)
        #expect(text.contains { $0.hasPrefix("[Alloy] Performance ") && $0.contains("50 FPS (GPU 1.0 ms, slowest frame 20 ms)") })
    }
}
