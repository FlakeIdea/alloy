import Foundation
import Testing
@testable import AlloyCore

/// From the reports of 17 and 18 December 2026, all sent from Alloy 3.0.2.
@Suite struct ReportsDec18Tests {
    func steamGame(in dir: TempDir, folder: String = "Bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Deadlock", exe: String = "deadlock.exe") -> Game {
        dir.write("\(folder)/\(exe)", PEFixture.make())
        return Game(name: "Game", folder: dir.url.appendingPathComponent(folder), executableRelativePath: exe)
    }

    // MARK: "Probably needs Steam running"

    /// A game showed its own reason and Alloy still put "Probably needs Steam running" above it, in red.
    @Test func theGamesOwnReasonComesBeforeTheSteamHint() {
        let dir = TempDir()
        let game = steamGame(in: dir)
        let box = #"0024:trace:msgbox:MSGBOX_OnInit L"Graphics card does not meet the minimal specifications requirements.""#
        let found = DiagnosticService.afterRun(game: game, log: box, state: .closed, ranFor: 9, requestedGraphics: .dxmt)
        #expect(found.first?.title == "The game says this Mac's graphics aren't supported" || found.first?.severity == .error)
        let steam = found.first { $0.subject == "steamlibrary" }
        #expect(steam?.title == "May also need Steam running")
        #expect(steam?.severity == .warning)
        #expect(found.first?.subject != "steamlibrary")
    }

    /// Sekiro opened, ran for 38 seconds and crashed on a click in its settings: not a missing Steam.
    @Test func aCrashAfterHalfAMinuteIsNotBlamedOnSteam() {
        let dir = TempDir()
        let game = steamGame(in: dir)
        let crash = "wine: Unhandled page fault on read access to 0000000000000000 at address 00000001419DCA99 (thread 0124), starting debugger..."
        let late = DiagnosticService.afterRun(game: game, log: crash, state: .exited(code: 5), ranFor: 38, requestedGraphics: .dxmt)
        #expect(late.first?.kind == .crash)
        #expect(late.first { $0.subject == "steamlibrary" }?.title == "May also need Steam running")
        // Within seconds a crash is what a Steam game does without Steam, so Steam stays first.
        let early = DiagnosticService.afterRun(game: game, log: crash, state: .exited(code: 5), ranFor: 8, requestedGraphics: .dxmt)
        #expect(early.first?.title == "Probably needs Steam running")
    }

    /// Deadlock started from another app's Steam library: 28 seconds, "CSteam3Client::Shutdown", code 0, and no finding.
    @Test func aSourceGameLeavingAfterHalfAMinuteNamesSteam() {
        let dir = TempDir()
        let game = steamGame(in: dir)
        let log = "Fontconfig warning: x\nCSteam3Client::Shutdown\n[Alloy] Ran for 28 s"
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 0), ranFor: 28, requestedGraphics: .dxmt)
        #expect(found.first?.title == "Probably needs Steam running")
        let played = DiagnosticService.afterRun(game: game, log: "[Alloy] Ran for 28 s", state: .exited(code: 0), ranFor: 28, requestedGraphics: .dxmt)
        #expect(played.allSatisfy { $0.subject != "steamlibrary" })
    }

    /// DOOM from GOG: "[GalaxySteamWrapper] Authentication failed." and a red Steam hint for a game that has no Steam.
    @Test func aGOGCopyIsNotToldToUseSteam() {
        let dir = TempDir()
        let game = steamGame(in: dir, folder: "Games/DOOM", exe: "DOOMx64.exe")
        let log = "[GalaxySteamWrapper] Authentication failed.\n[Alloy] Ran for 32 s"
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 1), ranFor: 32, requestedGraphics: .wined3dOpenGL)
        #expect(found.allSatisfy { $0.subject != "steamlibrary" })
        dir.write("Games/DOOM/goggame-1390579243.info", Data("{}".utf8))
        #expect(SteamLibrary.isGOGCopy(game.executableURL))
        #expect(DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).allSatisfy { $0.subject != "steamlibrary" })
        #expect(!SteamLibrary.isGOGCopy(steamGame(in: dir).executableURL))
    }

    /// Unreal's line when Steam isn't there; RV There Yet ran its menu at 59 to 104 FPS and then went silent.
    @Test func unrealSayingSteamFailedIsAFinding() {
        let found = DiagnosticService.analyze(log: "LogSteamShared: Warning: SteamAPI failed to initialize, conditions not met.\nLogOnline: Warning: STEAM: Steam API failed to initialize!")
        let f = found.first { $0.subject == "store-steam" }
        #expect(f?.title == "The game couldn't reach Steam")
        #expect(f?.detail.contains("carry on") == true)
    }

    // MARK: Unreal Engine's crash file

    /// The Epic Games Launcher writes a crash file for an "ensure" it handled, at every start. Alloy called it what
    /// stopped the program.
    @Test func aHandledEnsureIsNotACrash() throws {
        let dir = TempDir()
        let prefix = WinePrefix(name: "p", path: dir.url.appendingPathComponent("p"))
        func crashFile(_ id: String, type: String, message: String, age: TimeInterval) {
            let path = "p/drive_c/users/crossover/AppData/Local/EpicGamesLauncher/Saved/Crashes/\(id)/CrashContext.runtime-xml"
            dir.write(path, Data("<FGenericCrashContext><RuntimeProperties><CrashType>\(type)</CrashType><ErrorMessage>\(message)</ErrorMessage></RuntimeProperties></FGenericCrashContext>".utf8))
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: dir.url.appendingPathComponent(path).path)
        }
        crashFile("UECC-1", type: "Ensure", message: "Ensure condition failed: bSomething [File:X.cpp] [Line: 1]", age: 5)
        #expect(UnrealCrash.latest(in: prefix, since: Date().addingTimeInterval(-60)) == nil)
        crashFile("UECC-2", type: "Crash", message: "Fatal error!", age: 20)
        #expect(UnrealCrash.latest(in: prefix, since: Date().addingTimeInterval(-60))?.message == "Fatal error!")
    }

    /// STAR WARS Zero Company with Use DirectX 11 on: Unreal said exactly why, and Alloy offered nothing that helps.
    @Test func unrealRefusingDirectX11OffersTheGamesOwnChoice() throws {
        let xml = """
        <FGenericCrashContext><RuntimeProperties><CrashType>Crash</CrashType>
        <ErrorMessage>LowLevelFatalError [File:E:\\build\\WindowsDynamicRHI.cpp] [Line: 899] &#xA;Unable to launch with RHI 'D3D11' since the project is not configured to support it.&#xA;&#xA;</ErrorMessage>
        <CallStack>ntdll 0x00006fffffbd0000 + ea14 &#xA;kernelbase 0x00006fffff370000 + 7705d &#xA;</CallStack>
        </RuntimeProperties></FGenericCrashContext>
        """
        let crash = try #require(UnrealCrash.parse(xml))
        #expect(crash.refusesDirectX11)
        #expect(!crash.message.contains("&#xA;"))
        #expect(crash.stack.count == 2)
        let finding = UnrealCrash.finding(crash, ranDX12OnAlloy: false)
        #expect(finding.title == "This game only runs with DirectX 12")
        #expect(finding.fixes == [.letGameChooseDirectX, .addD3DMetal])
        #expect(!finding.detail.contains("\n"))
    }

    // MARK: A file in the game's folder that stops the game

    static let loaderNote = "[Alloy] " + ModLoaderDLLs.note(gameName: "How to Fish", found: ["winmm.dll"])

    /// Five games in one day stopped at start with a box from a winmm.dll or version.dll that 3.0.2 began loading.
    @Test func aFolderFileThatShowsAnErrorAndEndsTheGameIsNamed() {
        let dir = TempDir()
        let game = makeGame(in: dir)
        let box = #"0160:trace:msgbox:MSGBOX_OnInit L"RegOpenKeyExW failed.\nFunction result: 2\nError code: 0""#
        let log = Self.loaderNote + "\n" + box + "\n[Alloy] Ran for 7 s"
        #expect(ModLoaderDLLs.stoppedTheStart(log: log, ranFor: 7) == ["winmm.dll"])
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 0), ranFor: 7, requestedGraphics: .dxmt)
        #expect(found.first?.subject == "modloader")
        #expect(found.first?.title == "winmm.dll in the game's folder stopped it")
        #expect(found.first?.suggestion.contains(ModLoaderDLLs.settingTitle) == true)
        // The other box of that day.
        let other = Self.loaderNote + "\n" + #"01cc:trace:msgbox:MSGBOX_OnInit L"Failed to open dlllist.txt for reading.\nError code: 2""#
        #expect(ModLoaderDLLs.stoppedTheStart(log: other, ranFor: 18) == ["winmm.dll"])
    }

    /// Returnal and Forza Horizon 5: the box came up while Wine was still loading DLLs, and the start hung there.
    @Test func aBoxUnderTheLoaderLockCountsHoweverLongItTook() {
        let log = Self.loaderNote + "\n" + #"00ec:err:sync:RtlpWaitForCriticalSection section 00006FFFFFC4B440 "/tmp/alloy-build/sources/wine/dlls/ntdll/loader.c: loader_section" wait timed out in thread 00ec, blocked by 00e8, retrying (60 sec)"#
        #expect(ModLoaderDLLs.stoppedTheStart(log: log, ranFor: 400) == ["winmm.dll"])
    }

    /// Mods stay for a game that got as far as its graphics, for one played and quit, and where no such file was loaded.
    @Test func modsStayWhenTheFileIsNotTheCause() {
        let box = #"0024:trace:msgbox:MSGBOX_OnInit L"Graphics card does not meet the minimal specifications requirements.""#
        let drew = Self.loaderNote + "\ninfo:  D3D12CreateDevice: Created a Direct3D 12 device\n" + box
        #expect(ModLoaderDLLs.stoppedTheStart(log: drew, ranFor: 9).isEmpty)
        #expect(ModLoaderDLLs.stoppedTheStart(log: Self.loaderNote + "\n[Alloy] Ran for 12 s", ranFor: 12).isEmpty)
        #expect(ModLoaderDLLs.stoppedTheStart(log: Self.loaderNote + "\n" + box, ranFor: 300).isEmpty)
        #expect(ModLoaderDLLs.stoppedTheStart(log: box, ranFor: 9).isEmpty)
        #expect(ModLoaderDLLs.loaded(in: "[Alloy] " + ModLoaderDLLs.note(gameName: "G", found: ["version.dll", "winmm.dll"])) == ["version.dll", "winmm.dll"])
    }

    /// The switch is saved with the game, is on for every game saved before it existed, and off means not loaded.
    @Test func theSwitchIsSavedAndOldGamesKeepLoadingMods() throws {
        let dir = TempDir()
        var game = makeGame(in: dir)
        #expect(game.loadsFolderModFiles)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(game)) as! [String: Any]
        json.removeValue(forKey: "loadsFolderModFiles")
        let old = try JSONDecoder().decode(Game.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.loadsFolderModFiles)
        game.loadsFolderModFiles = false
        #expect(try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(game)).loadsFolderModFiles == false)
        #expect(ModLoaderDLLs.skippedNote(gameName: "G", found: ["winmm.dll"]).contains("not loaded"))
        #expect(!ModLoaderDLLs.skippedNote(gameName: "G", found: ["winmm.dll"]).contains(ModLoaderDLLs.loadedMarker))
    }

    // MARK: Steam stuck after "Update complete, launching Steam"

    /// The report behind a Reddit chat: Steam's first update ended, one Wine line, then 0.1 GB and no processor use
    /// for minutes, and Findings said nothing.
    @Test func aProgramStoppedInsideWineIsAFindingWithAWayOut() {
        let log = """
        [2026-12-18 00:11:45] Downloading update (4,570 of 256,681 KB)...
        00d0:err:virtual:virtual_setup_exception nested exception on signal stack addr 0x2087069f9 stack 0x7ffcdd00
        """
        let f = DiagnosticService.analyze(log: log).first { $0.subject == "nested-exception" }
        #expect(f?.severity == .error)
        #expect(f?.fixes == [.stopEnvironment])
        #expect(f?.suggestion.contains("start it again") == true)
    }

    /// That report's paths named the player's external drive, which was named after them.
    @Test func aDrivesNameIsRemoved() {
        let out = LogRedactor.redact(#"""
        [Alloy] Starting wine "/Volumes/Sams_T7/Alloy/Prefixes/steam-1/drive_c/Program Files (x86)/Steam/steam.exe"
        Fontconfig warning: "Z:\Volumes\Sam's Drive\Games\x.conf"
        - Path: /Volumes/Sams T7/Alloy
        see ~/Library/Volumes.txt and C:\Program Files\Volumes\x
        """#, homePath: "/Users/sam", account: nil, computerNames: [])
        #expect(!out.contains("Sams") && !out.contains("Sam's"))
        #expect(out.contains(#""/Volumes/<drive>/Alloy/Prefixes/steam-1/drive_c/Program Files (x86)/Steam/steam.exe""#))
        #expect(out.contains(#"Z:\Volumes\<drive>\Games\x.conf"#))
        #expect(out.contains("- Path: /Volumes/<drive>/Alloy"))
        #expect(out.contains("~/Library/Volumes.txt"))
    }

    // MARK: A game started on a Wine that was already on the Mac

    /// A 2005 game ran on Homebrew's Wine 7.7 because Alloy's engine wasn't installed; nothing said so.
    @Test func aGameOnSomeoneElsesWineIsToldSoAndAskedForTheEngineOnce() {
        let dir = TempDir()
        let homebrew = WineRuntime(kind: .homebrew, wineBinary: URL(fileURLWithPath: "/usr/local/bin/wine64"), root: URL(fileURLWithPath: "/usr/local"), version: "wine-7.7")
        #expect(ForeignWine.isOne(homebrew))
        #expect(ForeignWine.isOldFor32Bit(homebrew))
        // Alloy's own engine, and a Wine folder the person added themselves, are of the kind "custom".
        let own = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("wine/bin/wine"), root: dir.url.appendingPathComponent("wine"), version: "wine-11.0")
        #expect(!ForeignWine.isOne(own))
        let f = DiagnosticService.preflight(game: makeGame(in: dir), runtime: homebrew, prefix: nil).first { $0.subject == "foreignwine" }
        #expect(f?.fixes == [.openSetup])
        #expect(f?.detail.contains("/usr/local/bin/wine64") == true)
        #expect(f?.detail.contains("32-bit") == true)
        #expect(DiagnosticService.preflight(game: makeGame(in: dir), runtime: own, prefix: nil).allSatisfy { $0.subject != "foreignwine" })
        #expect(ForeignWine.asksForEngineFirst(runtime: homebrew, hasAlloyEngine: false, alreadyAsked: false))
        #expect(!ForeignWine.asksForEngineFirst(runtime: homebrew, hasAlloyEngine: false, alreadyAsked: true))
        #expect(!ForeignWine.asksForEngineFirst(runtime: homebrew, hasAlloyEngine: true, alreadyAsked: false))
    }

    // MARK: DirectX 12 games left on OpenGL

    /// Returnal's program is packed, so no file named Direct3D and it was given OpenGL. An Unreal game always has it.
    @Test func anUnrealGameWithNoDirectXInItsFilesStillCountsAsDirectX() {
        let dir = TempDir()
        dir.write("Returnal/Engine/Binaries/x.txt", Data())
        dir.write("Returnal/Returnal.exe", PEFixture.make())
        dir.write("Returnal/Returnal/Binaries/Win64/Returnal-Win64-Shipping.exe", PEFixture.make())
        let game = Game(name: "Returnal", folder: dir.url.appendingPathComponent("Returnal"), executableRelativePath: "Returnal.exe")
        let traits = GameTraits.inspect(game)
        #expect(traits.isUnreal)
        #expect(traits.usage.contains(.d3d12) && traits.usage.contains(.d3d11))
        // A game that isn't Unreal and names no Direct3D stays unknown.
        #expect(GameTraits.inspect(makeGame(in: dir)).usage.isEmpty)
    }

    @Test func aDirectX12GameThatEndsInCompatibilityModeIsToldWhy() {
        let unreal = GameTraits(usage: [.d3d11, .d3d12], machine: .x64, isUnreal: true)
        let f = DiagnosticService.compatibilityModeMisfit(traits: unreal, backend: .wined3dOpenGL, state: .exited(code: 3), ranFor: 24)
        #expect(f?.fixes == [.leaveCompatibilityMode, .addD3DMetal])
        #expect(f?.title == "This game is in Compatibility mode, which has no DirectX 12")
        let only12 = GameTraits(usage: [.d3d12], machine: .x64)
        #expect(DiagnosticService.compatibilityModeMisfit(traits: only12, backend: .wined3dOpenGL, state: .closed, ranFor: 53)?.title
                == "This game needs DirectX 12, which Compatibility mode doesn't have")
        // Not on Alloy's engine, not for a DirectX 9 game, not after a long session, not while it runs.
        #expect(DiagnosticService.compatibilityModeMisfit(traits: unreal, backend: .dxmt, state: .exited(code: 3), ranFor: 24) == nil)
        #expect(DiagnosticService.compatibilityModeMisfit(traits: GameTraits(usage: [.d3d9], machine: .x86), backend: .wined3dOpenGL, state: .exited(code: 3), ranFor: 24) == nil)
        #expect(DiagnosticService.compatibilityModeMisfit(traits: unreal, backend: .wined3dOpenGL, state: .exited(code: 0), ranFor: 900) == nil)
        // Try Compatibility Mode is no longer offered to a game that only has DirectX 12.
        var game = Game(name: "G", folder: URL(fileURLWithPath: "/g"), executableRelativePath: "g.exe")
        game.graphics.backend = .dxmt
        #expect(!DiagnosticFix.compatibilityMode.applies(to: game, capabilities: nil, traits: only12, visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: false))
        #expect(DiagnosticFix.compatibilityMode.applies(to: game, capabilities: nil, traits: GameTraits(usage: [.d3d9], machine: .x86), visualCppInstalled: true, dotNetInstalled: true, hasD3DMetal: false))
        #expect(DiagnosticFix.leaveCompatibilityMode.apply(to: &game) || game.graphics.backend == .dxmt)
    }

    /// A report came in as "Game": Elden Ring, added when Alloy still named a game after the folder its program is in.
    @Test func anEntryNamedAfterAProgramFolderGetsTheGamesName() {
        let folder = URL(fileURLWithPath: "/Volumes/T7/games/Elden Ring/Game")
        var game = Game(name: "Game", folder: folder, executableRelativePath: "eldenring.exe")
        #expect(GameNaming.betterName(for: game) == "Elden Ring")
        game.name = "My Elden Ring"
        #expect(GameNaming.betterName(for: game) == nil)
        // Nothing better to find: a program straight in a shared folder keeps what it has.
        #expect(GameNaming.betterName(for: Game(name: "x64", folder: URL(fileURLWithPath: "/Volumes/T7/x64"), executableRelativePath: "x64.exe")) == nil)
    }

    /// Bad Company 2 stopped on an illegal instruction with AVX already on, and was told to turn on AVX.
    @Test func turnOnAVXIsNotAdvisedWhenItIsOn() {
        let dir = TempDir()
        var game = makeGame(in: dir)
        let log = "wine: Unhandled illegal instruction at address 01DEA6A0 (thread 0124), starting debugger..."
        game.graphics.advertiseAVX = true
        let on = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 1), ranFor: 7, requestedGraphics: .wined3dVulkan)
            .first { $0.subject == "illegal-instruction" }
        #expect(on?.suggestion.contains("Turn on AVX") == false)
        #expect(on?.detail.contains("already on") == true)
        #expect(on?.fixes.isEmpty == true)
        game.graphics.advertiseAVX = false
        let off = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 1), ranFor: 7, requestedGraphics: .wined3dVulkan)
            .first { $0.subject == "illegal-instruction" }
        #expect(off?.fixes == [.advertiseAVX])
    }

    /// DOOM (2016) from GOG, added before 3.0.2: still on DOOMx64.exe, the OpenGL program, closing with code 1.
    @Test func anEntryOnTheOpenGLProgramIsOfferedTheVulkanOne() {
        let dir = TempDir()
        dir.write("DOOM/DOOMx64.exe", PEFixture.make())
        dir.write("DOOM/DOOMx64vk.exe", PEFixture.make())
        var game = Game(name: "DOOM", folder: dir.url.appendingPathComponent("DOOM"), executableRelativePath: "DOOMx64.exe")
        #expect(GameLauncherStub.realProgram(for: game) == "DOOMx64vk.exe")
        let finding = DiagnosticService.preflight(game: game, runtime: nil, prefix: nil).first { $0.subject == "launcher" }
        #expect(finding?.title == "DOOM has a Vulkan version")
        #expect(finding?.fixes == [.startGameProgram])
        #expect(DiagnosticFix.startGameProgram.apply(to: &game))
        #expect(game.executableRelativePath == "DOOMx64vk.exe")
        // Already on the Vulkan program: nothing more to offer.
        #expect(GameLauncherStub.realProgram(for: game) == nil)
    }

    /// Epic's self-update: "RegisterProductID returned 1603" among "no .NET" lines, then nothing came back.
    @Test func anInstallerStepThatFailsWithoutDotNetOffersIt() {
        let dir = TempDir()
        let game = makeGame(in: dir)
        let log = """
        064c:err:mscoree:CLRRuntimeInfo_GetRuntimeDirectory error reading registry key for installroot
        0624:err:msi:ITERATE_Actions Execution halted, action L"InstallFinalize" returned 1603
        """
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 0), ranFor: 39, requestedGraphics: .dxmt)
        #expect(found.first?.subject == "installer-dotnet")
        #expect(found.first?.fixes == [.installDotNet])
        let plain = DiagnosticService.afterRun(game: game, log: "0624:err:msi:ITERATE_Actions Execution halted, action L\"InstallFinalize\" returned 1603",
                                               state: .exited(code: 0), ranFor: 39, requestedGraphics: .dxmt)
        #expect(!plain.contains { $0.subject == "installer-dotnet" })
    }

    /// Gears 5: only the starter's name tells the game is behind Easy Anti-Cheat.
    @Test func anEasyAntiCheatStarterIsNamed() {
        let log = "sandbox_extension_issue_file_to_process failed for /var/folders/x/T//winetemp-1/Gears5_EAC.exe.app: 1 (Operation not permitted)"
        let found = DiagnosticService.analyze(log: log, exitState: nil, requestedGraphics: .d3dMetal)
        #expect(found.contains { $0.title == "Anti-cheat detected: Easy Anti-Cheat" && $0.detail.contains("Gears5_EAC.exe") })
    }

    /// RuneScape: Dragonwilds: the crash was in the attached Unreal log and nowhere under Findings.
    @Test func aCrashInTheGamesOwnLogBecomesAFinding() {
        let lines = [
            "[2026.12.17-15.55.57:097][  3]LogSentrySdk: Error: Fatal error!",
            "[2026.12.17-15.55.57:098][  3]LogSentrySdk: Error: Unhandled Exception: EXCEPTION_ACCESS_VIOLATION reading address 0x0000000000000018",
            "[2026.12.17-15.55.57:098][  3]LogSentrySdk: Error: ",
            "[2026.12.17-15.55.57:098][  3]LogSentrySdk: Error: [Callstack] 0x00000001432d7381 RSDragonwilds-Win64-Shipping.exe!UnknownFunction []",
        ]
        let finding = DiagnosticReport.crashInGameLog(lines, gameName: "Dragonwilds")
        #expect(finding?.detail.contains("Unhandled Exception: EXCEPTION_ACCESS_VIOLATION reading address 0x0000000000000018") == true)
        #expect(finding?.detail.contains("inside RSDragonwilds-Win64-Shipping.exe.") == true)
        let engine = DiagnosticReport.crashInGameLog(["Unhandled Exception: EXCEPTION_ACCESS_VIOLATION", "[Callstack] 0x0000000180012345 d3d12.dll!UnknownFunction []"], gameName: "G")
        #expect(engine?.detail.contains("part of the graphics engine") == true)
        #expect(DiagnosticReport.crashInGameLog(["LogInit: Display: Game started"], gameName: "G") == nil)
    }

    /// Resident Evil Requiem: its crash reporter's .NET stack trace took most of the report's log lines.
    @Test func anEventLogStackTraceKeepsItsFirstFrames() {
        var lines = ["0198:err:eventlog:ReportEventW L\"Exception Info: System.InvalidOperationException: Category does not exist.\\r\\n\""]
        for n in 0..<20 { lines.append("0198:err:eventlog:ReportEventW L\"   at System.Diagnostics.Frame\(Character(UnicodeScalar(65 + n)!))()\\r\\n\"") }
        lines.append("the game's last line")
        let out = DiagnosticReport.withoutRepeats(lines)
        #expect(out.filter { $0.contains("   at System") }.count == DiagnosticReport.stackFramesKept)
        #expect(out.contains { $0.contains("17 repeated lines left out") })
        #expect(out.last == "the game's last line")
    }

    /// Deadlock with Upscaling at 3×: a 5184×3351 picture on a 3456×2234 display.
    @Test func aPictureLargerThanTheDisplayIsPointedOut() {
        let dir = TempDir()
        var game = makeGame(in: dir)
        game.graphics.metalFXSpatialFactor = 3
        let log = "[Alloy] Frame generation: on for a 5184x3351 picture (display 120 Hz, game presents with presentDrawable:)"
        let found = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 0), ranFor: 300, requestedGraphics: .dxmt,
                                               displayPixels: (3456, 2234))
        let big = found.first { $0.subject == "upscaling-oversized" }
        #expect(big?.detail.contains("5184×3351") == true)
        #expect(big?.suggestion.contains("Choose 2×") == true)
        // The same factor filling the display exactly, and no factor at all: nothing to say.
        let fits = DiagnosticService.afterRun(game: game, log: "[Alloy] Frame generation: on for a 3456x2234 picture", state: .exited(code: 0),
                                              ranFor: 300, requestedGraphics: .dxmt, displayPixels: (3456, 2234))
        #expect(!fits.contains { $0.subject == "upscaling-oversized" })
        game.graphics.metalFXSpatialFactor = nil
        let off = DiagnosticService.afterRun(game: game, log: log, state: .exited(code: 0), ranFor: 300, requestedGraphics: .dxmt, displayPixels: (3456, 2234))
        #expect(!off.contains { $0.subject == "upscaling-oversized" })
    }
}
