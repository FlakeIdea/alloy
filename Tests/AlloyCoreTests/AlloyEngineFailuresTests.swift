import Foundation
import Testing
@testable import AlloyCore

@Suite struct AlloyEngineFailuresTests {
    func finding(_ kind: DiagnosticFinding.Kind, _ severity: DiagnosticFinding.Severity = .error) -> DiagnosticFinding {
        DiagnosticFinding(kind: kind, severity: severity, title: "", detail: "", suggestion: "", subject: "x", evidence: nil)
    }

    @Test func runsThatDidNotStartOrCrashedCount() {
        // Didn't open: quit with an error right after starting.
        #expect(AlloyEngineFailures.failed(after: .exited(code: 1), ranFor: 5, findings: []))
        #expect(AlloyEngineFailures.failed(after: .failed("no wine"), ranFor: 0, findings: []))
        // Crashed an hour in: a crash signal, or a crash in the log.
        #expect(AlloyEngineFailures.failed(after: .terminatedBySignal(11), ranFor: 3600, findings: []))
        #expect(AlloyEngineFailures.failed(after: .exited(code: 0), ranFor: 3600, findings: [finding(.crash)]))
        #expect(AlloyEngineFailures.failed(after: .exited(code: 3), ranFor: 900, findings: [finding(.graphicsDeviceLost)]))
        // The player quitting, or Alloy stopping the game, isn't a failure.
        #expect(!AlloyEngineFailures.failed(after: .exited(code: 0), ranFor: 5, findings: []))
        #expect(!AlloyEngineFailures.failed(after: .terminatedBySignal(15), ranFor: 600, findings: []))
        #expect(!AlloyEngineFailures.failed(after: .exited(code: 0), ranFor: 600, findings: [finding(.crash, .info)]))
    }

    @Test func offersD3DMetalFromTheSecondFailureAndAGoodRunResets() {
        var count = 0
        var offers: [Bool] = []
        for failed in [true, true, true] {
            let r = AlloyEngineFailures.record(failed: failed, count: count)
            count = r.count; offers.append(r.offer)
        }
        #expect(offers == [false, true, true] && count == 3)
        #expect(AlloyEngineFailures.record(failed: false, count: count) == (0, false))
    }

    @Test func gamesRememberFailuresAndTheirAnswer() throws {
        var game = Game(name: "G", folder: URL(fileURLWithPath: "/tmp/g"), executableRelativePath: "g.exe")
        game.alloyEngineFailures = 2
        game.declinedAlloyEngine = true
        let back = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(game))
        #expect(back.alloyEngineFailures == 2 && back.declinedAlloyEngine)
        // A library saved by an older Alloy has neither.
        let old = try JSONDecoder().decode(Game.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"G","folder":"file:///tmp/g/","executableRelativePath":"g.exe"}"#.utf8))
        #expect(old.alloyEngineFailures == 0 && !old.declinedAlloyEngine)
    }

    @Test func theEngineIsCalledAlloyEngine() {
        #expect(GraphicsBackendKind.dxmt.displayName == "Alloy Engine" && GraphicsBackendKind.dxmt.shortName == "Alloy Engine")
    }
}

@Suite struct D3DMetalOfferTests {
    @Test func offeredOnlyFor64BitDirectX11And12() {
        // Mirrors AppModel.d3dMetalCanRun (the app target isn't testable): D3DMetal runs 64-bit DirectX 11 and 12.
        func canRun(_ t: GameTraits?) -> Bool {
            guard let t else { return false }
            return !t.usage.isDisjoint(with: [.d3d11, .d3d12]) && [.x64, .arm64ec].contains(t.machine)
        }
        #expect(canRun(GameTraits(usage: [.d3d11], machine: .x64)))
        #expect(canRun(GameTraits(usage: [.d3d12], machine: .x64)))
        #expect(!canRun(GameTraits(usage: [.d3d9], machine: .x64)))
        #expect(!canRun(GameTraits(usage: [.d3d11], machine: .x86)))
        #expect(!canRun(nil))
    }
}
