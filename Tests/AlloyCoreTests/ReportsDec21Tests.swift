import Foundation
import Testing
@testable import AlloyCore

/// Reports of 20–21 Dec 2026 (596–636), from Alloy 3.0.2 players. Log lines are cut down and scrubbed.
struct ReportsDec21Tests {
    static let steamFolder = URL(fileURLWithPath: "/tmp/prefix/drive_c/Program Files (x86)/Steam")

    static func steamGame(_ name: String, appID: Int) -> Game {
        var game = Game(name: name, folder: steamFolder, executableRelativePath: "steam.exe", arguments: ["steam://rungameid/\(appID)"])
        game.graphics.backend = .wined3dOpenGL
        return game
    }

    // MARK: Modern games left in Compatibility mode (599, 601, 618)

    /// A player's report: Anno 117 through Steam, Compatibility mode with -dx11, a fail-fast after 1 min 35 s; the player
    /// then stopped it. Nothing said why.
    static let annoLog = """
    [Alloy] Starting wine "/tmp/prefix/drive_c/Program Files (x86)/Steam/steam.exe" steam://rungameid/3274580 -dx11
    [Alloy] Graphics: WineD3D (OpenGL)
    034c:err:winediag:wined3d_dll_init Using the OpenGL renderer.
    0404:err:winediag:wined3d_dll_init Using the OpenGL renderer.
    044c:err:module:import_dll Library SDL2.dll (which is needed by L"C:\\\\Program Files (x86)\\\\Steam\\\\bin\\\\gldriverquery.exe") not found
    info:  Using feature level D3D_FEATURE_LEVEL_11_1
    08c4:err:winediag:wined3d_dll_init Using the OpenGL renderer.
    0570:err:seh:NtRaiseException Unhandled exception code c0000409 flags 1 addr 0x1302623
    [Alloy] Stop requested
    [Alloy] Ran for 1 min 35 s
    [Alloy] Stopped (signal 15)
    """

    /// A player's report: Metaphor: ReFantazio through Steam on Compatibility mode, a page fault in the game.
    static let metaphorLog = """
    [Alloy] Starting wine "/tmp/prefix/drive_c/Program Files (x86)/Steam/steam.exe" steam://rungameid/2679460
    [Alloy] Graphics: WineD3D (OpenGL)
    038c:err:winediag:wined3d_dll_init Using the OpenGL renderer.
    04cc:err:winediag:wined3d_dll_init Using the OpenGL renderer.
    wine: Unhandled page fault on read access to 00000000000008FF at address 00000001410ED299 (thread 0540), starting debugger...
    05b4:fixme:thread:get_thread_times not implemented on this platform
    [Alloy] Ran for 42 s
    """

    @Test func aDirectX11GameThatCrashedInCompatibilityModeIsToldWhyAfterAnyLength() {
        // Metaphor: a DirectX 11 game whose files Alloy read (3.1 reads a Steam game's own program).
        let dx11 = GameTraits(usage: [.d3d11], machine: .x64)
        let game = Self.steamGame("Metaphor: ReFantazio", appID: 2679460)
        let found = DiagnosticService.afterRun(game: game, log: Self.metaphorLog, state: .closed, ranFor: 300,
                                               requestedGraphics: .wined3dOpenGL, traits: dx11)
        let first = found.first
        #expect(first?.subject == "compatibility-crash")
        #expect(first?.fixes == [.leaveCompatibilityMode])
        #expect(first?.evidence?.contains("Unhandled page fault") == true)
        // Said once: the general "The game crashed" for the same line goes.
        #expect(!found.contains { $0.kind == .crash && $0.subject == "crash" })
        // Stopped by the player after the crash counts too.
        #expect(DiagnosticService.compatibilityModeMisfit(traits: dx11, backend: .wined3dOpenGL, state: .terminatedBySignal(15),
                                                          ranFor: 42, log: Self.metaphorLog)?.subject == "compatibility-crash")
    }

    @Test func aDirectX12GameThatCrashedAfterAMinuteInCompatibilityModeIsToldWhy() {
        // Anno 117 draws with DirectX 12: crashed after 95 s, the minute limit no longer hides it.
        let dx12 = GameTraits(usage: [.d3d12], machine: .x64)
        let f = DiagnosticService.compatibilityModeMisfit(traits: dx12, backend: .wined3dOpenGL, state: .terminatedBySignal(15),
                                                          ranFor: 95, log: Self.annoLog)
        #expect(f?.subject == "compatibility-dx12")
        #expect(f?.detail.contains("crashed there") == true)
        #expect(f?.fixes == [.leaveCompatibilityMode, .addD3DMetal])
        // Without the game's files read, the start line's -dx11 still says it's a modern DirectX game.
        let unknown = DiagnosticService.compatibilityModeMisfit(traits: nil, backend: .wined3dOpenGL, state: .terminatedBySignal(15),
                                                                ranFor: 95, log: Self.annoLog)
        #expect(unknown?.subject == "compatibility-crash")
    }

    @Test func compatibilityModeIsLeftAloneWhenNothingSaysItIsTheCause() {
        let dx11 = GameTraits(usage: [.d3d11], machine: .x64)
        let dx9 = GameTraits(usage: [.d3d9], machine: .x86)
        // A DirectX 11 game that played and closed without a crash.
        let clean = Self.metaphorLog.replacingOccurrences(of: "wine: Unhandled page fault on read access to 00000000000008FF at address 00000001410ED299 (thread 0540), starting debugger...\n", with: "")
        #expect(DiagnosticService.compatibilityModeMisfit(traits: dx11, backend: .wined3dOpenGL, state: .closed, ranFor: 900, log: clean) == nil)
        // A DirectX 9 game, which Compatibility mode is made for.
        #expect(DiagnosticService.compatibilityModeMisfit(traits: dx9, backend: .wined3dOpenGL, state: .closed, ranFor: 900, log: Self.metaphorLog) == nil)
        // Nothing known about the game, and no -dx11 / -dx12 at its start.
        #expect(DiagnosticService.compatibilityModeMisfit(traits: nil, backend: .wined3dOpenGL, state: .closed, ranFor: 900, log: Self.metaphorLog) == nil)
        // Not on Alloy's engine, and not while it still runs.
        #expect(DiagnosticService.compatibilityModeMisfit(traits: dx11, backend: .dxmt, state: .closed, ranFor: 900, log: Self.metaphorLog) == nil)
        #expect(DiagnosticService.compatibilityModeMisfit(traits: dx11, backend: .wined3dOpenGL, state: .running(pid: 1), ranFor: 900, log: Self.metaphorLog) == nil)
        // A crash before WineD3D said anything isn't one on WineD3D.
        let before = """
        [Alloy] Starting wine game.exe -dx11
        0570:err:seh:NtRaiseException Unhandled exception code c0000409 flags 1 addr 0x1302623
        08c4:err:winediag:wined3d_dll_init Using the OpenGL renderer.
        """
        #expect(DiagnosticService.compatibilityModeMisfit(traits: dx11, backend: .wined3dOpenGL, state: .closed, ranFor: 900, log: before) == nil)
    }

    // MARK: .NET launchers on Wine Mono (635, 537)

    /// A player's report (Trails of Cold Steel IV) and 537 (Final Fantasy XIII): the launcher, a Windows Forms program,
    /// stopped under Wine Mono before it showed a window.
    static let monoLog = """
    Unhandled Exception:
    System.NotImplementedException: The method or operation is not implemented.
      at System.Drawing.Font.FromLogFont (System.Object lf, System.IntPtr hdc) [0x0009e] in <881e150859e047dba143982f9ad099a8>:0 
      at System.Drawing.Font.FromHfont (System.IntPtr hfont) [0x00029] in <881e150859e047dba143982f9ad099a8>:0 
      at System.Drawing.SystemFonts.get_DefaultFont () [0x0009e] in <881e150859e047dba143982f9ad099a8>:0 
      at System.Windows.Forms.Control.get_DefaultFont () [0x00007] in <ec4eb079760f4b2cad3017bac4150f59>:0 
      at System.Windows.Forms.ComboBox.get_PreferredHeight () [0x00008] in <ec4eb079760f4b2cad3017bac4150f59>:0 
      at System.Windows.Forms.Control..ctor () [0x00000] in <ec4eb079760f4b2cad3017bac4150f59>:0 
      at (wrapper remoting-invoke-with-check) System.Windows.Forms.ComboBox..ctor()
    [ERROR] FATAL UNHANDLED EXCEPTION: System.NotImplementedException: The method or operation is not implemented.
      at System.Drawing.Font.FromLogFont (System.Object lf, System.IntPtr hdc) [0x0009e] in <881e150859e047dba143982f9ad099a8>:0 
    """

    @Test func aDotNetLauncherStoppedByWineMonoIsOfferedMicrosoftDotNet() {
        let found = DiagnosticService.analyze(log: Self.monoLog, exitState: .closed)
        let f = found.first { $0.subject == "mono-notimplemented" }
        #expect(f?.fixes == [.installDotNetFramework])
        #expect(f?.detail.contains("System.Drawing.Font.FromLogFont") == true)
        #expect(f?.detail.contains("open its window") == true)
        #expect(f?.severity == .error)
    }

    @Test func aNotImplementedExceptionFromTheProgramsOwnCodeIsNotBlamedOnWineMono() {
        // Thrown by the game's own code, not by .NET.
        let own = """
        System.NotImplementedException: The method or operation is not implemented.
          at Game.Launcher.Start () [0x00012] in <0123456789abcdef0123456789abcdef>:0 
        """
        #expect(!DiagnosticService.analyze(log: own).contains { $0.subject == "mono-notimplemented" })
        // Microsoft's .NET prints no Mono offsets: nothing says Wine Mono is the one missing it.
        let microsoft = """
        System.NotImplementedException: The method or operation is not implemented.
           at System.Drawing.Font.FromLogFont(Object lf, IntPtr hdc)
        """
        #expect(!DiagnosticService.analyze(log: microsoft).contains { $0.subject == "mono-notimplemented" })
    }

    // MARK: CrossOver's Steam added as a game (612, 613)

    /// A player's report: after Steam's own Exit, steamwebhelper.exe from CrossOver's bottle kept running in Alloy's
    /// environment. Only that environment's leftovers count; CrossOver's own bottle is never one of them.
    @Test func steamsLeftoverHelpersAreStoppedOnlyInTheirOwnEnvironment() {
        let alloyHome = "/tmp/alloy/Prefixes/steam-0000"
        let bottle = "/tmp/home/Library/Application Support/CrossOver/Bottles/Steam"
        let helper = "Z:\\tmp\\home\\Library\\Application Support\\CrossOver\\Bottles\\Steam\\drive_c\\Program Files (x86)\\Steam\\bin\\cef\\cef.win64\\steamwebhelper.exe"
        func process(_ program: String, in home: String) -> ProcessCommandLine {
            ProcessCommandLine(pid: 1, executable: "wine", arguments: [program], environment: ["WINEPREFIX": home])
        }
        let home = URL(fileURLWithPath: alloyHome)
        #expect(WineProcesses.onlySteamLeftovers(in: home, among: [process(helper, in: alloyHome), process("C:\\windows\\system32\\services.exe", in: alloyHome)]))
        // Steam itself still open, or a game: nothing is stopped.
        #expect(!WineProcesses.onlySteamLeftovers(in: home, among: [process(helper, in: alloyHome), process("Z:\\Steam\\steam.exe", in: alloyHome)]))
        // CrossOver running its own Steam in its bottle isn't Alloy's environment.
        #expect(!WineProcesses.onlySteamLeftovers(in: home, among: [process(helper, in: bottle)]))
        #expect(!WineProcesses.onlySteamLeftovers(in: URL(fileURLWithPath: bottle), among: [process(helper, in: alloyHome)]))
    }

    @Test func steamsLeftoversAreStoppedOnlyAfterTheyStayAloneForALittleWhile() {
        var watch = WineProcesses.SteamLeftovers()
        var answers: [Bool] = []
        // Steam restarting itself after an update: alone for a moment, then a new steam.exe.
        for _ in 0..<(WineProcesses.SteamLeftovers.looksBeforeStop - 1) { answers.append(watch.shouldStop(afterLook: true)) }
        answers.append(watch.shouldStop(afterLook: false))
        for _ in 0..<(WineProcesses.SteamLeftovers.looksBeforeStop - 1) { answers.append(watch.shouldStop(afterLook: true)) }
        #expect(!answers.contains(true))
        let last = watch.shouldStop(afterLook: true)
        #expect(last)
    }

    @Test func crossOversSteamAddedAsAGameIsExplained() {
        let folder = URL(fileURLWithPath: "/tmp/home/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam")
        let game = Game(name: "Steam", folder: folder, executableRelativePath: "steam.exe")
        let f = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "crossover-steam" }
        #expect(f?.suggestion.contains("Find Steam Games in CrossOver") == true)
        // Alloy's own Steam isn't.
        let own = Game(name: "Steam", folder: Self.steamFolder, executableRelativePath: "steam.exe")
        #expect(!DiagnosticService.preflight(game: own, runtime: nil, prefix: nil).contains { $0.subject == "crossover-steam" })
    }

    // MARK: Invokyr stuck in Steam's overlay (620, 621)

    static let invokyrLog = """
    [Alloy] Starting wine /tmp/games/Invokyr/Invokyr.exe
    07b8:err:sync:RtlpWaitForCriticalSection section 00000000638B22A8 "?" wait timed out in thread 07b8, blocked by 085c, retrying (60 sec)
    [Alloy] Saved thread backtraces to /tmp/logs/Invokyr-threads-1.txt
    07b8:err:sync:RtlpWaitForCriticalSection section 00000000638B22A8 "?" wait timed out in thread 07b8, blocked by 085c, retrying (60 sec)
    [Alloy] Stopped (signal 15)
    """

    static let invokyrThreads = """
    Thread 07b8 (waiting for the lock):
      4 0x006fffdf774c81 RtlEnterCriticalSection+0x91() [dlls/ntdll/sync.c:381] in ntdll (0x00000000000004)
      5 0x006fffcd46acb7 in fmodstudio (+0x1bacb7) (0x00000000000004)

    Thread 085c (holding the lock):
    =>0 0x006fffcf6d56f7 wine_unix_call+0x6d() [dlls/mmdevapi/mmdevapi_private.h:120] in mmdevapi (0x000000720b9be0)
      1 0x006fffcf6d56f7 stream_init+0x3d7() in mmdevapi
      2 0x006fffcf6ce1ef client_Initialize+0x5f() in mmdevapi
      3 0x006fffd769a670 in gameoverlayrenderer64 (+0xba670) (0000000000000000)
      4 0x006fffcd46ea57 in fmodstudio (+0x1bea57) (0000000000000000)
    """

    @Test func aGameStuckInsideSteamsOverlayIsOfferedTurningItOff() {
        let game = Game(name: "Invokyr", folder: URL(fileURLWithPath: "/tmp/games/Invokyr"), executableRelativePath: "Invokyr.exe")
        let found = DiagnosticService.afterRun(game: game, log: Self.invokyrLog, state: .terminatedBySignal(15), ranFor: 81,
                                               requestedGraphics: .dxmt, steamOverlay: true, stuckThreads: { _ in Self.invokyrThreads })
        let f = found.first
        #expect(f?.subject == "steam-overlay-stuck")
        #expect(f?.fixes == [.turnOffSteamOverlay])
        #expect(f?.detail.contains("starting its sound") == true)
        // With the overlay off in Settings, or a stuck lock without the overlay in it, nothing is said about it.
        #expect(!DiagnosticService.afterRun(game: game, log: Self.invokyrLog, state: .terminatedBySignal(15), ranFor: 81,
                                            requestedGraphics: .dxmt, steamOverlay: false, stuckThreads: { _ in Self.invokyrThreads })
            .contains { $0.subject == "steam-overlay-stuck" })
        let plain = Self.invokyrThreads.replacingOccurrences(of: "gameoverlayrenderer64", with: "game")
        #expect(SteamOverlay.stuckFinding(threads: plain) == nil)
        #expect(SteamOverlay.stuckFinding(threads: nil) == nil)
    }

    // MARK: Minecraft Dungeons II, a Microsoft GDK build (596, 597)

    @Test func aMicrosoftGDKBuildIsNamedFromUnrealsCrashFile() {
        // The crash file's message, as Unreal wrote it (the build machine's path shortened).
        let crash = UnrealCrash.Details(type: "Assert",
            message: "LowLevelFatalError [File:D:\\a\\_work\\1\\s\\UnrealEngine\\Engine\\Platforms\\GDK\\Source\\Runtime\\GDKRuntime\\Private\\GDKRuntimeInitialize.cpp] [Line: 84] \nError: Game Runtime is not installed",
            stack: ["Dungeons-WinGDK-Shipping 0x0000000140000000 + 131b4fd"])
        let f = UnrealCrash.finding(crash, ranDX12OnAlloy: false)
        #expect(f.subject == "xbox-gaming-runtime")
        #expect(f.title == "This is a Microsoft Store / Xbox build of the game")
        #expect(f.suggestion.contains("may be built differently"))
        #expect(f.fixes.isEmpty)
        // The same words in the run's own log.
        let log = """
        [Alloy] Starting wine /tmp/games/Dungeons/Dungeons.exe -dx11
        Error: Game Runtime is not installed
        [Alloy] Ran for 23 s
        """
        #expect(DiagnosticService.analyze(log: log, exitState: .exited(code: 1)).contains { $0.subject == "xbox-gaming-runtime" })
        // An Unreal game in Compatibility mode that stopped for this isn't told Compatibility mode is the reason.
        var game = Game(name: "Dungeons", folder: URL(fileURLWithPath: "/tmp/games/Dungeons"), executableRelativePath: "Dungeons.exe")
        game.graphics.backend = .wined3dOpenGL
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 1), ranFor: 23, requestedGraphics: .wined3dOpenGL,
                                               traits: GameTraits(usage: [.d3d11, .d3d12], machine: .x64, isUnreal: true))
        #expect(found.first?.subject == "xbox-gaming-runtime")
        #expect(!found.contains { $0.subject == "compatibility-dx12" })
    }
}
