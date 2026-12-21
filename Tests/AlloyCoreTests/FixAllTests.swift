import Foundation
import Testing
@testable import AlloyCore

/// Fixes of 17 Dec (afternoon): the open app items after the overnight run.
@Suite struct FixAllTests {
    let backend = WineBackend()
    static let lib = "Wine Devel.app/Contents/Resources/wine/lib/wine/"

    func alloyEngine(in dir: TempDir, d3dMetal: Bool) -> WineRuntime {
        dir.write(Self.lib + "x86_64-windows/winemetal.dll", Data())
        dir.write(Self.lib + "x86_64-unix/winemetal.so", Data())
        dir.write(Self.lib + "x86_64-windows/d3d12.dll", Data("MZ\0KERNEL32.dll\0winemetal.dll\0".utf8))
        return makeFakeRuntime(in: dir, d3dMetal: d3dMetal)
    }

    /// A DirectX 12-only game starts on Alloy's own engine, also when the Mac already has D3DMetal, and is told how
    /// to switch if it doesn't run well. Where the engine has no DirectX 12 (macOS 14), D3DMetal is chosen.
    @Test func directX12OnlyGamesStartOnAlloysEngineAlsoWithD3DMetalInstalled() throws {
        guard SystemCheck.isAppleSilicon else { return }
        let withDir = TempDir(), withoutDir = TempDir()
        let with = alloyEngine(in: withDir, d3dMetal: true), without = alloyEngine(in: withoutDir, d3dMetal: false)
        guard backend.capabilities(of: with).status(of: .d3dMetal).isUsable else { return }
        let dx12 = GameTraits(usage: [.d3d12], machine: .x64)
        for program in ["eldenring.exe", "HogwartsLegacy.exe", "Cyberpunk2077.exe"] {
            let choice = GraphicsDefaults.choose(usage: [.d3d12], machine: .x64, runtimes: [with], preferredRuntime: nil,
                                                 backend: backend, directX12OnEngine: true)
            #expect(choice.backend == .dxmt, "\(program)")
            #expect(choice.reason.contains("experimental") && choice.reason.contains("switch it to D3DMetal under Graphics"))
        }
        let macOS14 = GraphicsDefaults.choose(usage: [.d3d12], machine: .x64, runtimes: [with], preferredRuntime: nil,
                                              backend: backend, directX12OnEngine: false)
        #expect(macOS14.backend == .d3dMetal)
        if DirectX12OnAlloy.systemAllows() {
            let unknown = GraphicsDefaults.choose(traits: dx12, runtimes: [with], preferredRuntime: nil, backend: backend, program: "eldenring.exe")
            #expect(unknown.backend == .dxmt)
        }
        let alone = GraphicsDefaults.choose(traits: dx12, runtimes: [without], preferredRuntime: nil, backend: backend, program: "eldenring.exe")
        #expect(alone.backend == .dxmt || !DirectX12OnAlloy.systemAllows())
        if alone.backend == .dxmt { #expect(alone.reason.contains("add Apple's D3DMetal")) }
        // A game that also has DirectX 11 still goes to Alloy's engine.
        let both = GraphicsDefaults.choose(traits: GameTraits(usage: [.d3d11, .d3d12], machine: .x64), runtimes: [with],
                                           preferredRuntime: nil, backend: backend, program: "game.exe")
        #expect(both.backend == .dxmt)
    }

    /// A game update that changes only a DLL beside the program is scanned again.
    @Test func aChangedDLLBesideTheProgramIsScannedAgain() throws {
        let dir = TempDir()
        let game = makeGame(in: dir)
        let cache = GameScanCache(url: dir.url.appendingPathComponent("scans.json"))
        _ = cache.traits(for: game)
        #expect(cache.saved(for: game) != nil)
        dir.write("Game/renderer.dll", Data("MZ\0d3d11.dll\0".utf8))
        #expect(cache.saved(for: game) == nil)
        _ = cache.traits(for: game)
        #expect(cache.saved(for: game) != nil)
        // Other files (saves, logs) don't count.
        dir.write("Game/save.dat", Data([1, 2, 3]))
        #expect(cache.saved(for: game) != nil)
        // The same DLL replaced by a newer one does.
        dir.write("Game/renderer.dll", Data("MZ\0d3d11.dll\0d3d12.dll\0".utf8))
        #expect(cache.saved(for: game) == nil)
    }

    /// A game that closed behind its starter has no exit code of its own: "Closed", and its log decides whether it
    /// counts as a crash.
    @Test func aGameBehindAStarterIsJudgedByItsLog() {
        #expect(LaunchState.closed.summary == "Closed")
        #expect(!LaunchState.closed.isRunning)
        #expect(!DLSSSafety.shouldTurnOff(after: .closed, ranFor: 10))
        #expect(DLSSSafety.shouldTurnOff(after: .closed, ranFor: 10, crashInLog: true))
        #expect(!DLSSSafety.shouldTurnOff(after: .closed, ranFor: DLSSSafety.window + 1, crashInLog: true))
        #expect(CrashStreak.record(.closed, ranFor: 10, count: 1, crashInLog: true).count == 2)
        #expect(CrashStreak.record(.closed, ranFor: 10, count: 1).count == 0)
        let crash = DiagnosticService.analyze(log: "wine: Unhandled page fault on read access to 0000000000000118 at address 0000000141578DF9 (thread 0124), starting debugger...",
                                              exitState: .closed, requestedGraphics: .dxmt)
        #expect(AlloyEngineFailures.showsCrash(crash))
        #expect(AlloyEngineFailures.failed(after: .closed, ranFor: 600, findings: crash))
        #expect(!AlloyEngineFailures.failed(after: .closed, ranFor: 600, findings: []))
    }

    /// Steam's helpers left after steam.exe has gone are recognised whatever is about to start.
    @Test func steamLeftoversAreOnlyHelpers() {
        let home = URL(fileURLWithPath: "/tmp/alloy-test-prefix")
        func process(_ name: String) -> ProcessCommandLine {
            ProcessCommandLine(pid: 1, executable: "wine", arguments: ["C:\\Program Files (x86)\\Steam\\\(name)"],
                               environment: ["WINEPREFIX": home.path])
        }
        #expect(WineProcesses.onlySteamLeftovers(in: home, among: [process("steamwebhelper.exe"), process("services.exe")]))
        #expect(!WineProcesses.onlySteamLeftovers(in: home, among: [process("steamwebhelper.exe"), process("steam.exe")]))
        #expect(!WineProcesses.onlySteamLeftovers(in: home, among: [process("steamwebhelper.exe"), process("game.exe")]))
        #expect(!WineProcesses.onlySteamLeftovers(in: home, among: [process("services.exe")]))
    }

    /// A player's report: "Use DirectX 11" on a game Steam starts reached Steam (`steam.exe steam://rungameid/… -dx11`), so
    /// the game stayed on DirectX 12. Now it goes to the game through -applaunch.
    @Test func theDirectX11SwitchReachesAGameSteamStarts() throws {
        let dir = TempDir()
        var game = makeGame(in: dir, exe: "steam.exe")
        game.arguments = ["steam://rungameid/1631270"]
        let prefix = makeInitializedPrefix(in: dir)
        let runtime = alloyEngine(in: dir, d3dMetal: false)
        let backend = WineBackend(installRoots: [], managedRuntimesDirectory: dir.url)
        guard SystemCheck.isAppleSilicon else { return }
        game.graphics.backend = .dxmt
        game.graphics.forceDX11 = true
        let on = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil))
        #expect(Array(on.arguments.dropFirst()) == ["-applaunch", "1631270", "-dx11"])
        game.graphics.forceDX11 = false
        let off = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil))
        #expect(Array(off.arguments.dropFirst()) == ["steam://rungameid/1631270"])
    }

    /// With the overlay on, Steam's own switch keeps it out of DirectX 12 on Alloy's engine; the game's own setting
    /// wins, other graphics paths and "overlay off" are left alone.
    @Test func theOverlayStaysOutOfDirectX12OnAlloysEngine() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        let prefix = makeInitializedPrefix(in: dir)
        let runtime = alloyEngine(in: dir, d3dMetal: false)
        let backend = WineBackend(installRoots: [], managedRuntimesDirectory: dir.url)
        guard SystemCheck.isAppleSilicon else { return }
        #expect(backend.capabilities(of: runtime).status(of: .dxmt).isUsable)
        let name = SteamOverlay.noDirectX12Variable
        game.graphics.backend = .dxmt
        let on = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil, steamOverlay: true))
        #expect(on.environment[name] == "1")
        let off = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil))
        #expect(off.environment[name] == nil)
        game.environment[name] = "0"
        let own = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil, steamOverlay: true))
        #expect(own.environment[name] == "0")
        game.environment = [:]
        game.graphics.backend = .wined3dOpenGL
        let other = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(metalGuardLibrary: nil, steamOverlay: true))
        #expect(other.environment[name] == nil)
    }

    /// The Xbox build's own error line is explained (Forever.Ago's log, 16 Dec).
    @Test func theXboxBuildIsNamed() {
        let found = DiagnosticService.analyze(log: "GameCoreApiException: Failed to initialize the XGame Runtime\nUnderlying Return Code: GameRuntimeDllNotFound (0x89240101)",
                                              exitState: .exited(code: 1), requestedGraphics: .dxmt)
        let xbox = found.filter { $0.subject == "xbox-gaming-runtime" }
        #expect(xbox.count == 1)
        #expect(xbox.first?.severity == .error)
    }

    /// Wine's setup ends by adding its root devices. An environment stopped just before that has every file, and
    /// still no controller services and half of the 32-bit registry (measured: stopped at 44 s of 49).
    @Test func aSetupStoppedJustBeforeItsEndIsIncomplete() throws {
        let dir = TempDir()
        dir.write("engine/wine/bin/wine", Data(), executable: true)
        for i in 0..<300 {
            dir.write("engine/wine/lib/wine/x86_64-windows/lib\(i).dll", Data())
            dir.write("engine/wine/lib/wine/i386-windows/lib\(i).dll", Data())
            dir.write("prefix/drive_c/windows/system32/lib\(i).dll", Data())
            dir.write("prefix/drive_c/windows/syswow64/lib\(i).dll", Data())
        }
        let runtime = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("engine/wine/bin/wine"),
                                  root: dir.url.appendingPathComponent("engine/wine"))
        let prefix = WinePrefix(name: "Test", path: dir.url.appendingPathComponent("prefix"), runtimeID: runtime.id)
        let late = "[System\\\\ControlSet001\\\\Services\\\\nsiproxy] 1\n"
        dir.write("prefix/system.reg", Data(late.utf8))
        // An engine whose setup program doesn't add that device says nothing.
        dir.write("engine/wine/lib/wine/x86_64-windows/wineboot.exe", Data("MZ".utf8))
        #expect(prefix.setupReachedItsEnd(for: runtime) == nil)
        #expect(!prefix.isIncomplete(for: runtime))
        dir.write("engine/wine/lib/wine/x86_64-windows/wineboot.exe", Data(#"MZ...root\wine\winebth.root\wine\winebus.root\wine\wineusb"#.utf8))
        #expect(prefix.setupReachedItsEnd(for: runtime) == false)
        #expect(prefix.isIncomplete(for: runtime))
        // A repair that changed nothing is remembered for this engine, so it isn't run at every start.
        prefix.noteRepair(for: runtime)
        #expect(prefix.repairWasTried(for: runtime))
        #expect(!prefix.isIncomplete(for: runtime))
        // The whole environment: the note goes away.
        let whole = late + "[System\\\\ControlSet001\\\\Enum\\\\ROOT\\\\WINE\\\\WINEBUS] 1\n"
        dir.write("prefix/system.reg", Data(whole.utf8))
        #expect(prefix.setupReachedItsEnd(for: runtime) == true)
        prefix.noteRepair(for: runtime)
        #expect(!prefix.repairWasTried(for: runtime))
        #expect(!prefix.isIncomplete(for: runtime))
    }

    /// Steam's "Unexpected Transport Error" in an environment cut short (no network service) is named, with Repair.
    @Test func steamsTransportErrorPointsAtTheEnvironment() {
        let log = """
        src\\common\\net_misc.cpp (252) : Assertion Failed: CalcUnIPThisBox - GetAdaptersAddresses returned 2
        src\\steamUI\\webuitransportcontroller.cpp (165) : Failed to reconnect to websocket: wine
        """
        let found = DiagnosticService.analyze(log: log)
        #expect(found.first?.kind == .environmentIncomplete)
        #expect(found.first?.subject == "steam-transport")
        #expect(found.first?.fixes == [.repairEnvironment])
        #expect(DiagnosticService.analyze(log: "Steam encountered an unexpected error during startup (0x3008)").first?.subject == "steam-transport")
    }

    /// The switch that keeps the pointer on a fullscreen game's display is read back from the environment.
    @Test func thePointerSwitchIsReadFromTheEnvironment() {
        let off = "[Software\\\\Wine\\\\X11 Driver] 1765950000\n\"EmulateModeset\"=\"Y\"\n\n[Software\\\\Wine\\\\Other]\n\"GrabFullscreen\"=\"Y\"\n"
        #expect(MouseInFullscreen.isSet(false, userRegistry: off))
        #expect(!MouseInFullscreen.isSet(true, userRegistry: off))
        let on = off.replacingOccurrences(of: "\"EmulateModeset\"=\"Y\"", with: "\"EmulateModeset\"=\"Y\"\n\"GrabFullscreen\"=\"Y\"")
        #expect(MouseInFullscreen.isSet(true, userRegistry: on))
        #expect(!MouseInFullscreen.isSet(false, userRegistry: on))
        #expect(MouseInFullscreen.isSet(false, userRegistry: on.replacingOccurrences(of: "\"GrabFullscreen\"=\"Y\"\n\n", with: "\"GrabFullscreen\"=\"N\"\n\n")))
        let command = MouseInFullscreen.command(on: true, like: LaunchCommand(executable: URL(fileURLWithPath: "/wine"), arguments: ["game.exe"], environment: ["WINEPREFIX": "/p"]))
        #expect(command.arguments == ["reg", "add", #"HKCU\Software\Wine\X11 Driver"#, "/v", "GrabFullscreen", "/t", "REG_SZ", "/d", "Y", "/f"])
        #expect(command.environment["WINEPREFIX"] == "/p")
        #expect(AppSettings().keepMouseInGame)
    }

    /// GOG's installer is a .NET program (it needs Wine Mono first) that hands over to a second installer.
    @Test func gogsInstallerGetsWineMonoAndIsFollowedPastItsFirstProgram() {
        #expect(GameStore.gog.installerNeedsWineMono)
        #expect(!GameStore.steam.installerNeedsWineMono && !GameStore.epic.installerNeedsWineMono)
        // EA's package runs .NET steps: without Mono it stops with INST-14-1603 (19 Dec email).
        #expect(GameStore.ea.installerNeedsWineMono)
        #expect(GameStore.epic.appNeedsWineMono && !GameStore.steam.appNeedsWineMono && !GameStore.gog.appNeedsWineMono)
        // The web installer has ended; the installer it started still runs beside Wine's own programs.
        #expect(StoreInstaller.installerStillWorking(programs: ["services.exe", "explorer.exe", "setup_galaxy.exe"]))
        #expect(!StoreInstaller.installerStillWorking(programs: ["services.exe", "winedevice.exe", "explorer.exe", "rpcss.exe"]))
        #expect(!StoreInstaller.installerStillWorking(programs: []))
        // Steam was already open in the same environment: it is not the installer.
        #expect(!StoreInstaller.installerStillWorking(programs: ["services.exe", "steam.exe", "steamwebhelper.exe"], besides: ["steam.exe", "steamwebhelper.exe"]))
        #expect(StoreInstaller.installerStillWorking(programs: ["steam.exe", "galaxyinstaller.exe"], besides: ["steam.exe"]))
    }

    /// A report about Steam carries the end of Steam's updater log (players' reports: Steam closed a minute after
    /// updating, and Wine's output can't say why); a game started through Steam gets it only when Steam restarted itself.
    @Test func steamReportsCarryTheUpdaterLog() throws {
        let dir = TempDir()
        let steam = dir.url.appendingPathComponent("Steam/steam.exe")
        var lines = (1...80).map { "[2026-12-19 10:00:\(String(format: "%02d", $0 % 60))] Verifying all executable checksums \($0)" }
        lines += ["[2026-12-19 10:01:20] Update complete, launching Steam...", "[2026-12-19 10:01:20] Shutdown", "",
                  "[2026-12-19 10:01:21] Startup - Steam Client launched with: \"C:\\Program Files (x86)\\Steam\\steam.exe\" -cef-disable-gpu",
                  "[2026-12-19 10:01:22] Copied from \(FileManager.default.homeDirectoryForCurrentUser.path)/Library/Caches/x"]
        dir.write("Steam/logs/bootstrap_log.txt", Data(lines.joined(separator: "\r\n").utf8))
        let tail = try #require(SteamUpdaterLog.tail(steamFolder: steam.deletingLastPathComponent(), since: Date().addingTimeInterval(-30)))
        #expect(tail.count == 60)
        #expect(tail.contains("[2026-12-19 10:01:20] Shutdown"))
        #expect(tail.last == "[2026-12-19 10:01:22] Copied from ~/Library/Caches/x")   // redacted like the rest of a report
        #expect(!tail.contains(""))
        // Written before the run started: about another run.
        #expect(SteamUpdaterLog.tail(steamFolder: steam.deletingLastPathComponent(), since: Date().addingTimeInterval(3600)) == nil)
        #expect(SteamUpdaterLog.tail(steamFolder: dir.url, since: nil) == nil)
        // Steam itself: always. A game through Steam: only when Steam restarted itself in the run. Other programs: never.
        #expect(SteamUpdaterLog.belongsInReport(executable: steam, arguments: ["-cef-disable-gpu"], log: ""))
        #expect(!SteamUpdaterLog.belongsInReport(executable: steam, arguments: ["-cef-disable-gpu", "steam://rungameid/990080"], log: "[Alloy] Ran for 5 min"))
        #expect(SteamUpdaterLog.belongsInReport(executable: steam, arguments: ["steam://rungameid/990080"],
                                                log: "[Alloy] Launcher exited (exited with code 42); the game is still running"))
        #expect(!SteamUpdaterLog.belongsInReport(executable: dir.url.appendingPathComponent("Game/game.exe"), arguments: [], log: "exited with code 42"))
    }

    /// Steam's own update is read from the end of its bootstrap log (lines as Steam wrote them on 17 Dec 2026).
    @Test func steamsOwnUpdateIsReadFromItsLog() throws {
        let start = """
        [2026-12-17 10:23:13] Startup - updater built May 20 2024 14:26:54
        [2026-12-17 10:23:13] Verification complete
        [2026-12-17 10:23:13] Downloading update...
        [2026-12-17 10:23:13] Checking for available updates...
        [2026-12-17 10:23:15] Downloaded new manifest: /client/steam_client_win32 version 1769731672, installed version 0, existing pending version 0
        [2026-12-17 10:23:15] Add pending download: https://cdn.steamstatic.com/client/strings_en_all.zip.8eef428d
        """
        #expect(SteamSelfUpdate.state(logTail: start, quietFor: 2) == .downloading(doneKB: 0, totalKB: 0))
        let downloading = start + "\n[2026-12-17 10:25:05] Downloading update (111,584 of 231,900 KB)...\n"
        #expect(SteamSelfUpdate.state(logTail: downloading, quietFor: 1) == .downloading(doneKB: 111_584, totalKB: 231_900))
        #expect(SteamSelfUpdate.downloading(doneKB: 111_584, totalKB: 231_900).buttonLabel == "Steam Updating… 48%")
        #expect(SteamSelfUpdate.downloading(doneKB: 111_584, totalKB: 231_900).summary.contains("108 of 226 MB"))
        // A log nobody has written to for five minutes isn't an update in progress (Steam was ended meanwhile).
        #expect(SteamSelfUpdate.state(logTail: downloading, quietFor: 400) == nil)

        let installing = downloading + """
        [2026-12-17 10:30:48] Download complete.
        [2026-12-17 10:30:48] uninstalled manifest found in C:\\Program Files (x86)\\Steam\\package\\steam_client_win32 (1).
        [2026-12-17 10:30:48] Found pending update
        [2026-12-17 10:30:48] Installing update...
        [2026-12-17 10:30:51] Extracting package...
        """
        #expect(SteamSelfUpdate.state(logTail: installing, quietFor: 40) == .installing)

        // The connection dropped: Steam says so in a box, then closes.
        let offline = downloading + """
        [2026-12-17 10:39:07] Error: Download of package (bins_cef_win64) failed after 0 bytes (0 : 0).
        [2026-12-17 10:39:07] Exhausted list of download hosts
        [2026-12-17 10:39:07] Repeatedly failed to download packages, giving up
        [2026-12-17 10:39:07] Error: Steam needs to be online to update. Please confirm your network connection and try again.
        [2026-12-17 10:40:00] Shutdown
        """
        #expect(SteamSelfUpdate.state(logTail: offline, quietFor: 90) == .offline)
        #expect(SteamSelfUpdate.offline.isWorking == false)

        // Done, and an ordinary start: nothing to show.
        let done = installing + """
        [2026-12-17 10:52:38] Update complete, launching Steam...
        [2026-12-17 10:52:38] Shutdown

        [2026-12-17 10:52:39] Startup - updater built Dec 16 2026 08:40:38
        [2026-12-17 10:52:39] Verifying installation...
        [2026-12-17 10:52:39] Verification complete
        """
        #expect(SteamSelfUpdate.state(logTail: done, quietFor: 3) == nil)
        // With Steam open, an update downloaded in the background waits for the next start: not "installing".
        let waiting = done + "\n[2026-12-17 12:01:20] Download complete.\n[2026-12-17 12:01:21] uninstalled manifest found in C:\\x (1).\n"
        #expect(SteamSelfUpdate.state(logTail: waiting, quietFor: 600) == nil)
        // A download that was closed part-way (Alloy quit, Stop) isn't shown as running.
        #expect(SteamSelfUpdate.state(logTail: downloading + "[2026-12-17 10:26:00] Shutdown\n", quietFor: 5) == nil)

        // From the file itself.
        let dir = TempDir()
        let logs = dir.url.appendingPathComponent("Steam/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try downloading.write(to: logs.appendingPathComponent("bootstrap_log.txt"), atomically: true, encoding: .utf8)
        #expect(SteamSelfUpdate.state(steamFolder: dir.url.appendingPathComponent("Steam")) == .downloading(doneKB: 111_584, totalKB: 231_900))
        #expect(SteamSelfUpdate.state(steamFolder: dir.url.appendingPathComponent("Steam"), now: Date().addingTimeInterval(4000)) == nil)
        #expect(SteamSelfUpdate.state(steamFolder: dir.url.appendingPathComponent("None")) == nil)
    }

    /// EA's installer needs Wine Gecko to draw its window. The engine's Wine names the file and pins its checksum.
    @Test func wineGeckoIsReadFromTheEngineForEachSide() throws {
        let dir = TempDir()
        dir.write("engine/wine/bin/wine", Data(), executable: true)
        func appwiz(_ name: String, _ sha: String) -> Data {
            var bytes: [UInt8] = [0x4d, 0x5a, 0, 0]
            for b in name.utf8 { bytes.append(b); bytes.append(0) }
            bytes += [0, 0] + Array(sha.utf8) + [0]
            return Data(bytes)
        }
        let sha32 = String(repeating: "a1", count: 32), sha64 = String(repeating: "b2", count: 32)
        dir.write("engine/wine/lib/wine/i386-windows/appwiz.cpl", appwiz("wine-gecko-2.47.4-x86.msi", sha32))
        dir.write("engine/wine/lib/wine/x86_64-windows/appwiz.cpl", appwiz("wine-gecko-2.47.4-x86_64.msi", sha64))
        let runtime = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("engine/wine/bin/wine"),
                                  root: dir.url.appendingPathComponent("engine/wine"))
        let x86 = try #require(WineGecko.expectation(for: runtime, machine: .x86))
        #expect(x86.version == "2.47.4" && x86.fileName == "wine-gecko-2.47.4-x86.msi" && x86.checksums == [sha32])
        #expect(WineGecko.downloadURL(x86).absoluteString == "https://dl.winehq.org/wine/wine-gecko/2.47.4/wine-gecko-2.47.4-x86.msi")
        let x64 = try #require(WineGecko.expectation(for: runtime, machine: .x64))
        #expect(x64.fileName == "wine-gecko-2.47.4-x86_64.msi" && x64.version == "2.47.4" && x64.checksums == [sha64])
        // Each side has its own place in the environment.
        let prefix = WinePrefix(name: "EA app", path: dir.url.appendingPathComponent("prefix"), runtimeID: runtime.id)
        #expect(!WineGecko.isInstalled(x86, in: prefix, machine: .x86))
        dir.write("prefix/drive_c/windows/syswow64/gecko/2.47.4/wine_gecko/xul.dll", Data())
        #expect(WineGecko.isInstalled(x86, in: prefix, machine: .x86))
        #expect(!WineGecko.isInstalled(x64, in: prefix, machine: .x64))
        #expect(GameStore.ea.installerNeedsWineGecko && !GameStore.steam.installerNeedsWineGecko)
    }
}
