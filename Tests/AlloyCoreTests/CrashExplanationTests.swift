import Foundation
import Testing
@testable import AlloyCore

@Suite struct CrashExplanationTests {
    func first(_ log: String) -> DiagnosticFinding? { DiagnosticService.analyze(log: log).first }

    @Test func explainsEachKindOfCrash() throws {
        let null = try #require(first("wine: Unhandled page fault on read access to 0000000000000000 at address 0000000140012345 (thread 0124), starting debugger..."))
        #expect(null.kind == .crash && null.detail.contains("null pointer"))
        #expect(null.fixes == [.forceDX11, .turnOffDLSS, .turnOffMetalFXUpscaling, .compatibilityMode])
        let write = try #require(first("wine: Unhandled page fault on write access to 00000001DEADBEEF at address 0000000140012345"))
        #expect(write.detail.contains("write memory it doesn't own"))
        #expect(first("wine: Unhandled exception 0xc0000409 in thread 124")?.subject == "crash-failfast")
        #expect(first("wine: Unhandled exception 0xe06d7363 in thread 124")?.subject == "crash-cpp")
        #expect(first("wine: Unhandled stack overflow at address 0000000140012345")?.subject == "crash-stack")
    }

    @Test func shaderModelFindingsOfferTheOtherModel() throws {
        let gap = try #require(first("err:  dxil: 64-bit atomic compare-exchange (Metal has no 64-bit compare-and-swap)"))
        #expect(gap.kind == .shaderNotConverted && gap.fixes == [.olderShaderModel, .addD3DMetal])
        let old = try #require(first("Your graphics card does not support Shader Model 6.6"))
        #expect(first("this video card does not support Shader Model 6,6")?.kind == .shaderModelTooOld)
        #expect(old.kind == .shaderModelTooOld && old.fixes.first == .newerShaderModel)
        var game = Game(name: "G", folder: URL(fileURLWithPath: "/tmp/g"), executableRelativePath: "g.exe", prefixID: UUID())
        game.graphics.backend = .dxmt
        let none = { (fix: DiagnosticFix) in fix.applies(to: game, capabilities: nil, traits: nil, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: true) }
        #expect(none(.olderShaderModel) && none(.newerShaderModel))
        #expect(DiagnosticFix.olderShaderModel.apply(to: &game) && game.graphics.shaderModel == .older)
        #expect(none(.newerShaderModel) && !none(.olderShaderModel))
        game.graphics.backend = .d3dMetal
        #expect(!none(.newerShaderModel))
    }

    @Test func aSpecificCauseReplacesTheGeneralCrash() throws {
        let findings = DiagnosticService.analyze(log: "wine: Unhandled illegal instruction at address 0000000140012345 (thread 0124)")
        #expect(findings.map(\.kind) == [.illegalInstruction])
        #expect(findings.first?.fixes == [.advertiseAVX])
        let lost = DiagnosticService.analyze(log: """
            LogD3D11RHI: Error: Unreal Engine is exiting due to D3D device being lost. (Error: 0x887A0006 - 'HUNG')
            wine: Unhandled exception 0x80000003 in thread 0124
            """)
        #expect(lost.map(\.kind) == [.graphicsDeviceLost])
        #expect(DiagnosticService.analyze(log: "err:virtual:allocate_virtual_memory out of memory for allocation, base (nil) size 40000000").first?.kind == .outOfMemory)
        #expect(DiagnosticService.analyze(log: "err:virtual:allocate_virtual_memory out of memory for allocation", exitState: .exited(code: 0)).isEmpty)
        // Deadlock's start: Wine's probe for ever smaller reservations, then the game plays on for a minute.
        let probe = (0..<12).map { "0ad8:err:virtual:allocate_virtual_memory out of memory for allocation, base 0x0 size \(String(0x8000_0000 >> $0, radix: 16))" }
        let played = probe + (0..<40).map { "info:  line \($0) of the game playing" } + ["[Alloy] Stopped (signal 15)"]
        #expect(!DiagnosticService.analyze(log: played.joined(separator: "\n"), exitState: .terminatedBySignal(15)).contains { $0.kind == .outOfMemory })
        // Frozen right after start (Deadlock's Settings, 18 Dec): nothing logged after the probe, still not memory.
        let frozen = probe + ["info:  two lines", "info:  of the game", "[Alloy] Stopped (signal 9)"]
        #expect(!DiagnosticService.analyze(log: frozen.joined(separator: "\n"), exitState: .terminatedBySignal(9)).contains { $0.kind == .outOfMemory })
        #expect(DiagnosticService.analyze(log: "[S_API FAIL] SteamAPI_Init() failed; no appID found.").first?.kind == .storeRequired)
    }

    @Test func missingDLLsGetTheMatchingInstall() throws {
        let vc = try #require(first(#"err:module:import_dll Library MSVCP140.dll (which is needed by L"C:\\Game\\game.exe") not found"#))
        #expect(vc.fixes == [.installVisualCpp])
        let net = try #require(first(#"err:module:import_dll Library mscoree.dll (which is needed by L"C:\\Game\\tool.exe") not found"#))
        #expect(net.fixes == [.installDotNet])
        let other = try #require(first(#"err:module:import_dll Library foo.dll (which is needed by L"C:\\Game\\game.exe") not found"#))
        #expect(other.fixes == [.addDLL] && other.suggestion.contains("_CommonRedist"))
    }

    @Test func fixesApplyOnlyWhereTheyChangeSomething() {
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.graphics.backend = .dxmt
        let unreal = GameTraits(usage: [.d3d11, .d3d12], machine: .x64, isUnreal: true)
        func applies(_ fix: DiagnosticFix, traits: GameTraits? = nil, caps: BackendCapabilities? = nil) -> Bool {
            fix.applies(to: game, capabilities: caps, traits: traits, visualCppInstalled: true, dotNetInstalled: false, hasD3DMetal: true)
        }
        #expect(applies(.forceDX11, traits: unreal) && !applies(.forceDX11))
        #expect(!applies(.turnOffDLSS) && !applies(.installVisualCpp) && applies(.installDotNet) && !applies(.addD3DMetal))
        #expect(applies(.compatibilityMode) && applies(.syncOff))
        var changed = game
        #expect(DiagnosticFix.compatibilityMode.apply(to: &changed) && changed.graphics.backend == .wined3dOpenGL)
        #expect(!DiagnosticFix.installVisualCpp.apply(to: &changed))
        game = changed
        #expect(!applies(.compatibilityMode))
        #expect(DiagnosticFix.forceDX11.apply(to: &changed) && changed.graphics.forceDX11)
    }

    @Test func unrecognisedExitsOfferCompatibilityMode() {
        let findings = DiagnosticService.analyze(log: "nothing useful", exitState: .exited(code: 3))
        // Let the Game Choose DirectX shows only for a game with Use DirectX 11 on (`applies`).
        #expect(findings.first?.kind == .nonZeroExit && findings.first?.fixes == [.letGameChooseDirectX, .compatibilityMode])
    }
}

@Suite struct CrashDialogTests {
    @Test func readsAndTurnsOffWinesCrashWindow() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let reg = prefix.path.appendingPathComponent("user.reg")
        try Data("WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\WineDbg] 1793817892\n#time=1dd6c8c93f0fa26\n\"ShowCrashDialog\"=dword:00000001\n".utf8).write(to: reg)
        #expect(!CrashDialog.isOff(in: prefix))
        try Data("WINE REGISTRY Version 2\n\n[Software\\\\Other] 1\n\"ShowCrashDialog\"=dword:00000000\n\n[Software\\\\Wine\\\\WineDbg] 1793817892\n#time=1dd6c8c93f0fa26\n\"ShowCrashDialog\"=dword:00000000\n".utf8).write(to: reg)
        #expect(CrashDialog.isOff(in: prefix))
        let cmd = CrashDialog.turnOffCommand(like: LaunchCommand(executable: URL(fileURLWithPath: "/w/bin/wine"), arguments: ["game.exe"],
                                                                 environment: ["WINEPREFIX": prefix.path.path]))
        #expect(cmd.arguments == ["reg", "add", #"HKCU\Software\Wine\WineDbg"#, "/v", "ShowCrashDialog", "/t", "REG_DWORD", "/d", "0", "/f"])
        #expect(cmd.environment["WINEPREFIX"] == prefix.path.path)
    }
}

@Suite struct ScaledFullscreenTests {
    @Test func readsAndTurnsOnFullscreenWithoutDisplayModeChanges() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let reg = prefix.path.appendingPathComponent("user.reg")
        try Data("WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\Mac Driver] 1\n\"EmulateModeset\"=\"Y\"\n".utf8).write(to: reg)
        #expect(!ScaledFullscreen.isOn(in: prefix))
        // As Wine writes it after `reg add`.
        try Data("WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\X11 Driver] 1794780000\n#time=1dd6c8c93f0fa26\n\"EmulateModeset\"=\"Y\"\n".utf8).write(to: reg)
        #expect(ScaledFullscreen.isOn(in: prefix))
        let cmd = ScaledFullscreen.turnOnCommand(like: LaunchCommand(executable: URL(fileURLWithPath: "/w/bin/wine"), arguments: ["game.exe"],
                                                                     environment: ["WINEPREFIX": prefix.path.path]))
        #expect(cmd.arguments == ["reg", "add", #"HKCU\Software\Wine\X11 Driver"#, "/v", "EmulateModeset", "/t", "REG_SZ", "/d", "Y", "/f"])
        #expect(cmd.environment["WINEPREFIX"] == prefix.path.path)
    }
}
