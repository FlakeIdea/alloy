import Foundation
import Testing
@testable import AlloyCore

@Suite struct DirectX12RequestTests {
    /// Exactly what DXMT printed in Alloy's engine when a test program called D3D12CreateDevice, and in Hogwarts Legacy.
    static let request = "warn:  DXGIAdapter: Unknown interface query 17399d75-964e-4c03-99f8-9d4fd196dd62"
    static let device = "info:  Using feature level D3D_FEATURE_LEVEL_11_1"

    @Test func dxmtsLineForWinesD3D12IsTheRequest() {
        #expect(DirectX12Request.isRequest(Self.request))
        #expect(!DirectX12Request.isRequest("warn:  DXGIAdapter: Unknown interface query f0db4c7f-fe5a-42a2-bd62-f2a6cf6fc83e"))
        #expect(!DirectX12Request.isRequest(Self.device))
    }

    @Test func onlyARequestWithNoDirectX11DeviceAfterItCounts() {
        // Hogwarts Legacy: asked, and no device.
        #expect(DirectX12Request.unmet(in: ["info:  Found config env: dxgi.maxFrameLatency=2", Self.request,
                                            "[Alloy] Stopped (signal 15)"]))
        // A game that checks for DirectX 12, then uses DirectX 11.
        #expect(!DirectX12Request.unmet(in: [Self.request, "info:  Maximum supported feature level: D3D_FEATURE_LEVEL_11_1", Self.device]))
        // A DirectX 11 game that never asks (10 Beautiful Postcards).
        #expect(!DirectX12Request.unmet(in: [Self.device, "[Alloy] Exited normally (code 0)"]))
        // Asked again after an earlier DirectX 11 device.
        #expect(DirectX12Request.unmet(in: [Self.request, Self.device, Self.request]))
    }

    @Test func analysisExplainsItOnlyForPathsWithoutDirectX12() {
        let log = ["info:  Vendor extension enabled: NVEXT", Self.request].joined(separator: "\n")
        let onDXMT = DiagnosticService.analyze(log: log, exitState: .terminatedBySignal(15), requestedGraphics: .dxmt)
        let found = onDXMT.first { $0.kind == .directX12Unsupported }
        #expect(found?.fixes == [.addD3DMetal])
        #expect(found?.evidence == Self.request)
        let onD3DMetal = DiagnosticService.analyze(log: log, exitState: .terminatedBySignal(15), requestedGraphics: .d3dMetal)
        #expect(!onD3DMetal.contains { $0.kind == .directX12Unsupported })
    }

    @Test func pathsWithDirectX12() {
        #expect(GraphicsBackendKind.allCases.filter(\.runsDirectX12) == [.vkd3d, .d3dMetal])
    }

    @Test func aGameThatAskedForDirectX12IsRemembered() throws {
        var game = Game(name: "G", folder: URL(fileURLWithPath: "/tmp/g"), executableRelativePath: "g.exe")
        game.askedForDirectX12 = true
        let back = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(game))
        #expect(back.askedForDirectX12)
        // Saved by an older Alloy: not set.
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(game)) as? [String: Any])
        json["askedForDirectX12"] = nil
        #expect(try !JSONDecoder().decode(Game.self, from: JSONSerialization.data(withJSONObject: json)).askedForDirectX12)
    }
}

@Suite(.serialized) struct DirectX12WatchTests {
    func run(_ script: String, settle: TimeInterval) throws -> (found: Bool, lines: [String]) {
        let command = LaunchCommand(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script])
        let session = LaunchSession(command: command, logFile: nil)
        let hits = Counter()
        DirectX12Request.watch(session, settle: settle) { hits.add() }
        try session.start()
        session.waitUntilExit(timeout: 15)
        return (hits.value == 1, session.lines.map(\.text))
    }

    @Test func aStillRunningGameThatAskedIsReportedOnceAfterTheWait() throws {
        let r = DirectX12RequestTests.request
        // The game runs until the test lets it close (a file appears), so it is still running when the wait ends
        // however busy the Mac is. With a fixed "sleep 2" the wait's timer sometimes came after the game had closed,
        // and nothing was reported (about 1 run in 8 beside the other tests).
        let dir = TempDir()
        let close = dir.url.appendingPathComponent("close")
        let script = "echo '\(r)'; echo '\(r)'; while [ ! -e \"$0\" ]; do sleep 0.05; done"
        let command = LaunchCommand(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script, close.path])
        let session = LaunchSession(command: command, logFile: nil)
        let hits = Counter(), reported = DispatchSemaphore(value: 0)
        let settle = 0.5
        DirectX12Request.watch(session, settle: settle) { hits.add(); reported.signal() }
        let started = DispatchTime.now()
        try session.start()
        let inTime = reported.wait(timeout: .now() + 60) == .success
        let waited = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
        // Still running for as long again as the test used to give it: a second report would come here.
        if inTime { Thread.sleep(forTimeInterval: 1.5) }
        FileManager.default.createFile(atPath: close.path, contents: nil)
        session.waitUntilExit(timeout: 30)
        #expect(inTime)
        // After the wait, not at the request.
        #expect(waited >= settle)
        #expect(hits.value == 1)
        #expect(session.lines.map(\.text).contains { $0.contains("asked for DirectX 12") })
    }

    @Test func aGameThatFallsBackToDirectX11IsNotReported() throws {
        let result = try run("echo '\(DirectX12RequestTests.request)'; sleep 0.2; echo '\(DirectX12RequestTests.device)'; sleep 1.5", settle: 0.6)
        #expect(!result.found)
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }
}
