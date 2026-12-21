import Foundation
import Testing
@testable import AlloyCore

/// Rules added from the 142 reports read on 17 Dec.
struct OvernightDiagnosticsTests {
    @Test func aGamesOwnMessageBoxBecomesAFinding() throws {
        // Enshrouded, a Vulkan game: this was a box on screen and nothing in the log.
        let log = #"0024:trace:msgbox:MSGBOX_OnInit L"No compatible graphics device found""#
        let finding = try #require(DiagnosticService.analyze(log: log).first { $0.kind == .gameMessage })
        #expect(finding.title == "The game says this Mac's graphics aren't supported")
        #expect(finding.detail.contains("“No compatible graphics device found”"))
        #expect(finding.fixes == [.addD3DMetal])

        let dx12 = try #require(DiagnosticService.analyze(log: #"0128:trace:msgbox:MSGBOX_OnInit L"DirectX 12 is not supported on your system. Try running without the -dx12 or -d3d12 command line argument.""#).first { $0.kind == .gameMessage })
        #expect(dx12.subject == "message-dx12")
        #expect(dx12.fixes == [.forceDX11, .addD3DMetal])

        // Gothic 1 Remake with Use DirectX 11 on: the game has no DirectX 11.
        let dx11 = try #require(DiagnosticService.analyze(log: #"0128:trace:msgbox:MSGBOX_OnInit L"DX11 feature level 11.0 is required to run the engine.\nRHI DX11 lack of support""#).first { $0.kind == .gameMessage })
        #expect(dx11.subject == "message-dx11")
        #expect(dx11.fixes.first == .letGameChooseDirectX)
        #expect(!dx11.detail.contains("\\n"))

        let steam = try #require(DiagnosticService.analyze(log: #"0024:trace:msgbox:MSGBOX_OnInit L"Steam must be running to play this game (SteamAPI_Init() failed).""#).first { $0.kind == .gameMessage })
        #expect(steam.subject == "message-steam")

        let other = try #require(DiagnosticService.analyze(log: #"0024:trace:msgbox:MSGBOX_OnInit L"Data folder not found""#).first { $0.kind == .gameMessage })
        #expect(other.title == "The game showed a message")
        // The user's home folder never shows in a finding.
        let home = LogRedactor.homePath
        let path = try #require(DiagnosticService.analyze(log: "0024:trace:msgbox:MSGBOX_OnInit L\"Can't open \(home)/Games/x.pak\"").first { $0.kind == .gameMessage })
        #expect(!path.detail.contains(home))
    }

    @Test func everyLogLevelRecordsMessageBoxes() {
        for level in [LogLevel.errors, .standard, .verbose] { #expect(level.wineDebug.contains("trace+msgbox")) }
    }

    @Test func aDirectX12FeatureGapIsNamed() throws {
        // The Witcher 3's DirectX 12 program: black screen, no menu.
        let log = """
        info:  D3D12CreateDevice: Created a Direct3D 12 device
        err:   CreatePipelineState: SO not supported
        err:   Failed to initialize shader: dxil: unsupported resource handle operation dx.op.annotateHandle
        """
        let finding = try #require(DiagnosticService.analyze(log: log).first { $0.kind == .directX12Unsupported })
        #expect(finding.title == "This game uses a DirectX 12 feature Alloy's engine doesn't have yet")
        #expect(finding.fixes == [.startGameProgram, .forceDX11, .addD3DMetal])
    }

    @Test func wineExceptionLinesAndMetalErrorsAreRecognised() {
        let failFast = DiagnosticService.analyze(log: "0124:err:seh:NtRaiseException Unhandled exception code c0000409 flags 1 addr 0x7bc3e2a1")
        #expect(failFast.first?.title == "The game stopped itself after an internal error")
        let gpu = DiagnosticService.analyze(log: #"err:   Device error at frame 11807: Error Domain=MTLCommandBufferErrorDomain Code=4 "Ignored (for causing prior/excessive GPU errors)""#)
        #expect(gpu.first?.kind == .graphicsDeviceLost)
        let uplay = DiagnosticService.analyze(log: "Calling UPLAY_Startup failed due to installation error")
        #expect(uplay.first?.kind == .storeRequired)
    }

    @Test func exitCode53MeansAMissingDLL() throws {
        let findings = DiagnosticService.analyze(log: "[Alloy] Starting wine", exitState: .exited(code: 53))
        let exit = try #require(findings.first { $0.kind == .nonZeroExit })
        #expect(exit.detail.contains("couldn't find a DLL"))
        #expect(exit.fixes.first == .repairEnvironment)
    }

    /// BeamNG.drive, 16 Dec: "Library bcrypt.dll … not found" in a new environment.
    @Test func aMissingWindowsFileTheEngineShipsMeansTheEnvironmentIsIncomplete() throws {
        let dir = TempDir()
        dir.write("engine/wine/bin/wine", Data(), executable: true)
        dir.write("engine/wine/lib/wine/i386-windows/bcrypt.dll", Data())
        let runtime = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("engine/wine/bin/wine"),
                                  root: dir.url.appendingPathComponent("engine/wine"))
        let log = #"00d4:err:module:import_dll Library bcrypt.dll (which is needed by L"Z:\\Games\\BeamNG.drive\\BeamNG.drive.exe") not found"# + "\n"
            + #"00d4:err:module:import_dll Library steam_api.dll (which is needed by L"Z:\\Games\\BeamNG.drive\\BeamNG.drive.exe") not found"#
        let found = DiagnosticService.environmentFindings(DiagnosticService.analyze(log: log), runtime: runtime)
        let incomplete = try #require(found.first { $0.kind == .environmentIncomplete })
        #expect(incomplete.fixes == [.repairEnvironment])
        #expect(incomplete.detail.contains("bcrypt.dll"))
        // A file the engine doesn't provide is still a missing DLL.
        #expect(found.contains { $0.kind == .missingDLL && $0.subject == "steam_api.dll" })
        #expect(!found.contains { $0.kind == .missingDLL && $0.subject == "bcrypt.dll" })

        let kernel = DiagnosticService.analyze(log: "wine: could not load kernel32.dll, status c0000135")
        #expect(kernel.map(\.kind) == [.environmentIncomplete])
        #expect(DiagnosticService.analyze(log: "wine: could not load kernel32.dll, status c0000001").first?.kind == .runtimeBroken)
    }

    @Test func anEnvironmentWithoutItsWindowsFilesIsIncomplete() throws {
        let dir = TempDir()
        dir.write("engine/wine/bin/wine", Data(), executable: true)
        for i in 0..<300 {
            dir.write("engine/wine/lib/wine/x86_64-windows/lib\(i).dll", Data())
            dir.write("engine/wine/lib/wine/i386-windows/lib\(i).dll", Data())
        }
        let runtime = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("engine/wine/bin/wine"),
                                  root: dir.url.appendingPathComponent("engine/wine"))
        let prefix = WinePrefix(name: "Test", path: dir.url.appendingPathComponent("prefix"), runtimeID: runtime.id)
        // Not set up at all yet: that is `isInitialized`'s business.
        #expect(prefix.missingSystemFiles(for: runtime) == nil)
        dir.write("prefix/system.reg", Data())
        // Set up, 64-bit folder filled (a few files never are), 32-bit folder cut short at a third.
        for i in 0..<290 { dir.write("prefix/drive_c/windows/system32/LIB\(i).DLL", Data()) }
        for i in 0..<100 { dir.write("prefix/drive_c/windows/syswow64/lib\(i).dll", Data()) }
        #expect(prefix.missingSystemFiles(for: runtime) == 200)
        #expect(prefix.isIncomplete(for: runtime))
        for i in 100..<285 { dir.write("prefix/drive_c/windows/syswow64/lib\(i).dll", Data()) }
        #expect(prefix.missingSystemFiles(for: runtime) == 15)
        #expect(!prefix.isIncomplete(for: runtime))
        // An engine laid out differently says nothing.
        let other = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("elsewhere/bin/wine"), root: dir.url.appendingPathComponent("elsewhere"))
        #expect(prefix.missingSystemFiles(for: other) == nil)
        #expect(!prefix.isIncomplete(for: other))
    }

    @Test func theRepairRunsWinesRefreshAsIfTheEnvironmentWereNew() throws {
        var fix = Game(name: "G", folder: URL(fileURLWithPath: "/g"), executableRelativePath: "g.exe")
        fix.graphics.forceDX11 = true
        #expect(DiagnosticFix.letGameChooseDirectX.applies(to: fix, capabilities: nil, traits: nil, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: true))
        #expect(DiagnosticFix.letGameChooseDirectX.apply(to: &fix))
        #expect(!fix.graphics.forceDX11)
        #expect(!DiagnosticFix.letGameChooseDirectX.applies(to: fix, capabilities: nil, traits: nil, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: true))
        #expect(WineBackend.bootstrapVariable == "WINEBOOTSTRAPMODE")
    }
}

/// Stop ends what the game's starter started, not only the starter (Hogwarts Legacy kept running, 17 Dec).
struct StopFamilyTests {
    @Test func findsWhatAProcessStarted() throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 30 & /bin/sh -c '/bin/sleep 31; true' & wait"]
        try shell.run()
        defer { shell.terminate() }
        var family: [pid_t] = []
        for _ in 0..<40 {
            family = WineProcesses.descendants(of: shell.processIdentifier)
            if family.count >= 3 { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        // sleep 30, the inner shell, and its sleep 31.
        #expect(family.count >= 3)
        #expect(!family.contains(shell.processIdentifier))
        for pid in family { kill(pid, SIGKILL) }
        #expect(WineProcesses.descendants(of: 999_999).isEmpty)
    }

    /// Wine starts programs detached from their starter, so the game is found by where its file is.
    @Test func findsTheGamesProgramsByTheirFolder() {
        let prefix = URL(fileURLWithPath: "/Data/Prefixes/steam")
        func process(_ pid: pid_t, _ program: String, prefix: String = "/Data/Prefixes/steam") -> ProcessCommandLine {
            ProcessCommandLine(pid: pid, executable: "/engine/wine", arguments: [program], environment: ["WINEPREFIX": prefix])
        }
        let all = [
            process(1, #"C:\Program Files (x86)\Steam\steam.exe"#),
            process(2, #"C:\Program Files (x86)\Steam\steamapps\common\Hogwarts Legacy\Phoenix\Binaries\Win64\HogwartsLegacy.exe"#),
            process(3, #"C:\windows\system32\explorer.exe"#),
            process(4, #"Z:\Users\me\Games\Hello Neighbor\HelloNeighbor/Binaries/Win64/HelloNeighbor-Win64-Shipping.exe"#),
            process(5, #"C:\Program Files (x86)\Steam\steamapps\common\Hogwarts Legacy\HogwartsLegacy.exe"#, prefix: "/Data/Prefixes/other"),
            process(6, "/Users/me/Games/Hello Neighbor/HelloNeighbor.exe"),
        ]
        let hogwarts = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps/common/Hogwarts Legacy")
        #expect(WineProcesses.programs(in: prefix, under: hogwarts, among: all) == [2])
        #expect(WineProcesses.programs(in: prefix, under: URL(fileURLWithPath: "/Users/me/Games/Hello Neighbor"), among: all) == [4, 6])
        // Steam's own session also covers the games in its library, never Wine's shared programs.
        #expect(WineProcesses.programs(in: prefix, under: prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam"), among: all) == [1, 2])
        #expect(WineProcesses.macPath(ofWindowsPath: #"D:\Games\x.exe"#, prefix: prefix) == nil)
    }
}

struct SteamExitTests {
    @Test func steamRestartingItselfIsNotAFailedGame() {
        #expect(SteamExit.normalised(.exited(code: 42), launcherIsSteam: true) == .exited(code: 0))
        #expect(SteamExit.normalised(.exited(code: 42), launcherIsSteam: false) == .exited(code: 42))
        #expect(SteamExit.normalised(.exited(code: 1), launcherIsSteam: true) == .exited(code: 1))
        #expect(!DLSSSafety.shouldTurnOff(after: SteamExit.normalised(.exited(code: 42), launcherIsSteam: true), ranFor: 20))
    }
}

@Test func installerRefusedAtTopOfMacDisk() throws {
    for line in [#"0124:trace:msgbox:MSGBOX_OnInit L"Setup was unable to create the directory \"Z:\\Games\".\n\nError 5: Toegang geweigerd.""#,
                 #"0124:trace:msgbox:MSGBOX_OnInit L"An error occurred when unpacking!\nUnarc.dll returned an error code: -11\nERROR: can't open file Z:\\Games\\Hogwarts Legacy\\CrashReportClient.pak""#] {
        let f = try #require(DiagnosticService.analyze(log: line).first { $0.kind == .gameMessage })
        #expect(f.title == "The installer can't write to the top of your Mac's disk")
        #expect(f.suggestion.contains("C:\\Games"))
    }
    let home = try #require(DiagnosticService.analyze(log: #"0124:trace:msgbox:MSGBOX_OnInit L"Setup was unable to create the directory \"Z:\\Users\\someone\\Games\".\n\nError 5""#).first { $0.kind == .gameMessage })
    #expect(home.title != "The installer can't write to the top of your Mac's disk")
}
