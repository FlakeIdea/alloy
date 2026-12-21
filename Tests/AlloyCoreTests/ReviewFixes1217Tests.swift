import Foundation
import Testing
@testable import AlloyCore

/// Fixes for the review findings still in the code on 17 Dec (prompts, settings, the editor, the library file).
@Suite struct ReviewFixes1217Tests {
    private struct Question: Identifiable, Equatable { let id: String }

    /// Play's question goes in front of the one on screen; behind it, the click looked as if it did nothing.
    @Test func aQuestionPlayWaitsOnGoesInFront() {
        let waiting = [Question(id: "feedback"), Question(id: "engines")]
        #expect(PromptQueue.adding(Question(id: "directx12"), inFront: true, to: waiting).map(\.id) == ["directx12", "feedback", "engines"])
        // Already waiting further back: moved to the front, not added twice.
        #expect(PromptQueue.adding(Question(id: "engines"), inFront: true, to: waiting).map(\.id) == ["engines", "feedback"])
        // Any other question waits its turn, and isn't added twice either.
        #expect(PromptQueue.adding(Question(id: "crashing"), inFront: false, to: waiting).map(\.id) == ["feedback", "engines", "crashing"])
        #expect(PromptQueue.adding(Question(id: "feedback"), inFront: false, to: waiting) == waiting)
        #expect(PromptQueue.adding(Question(id: "directx12"), inFront: true, to: []).map(\.id) == ["directx12"])
    }

    /// Settings with every field changed from the defaults.
    private func everySettingChanged() -> AppSettings {
        var s = AppSettings(supportDirectory: URL(fileURLWithPath: "/tmp/alloy-settings-test"))
        s.defaultRuntimeID = "engine-2"
        s.libraryLocation = URL(fileURLWithPath: "/tmp/elsewhere/library.json")
        s.prefixStorageLocation = URL(fileURLWithPath: "/tmp/elsewhere")
        s.logLevel = .verbose
        s.customRuntimeRoots = [URL(fileURLWithPath: "/tmp/wine")]
        s.dxvkLocation = URL(fileURLWithPath: "/tmp/dxvk")
        s.autoInstallComponents = false
        s.componentsURLOverride = URL(string: "http://127.0.0.1:8765/components.json")
        s.acceptedTermsVersion = 6
        s.sendAdvancedDiagnostics = true
        s.thankedForVersion = "3.0.2"
        s.metricsShortcut = false
        s.checkForUpdates = false
        s.installUpdatesAutomatically = false
        s.steamInBackground = false
        s.shortcutBadge = false
        s.shortcutBadgeByGame = ["A": true]
        s.rayTracingOverlay = false
        s.keepMouseInGame = false
        s.backupSaves = false
        s.askHowGamesRan = false
        s.sendDiagnosticsWhenGamesRunBadly = false
        s.findArtworkOnline = false
        s.countActiveUse = false
        s.keptEngines = ["engine-1"]
        s.steamOverlay = true
        return s
    }

    /// The Settings page's draft: what the person didn't edit follows changes made elsewhere, what they edited stays.
    @Test func unEditedSettingsFollowTheLiveOnes() {
        let base = AppSettings(supportDirectory: URL(fileURLWithPath: "/tmp/alloy-settings-test"))
        let live = everySettingChanged()
        // The helper above really changes every stored field, so a field added later can't be left out unnoticed.
        let before = Mirror(reflecting: base).children.map { "\($0.value)" }
        let after = Mirror(reflecting: live).children.map { "\($0.value)" }
        #expect(before.count == after.count)
        for (index, child) in Mirror(reflecting: base).children.enumerated() {
            #expect(before[index] != after[index], "\(child.label ?? "?") isn't changed by everySettingChanged()")
        }
        // Nothing edited on the page: the draft becomes the live settings, so Save stays off and saves nothing old.
        #expect(base.following(live, from: base) == live)

        // Setup turned auto-install off and an engine was kept, while the page had Log detail edited.
        var draft = base
        draft.logLevel = .verbose
        var elsewhere = base
        elsewhere.autoInstallComponents = false
        elsewhere.keptEngines = ["engine-1"]
        let merged = draft.following(elsewhere, from: base)
        #expect(merged.logLevel == .verbose)
        #expect(!merged.autoInstallComponents)
        #expect(merged.keptEngines == ["engine-1"])
        #expect(merged != elsewhere)   // the page's own edit is still unsaved

        // The same field changed in both places: the edit made on the page wins.
        var both = base
        both.logLevel = .verbose
        var other = base
        other.logLevel = .errors
        #expect(both.following(other, from: base).logLevel == .verbose)
        // Nothing changed elsewhere: the draft is left as it is.
        #expect(draft.following(base, from: base) == draft)
    }

    /// "Raise to 8 GB" gives 8 GB: not the step after whatever the game was set to in the meantime.
    @Test func raisingVideoMemoryAppliesWhatTheButtonSaid() {
        // Still on Automatic, or on a smaller size: the size the button named.
        #expect(VideoMemory.raiseTarget(promised: 8192, chosen: nil) == 8192)
        #expect(VideoMemory.raiseTarget(promised: 8192, chosen: 6144) == 8192)
        // Raised on the game's page since the prompt was made: nothing more (it used to go one step above).
        #expect(VideoMemory.raiseTarget(promised: 8192, chosen: 8192) == nil)
        #expect(VideoMemory.raiseTarget(promised: 8192, chosen: 12288) == nil)
    }

    /// The game editor's draft keeps what was typed when a control outside it saves a graphics setting.
    @Test func theEditorsDraftKeepsUnsavedEditsWhenTheGameIsSavedElsewhere() {
        let base = Game(name: "Game", folder: URL(fileURLWithPath: "/tmp/game"), executableRelativePath: "Game.exe")
        // Typed in the editor, not saved yet.
        var draft = base
        draft.name = "My Game"
        draft.environment["DXVK_HUD"] = "fps"
        draft.arguments = ["-windowed"]
        draft.graphics.preset = .highFPS
        // Meanwhile Video memory and Frame Generation, above the editor, saved straight away; so did a run.
        var saved = base
        saved.graphics.videoMemoryMB = 8192
        saved.graphics.generatedFrames = true
        saved.lastPlayed = Date(timeIntervalSince1970: 1_800_000_000)
        let merged = draft.following(saved, from: base)
        #expect(merged.name == "My Game")
        #expect(merged.environment == ["DXVK_HUD": "fps"])
        #expect(merged.arguments == ["-windowed"])
        #expect(merged.graphics.preset == .highFPS)
        #expect(merged.graphics.videoMemoryMB == 8192)
        #expect(merged.graphics.generatedFrames)
        #expect(merged.lastPlayed == saved.lastPlayed)
        // Nothing edited: the draft is the saved game. Nothing saved elsewhere: the draft is left alone.
        #expect(base.following(saved, from: base) == saved)
        #expect(draft.following(base, from: base) == draft)
        // The same setting changed in both places: the edit in the editor stays until it is saved or reverted.
        var other = base
        other.graphics.preset = .highQuality
        #expect(draft.following(other, from: base).graphics.preset == .highFPS)

        // Every graphics field follows when it wasn't edited.
        let plain = GraphicsConfiguration()
        let changed = GraphicsConfiguration(backend: .dxmt, preset: .custom, targetFPS: 120, metalHUD: true, syncMode: .esync,
                                            advertiseAVX: false, frameRateCap: .fixed(40), shaderCachePath: "/tmp/cache",
                                            forceDX11: true, dlss: true, metalFXSpatialFactor: 2, frameQueue: .game,
                                            generatedFrames: true, metalFXFrameGeneration: true, generatedFramesLowDelay: true,
                                            videoMemoryMB: 4096, keepMemoryMB: 1024, frameGenerator: FrameGenerator.allCases.last,
                                            shaderModel: .older, fullResolution: true, graphicsCard: .apple)
        let before = Mirror(reflecting: plain).children.map { "\($0.value)" }
        let after = Mirror(reflecting: changed).children.map { "\($0.value)" }
        for (index, child) in Mirror(reflecting: plain).children.enumerated() {
            #expect(before[index] != after[index], "\(child.label ?? "?") isn't changed in this test")
        }
        #expect(plain.following(changed, from: plain) == changed)
        #expect(changed.following(plain, from: plain) == changed)
    }

    /// Play asks whether a game's folder still has to be counted, and counts it off the main thread when it does.
    @Test func aGamesFolderIsCountedOnlyOnce() {
        let dir = TempDir()
        var game = makeGame(in: dir)
        #expect(VideoMemory.needsMeasuring(game))
        #expect(!VideoMemory.isLargeGame(game))
        #expect(!VideoMemory.needsMeasuring(game))
        // Never counted: an app, a store's own program, and a game that starts through a store's address.
        let other = TempDir()
        game = makeGame(in: other)
        game.isApp = true
        #expect(!VideoMemory.needsMeasuring(game))
        game.isApp = false
        game.arguments = ["steam://rungameid/990080"]
        #expect(!VideoMemory.needsMeasuring(game))
        #expect(!VideoMemory.needsMeasuring(makeGame(in: TempDir(), exe: "steam.exe")))
    }

    /// "Delete X's environment too?" answered later: an environment a library entry uses again is not deleted.
    @Test func anEnvironmentInUseAgainIsNotDeleted() {
        let environment = UUID(), another = UUID()
        func game(_ name: String, in prefix: UUID?) -> Game {
            Game(name: name, folder: URL(fileURLWithPath: "/tmp/\(name)"), executableRelativePath: "\(name).exe", prefixID: prefix)
        }
        // Steam was removed, and nothing else ran in its environment: it can go.
        #expect(EnvironmentQuestion.users(of: environment, among: [game("Other", in: another), game("Loose", in: nil)]).isEmpty)
        // Steam was installed again into the same environment, with a game: the old question must not delete it.
        let again = [game("Steam", in: environment), game("Portal", in: environment), game("Other", in: another)]
        #expect(EnvironmentQuestion.users(of: environment, among: again).map(\.name) == ["Steam", "Portal"])
        // A question without an environment has nothing to delete, whatever the library holds.
        #expect(EnvironmentQuestion.users(of: nil, among: again).isEmpty)
    }

    /// A library file that can't be read is reported, with the copy kept of it; a missing or good one is not.
    @Test func aDamagedLibraryFileIsReportedWithItsCopy() throws {
        let dir = TempDir()
        let file = dir.write("library.json", Data("{\"version\":1,\"games\":[{\"id\":".utf8))
        let library = GameLibrary(fileURL: file)
        #expect(library.games.isEmpty)
        let copy = try #require(library.damage?.copy)
        #expect(copy.lastPathComponent.hasPrefix("library.json.corrupt-"))
        #expect(try Data(contentsOf: copy) == Data(contentsOf: file))
        let message = try #require(library.damage?.message)
        #expect(message.contains(copy.lastPathComponent))
        #expect(message.contains("still on this Mac"))
        #expect(!message.contains(dir.url.path))   // the file's name, not where the person's folders are

        // The same damaged file read again: the same copy is named, not a second one.
        #expect(GameLibrary(fileURL: file).damage?.copy?.lastPathComponent == copy.lastPathComponent)

        // A change still saves (the damaged file is safe in its copy), and the copy stays as it was.
        try library.add(makeGame(in: dir))
        #expect(try String(contentsOf: copy, encoding: .utf8).hasPrefix("{\"version\":1,\"games\":[{\"id\":"))
        let reloaded = GameLibrary(fileURL: file)
        #expect(reloaded.games.count == 1 && reloaded.damage == nil)

        // Once the person has answered, the file is readable again, so the next launch doesn't report it again.
        let seen = TempDir()
        let damaged = seen.write("library.json", Data("not json".utf8))
        let answered = GameLibrary(fileURL: damaged)
        #expect(answered.damage != nil)
        try answered.acknowledgeDamage()
        #expect(answered.damage == nil)
        #expect(GameLibrary(fileURL: damaged).damage == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: seen.url.path).contains { $0.contains(".corrupt-") })

        // No file yet (a first start), or a good one: nothing to report.
        let fresh = TempDir()
        #expect(GameLibrary(fileURL: fresh.url.appendingPathComponent("library.json")).damage == nil)
        #expect(JSONFileStore<[String]>(fileURL: fresh.write("list.json", Data("[\"a\"]".utf8))).loadNotingDamage(default: []).damage == nil)
    }

    /// When no copy of the damaged file could be made, it is not written over.
    @Test func aDamagedLibraryFileIsNotOverwrittenWithoutACopy() throws {
        let dir = TempDir()
        let file = dir.write("library.json", Data("{broken".utf8))
        // The folder can't take new files while the library is read, so the copy fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.url.path)
        let library = GameLibrary(fileURL: file)
        #expect(library.damage != nil && library.damage?.copy == nil)
        #expect(library.damage?.message.contains("couldn't keep a copy") == true)
        #expect(throws: (any Error).self) { try library.add(Game(name: "G", folder: dir.url, executableRelativePath: "g.exe")) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{broken")
        // Once the folder can be written again, the copy is made first, then the change is saved.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.url.path)
        try library.add(Game(name: "H", folder: dir.url, executableRelativePath: "h.exe"))
        let copy = try #require(library.damage?.copy)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "{broken")
        #expect(GameLibrary(fileURL: file).damage == nil)
    }

    /// D3DMetal with the DLSS switch on: the Frame Generation row only says the game's DLSS Frame Generation makes
    /// the pictures when the game's files have it, and otherwise that nothing adds them in this setup.
    @Test func frameGenerationRowIsTruthfulOnD3DMetalWithDLSS() {
        var caps = BackendCapabilities(graphics: [:], syncModes: [.default], supportsMetalHUD: true,
                                       supportsAVXAdvertisement: false, notes: [])
        caps.metalFXUpscaling = [.d3dMetal]
        caps.metalFXFrameGeneration = [.d3dMetal]
        var graphics = GraphicsConfiguration(backend: .d3dMetal, dlss: true, generatedFrames: true)
        let withFrames = GameTraits(usage: [.d3d12], machine: .x64, dlss: [.upscaling, .frameGeneration])
        let upscalingOnly = GameTraits(usage: [.d3d12], machine: .x64, dlss: [.upscaling])
        let noDLSS = GameTraits(usage: [.d3d11], machine: .x64)
        let streamline = GameTraits(usage: [.d3d12], machine: .x64, dlss: [.upscaling, .frameGeneration, .streamline])
        // Alloy's own generator stays out in all of these (nothing is injected)...
        #expect(!AlloyFrameGeneration.isActive(graphics, capabilities: caps))
        // ...and only the game with DLSS Frame Generation in its files is said to make the pictures itself.
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: withFrames) == .gameHasIt)
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: upscalingOnly) == .gameHasNone)
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: noDLSS) == .gameHasNone)
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: streamline) == .gameHasNone)
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: nil) == .gameHasNone)

        let has = FrameGenerationChoice.smooth.explanation(usesGameData: false, dlssFramesActive: true)
        #expect(has.summary.hasPrefix("Off for now") && has.summary.contains("DLSS Frame Generation"))
        let none = FrameGenerationChoice.smooth.explanation(usesGameData: false, dlssFramesActive: false, unavailableWithDLSS: true)
        #expect(none.summary.hasPrefix("Not adding pictures"))
        #expect(none.summary.contains("turn DLSS off"))
        #expect(!none.summary.contains("already adding") && !none.hasMore)
        // Off is described as before, whatever the setup.
        #expect(FrameGenerationChoice.off.explanation(usesGameData: false, dlssFramesActive: false, unavailableWithDLSS: true)
                == FrameGenerationChoice.off.explanation(usesGameData: false, dlssFramesActive: false))

        // Where Alloy's generator does run, nothing is "left to DLSS": DLSS off, DirectX 11 forced elsewhere, an
        // engine without D3DMetal's frame interpolation, and the setting off.
        graphics.dlss = false
        #expect(AlloyFrameGeneration.isActive(graphics, capabilities: caps))
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: noDLSS) == nil)
        graphics.dlss = true
        var older = caps
        older.metalFXFrameGeneration = []
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: older, traits: noDLSS) == nil)
        graphics.generatedFrames = false
        #expect(FrameGenerationChoice.leftToDLSS(graphics, capabilities: caps, traits: withFrames) == nil)
    }

    /// An engine with DXMT and, when `dxmtD3D12`, DXMT's own d3d12.dll (as in `DXMTD3D12Tests`).
    private func engine(in dir: TempDir, dxmtD3D12: Bool) -> WineRuntime {
        let lib = "Wine Devel.app/Contents/Resources/wine/lib/wine/"
        dir.write(lib + "x86_64-windows/winemetal.dll", Data())
        dir.write(lib + "x86_64-unix/winemetal.so", Data())
        dir.write(lib + "x86_64-windows/d3d12.dll", Data((dxmtD3D12 ? "MZ\0KERNEL32.dll\0winemetal.dll\0" : "MZ\0KERNEL32.dll\0").utf8))
        return makeFakeRuntime(in: dir)
    }

    /// A DirectX 12 game in Compatibility mode on the new engine is offered turning it off, not D3DMetal: on macOS 15
    /// and later, where the engine's DirectX 12 runs.
    @Test func compatibilityModeIsOfferedOffBeforeD3DMetal() {
        let newDir = TempDir(), oldDir = TempDir()
        let new = engine(in: newDir, dxmtD3D12: true), old = engine(in: oldDir, dxmtD3D12: false)
        let macOS15 = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        let macOS14 = OperatingSystemVersion(majorVersion: 14, minorVersion: 7, patchVersion: 0)
        let compatibility = GraphicsBackendKind.wined3dOpenGL
        #expect(compatibility.compatibilityModeHidesDirectX12(on: new, system: macOS15))
        // macOS 14: the engine has no DirectX 12 there, so the D3DMetal advice stays.
        #expect(!compatibility.compatibilityModeHidesDirectX12(on: new, system: macOS14))
        // The engine before Alloy's own DirectX 12, and no engine at all: D3DMetal as before.
        #expect(!compatibility.compatibilityModeHidesDirectX12(on: old, system: macOS15))
        #expect(!compatibility.compatibilityModeHidesDirectX12(on: nil, system: macOS15))
        // Only Compatibility mode: other paths without DirectX 12 are not "Compatibility mode is on".
        #expect(!GraphicsBackendKind.dxvk.compatibilityModeHidesDirectX12(on: new, system: macOS15))
        #expect(!GraphicsBackendKind.dxmt.compatibilityModeHidesDirectX12(on: new, system: macOS15))
    }

    /// A built-in store's installer keeps its output in the Logs folder, and a failed install says where.
    @Test func storeInstallsKeepALog() throws {
        let dir = TempDir()
        let launcher = GameLauncher(logsDirectory: dir.url.appendingPathComponent("Logs"))
        let prefix = WinePrefix(name: "Epic Games", path: dir.url.appendingPathComponent("prefix"))
        let logs = StoreInstaller.Logs(store: .epic, prefix: prefix, launcher: launcher, date: Date(timeIntervalSince1970: 1_800_000_000))
        // Named like Add Another Store's logs, in the same folder as the games' logs.
        #expect(logs.installer.deletingLastPathComponent().standardizedFileURL.path == launcher.logsDirectory.standardizedFileURL.path)
        #expect(logs.installer.lastPathComponent.hasPrefix(PrefixManager.slug("setup-\(GameStore.epic.displayName)") + "-"))
        #expect(logs.environment.lastPathComponent.hasPrefix(PrefixManager.slug("prefix-Epic Games") + "-"))
        #expect(logs.installer.pathExtension == "log" && logs.installer != logs.environment)
        // Nothing ran (the download failed): nothing to point at.
        #expect(logs.written() == nil && logs.failureNote() == "")

        // The installer ran and its session wrote the log (`LauncherTests` covers the writing and the redaction;
        // no program is started here, since the timing tests of other suites run beside this one).
        dir.write("Logs/" + logs.installer.lastPathComponent, Data("[Alloy] Starting wine EpicInstaller.msi\n".utf8))
        #expect(logs.written() == logs.installer)
        let note = logs.failureNote()
        #expect(note.contains(logs.installer.lastPathComponent) && note.contains("Open Logs Folder"))
        #expect(!note.contains(dir.url.path))

        // Only the environment's setup got to run: that log is the one named.
        let early = StoreInstaller.Logs(store: .gog, prefix: prefix, launcher: launcher, date: Date(timeIntervalSince1970: 1_800_000_100))
        dir.write("Logs/" + early.environment.lastPathComponent, Data("wineboot".utf8))
        #expect(early.written() == early.environment)
    }

    /// Wine's "Wine Mono is not installed" becomes a finding with Install .NET, which puts Wine Mono in the
    /// game's environment.
    @Test func wineMonoNotInstalledIsAFindingWithAFix() throws {
        let log = """
        [Alloy] Starting wine "C:\\Games\\Terraria\\Terraria.exe"
        0024:err:mscoree:CLRRuntimeInfo_GetRuntimeHost Wine Mono is not installed
        [Alloy] Exited normally (code 0)
        """
        let found = try #require(DiagnosticService.analyze(log: log).first { $0.subject == "winemono" })
        #expect(found.kind == .missingRuntimeComponent && found.severity == .error)
        #expect(found.fixes == [.installDotNet])
        #expect(found.title.contains(".NET"))
        #expect(found.suggestion.contains("Install .NET") && found.suggestion.contains("Wine Mono"))
        #expect(found.evidence?.contains("Wine Mono is not installed") == true)
        // The fix is offered while Wine Mono is missing from the environment, and not once it is there.
        let game = Game(name: "Terraria", folder: URL(fileURLWithPath: "/tmp/terraria"), executableRelativePath: "Terraria.exe")
        #expect(DiagnosticFix.installDotNet.applies(to: game, capabilities: nil, traits: nil, visualCppInstalled: true,
                                                    dotNetInstalled: false, hasD3DMetal: false))
        #expect(!DiagnosticFix.installDotNet.applies(to: game, capabilities: nil, traits: nil, visualCppInstalled: true,
                                                     dotNetInstalled: true, hasD3DMetal: false))
        // A log without the line has no such finding.
        #expect(!DiagnosticService.analyze(log: "0024:fixme:mscoree:stub").contains { $0.subject == "winemono" })
    }

    /// The generator's own "paused for N s" lines (format strings in helpers/frame-gen/AlloyFrameGenCore.m) become
    /// one note saying how often it paused and why.
    @Test func frameGenerationPausesAreSaid() throws {
        let log = """
        [Alloy] Frame generation: on for a 2560x1440 picture
        [Alloy] Frame generation: paused for 20 s: the game ran slower with it (41.3 fps, 55.2 without)
        0130:fixme:d3d11:stub
        [Alloy] Frame generation: paused for 40 s: the game ran slower with it (39.8 fps, 54.9 without)
        [Alloy] Frame generation: paused for 20 s: only 38% of the made frames reached the screen
        [Alloy] Frame generation: paused for 20 s: the GPU reported an error in its work
        [Alloy] Frame generation: debug: making frames; 55.0 fps without them
        """
        let pauses = try #require(AlloyFrameGeneration.pauses(in: log.split(separator: "\n")))
        #expect(pauses.slower == 2 && pauses.lost == 1 && pauses.gpuError == 1 && pauses.count == 4)
        #expect(pauses.last.hasSuffix("the GPU reported an error in its work"))

        let found = try #require(DiagnosticService.analyze(log: log).first { $0.kind == .frameGenerationPaused })
        #expect(found.severity == .info)
        #expect(found.title == "Alloy Frame Generation paused itself 4 times")
        #expect(found.detail.contains("2 times the game ran slower with it"))
        #expect(found.detail.contains("1 time only some of the made frames reached the screen"))
        #expect(found.detail.contains("1 time the GPU reported an error in its work"))
        // The advice is the one the Frame Generation help already gives.
        #expect(found.suggestion.contains(FrameGenerationChoice.aimFor40))
        #expect(FrameGenerationChoice.guide(usesGameData: false).steps.contains(FrameGenerationChoice.aimFor40))
        #expect(found.fixes.isEmpty)
        // A note, not a problem: a run that ended with an error is still unexplained by it.
        let failed = DiagnosticService.analyze(log: log, exitState: .exited(code: 3))
        #expect(failed.contains { $0.kind == .nonZeroExit && $0.severity == .warning })

        // Once: said in the singular. Never: nothing is said.
        let once = DiagnosticService.analyze(log: "[Alloy] Frame generation: paused for 20 s: only 12% of the made frames reached the screen")
        #expect(once.first { $0.kind == .frameGenerationPaused }?.title == "Alloy Frame Generation paused itself 1 time")
        #expect(AlloyFrameGeneration.pauses(in: ["[Alloy] Frame generation: on for a 1920x1080 picture", "paused for 20 s"]) == nil)
        #expect(!DiagnosticService.analyze(log: "[Alloy] Ran for 17 s").contains { $0.kind == .frameGenerationPaused })
    }

    /// Steam was asked to start a game and a minute later none has appeared: the run's log says Steam may be waiting
    /// for an answer in its own window. Only while Steam is open and not updating itself, and only once.
    @Test func steamWaitingForAnAnswerIsNoted() {
        func note(waited: TimeInterval, appeared: Bool = false, running: Bool = true, updating: Bool = false, noted: Bool = false) -> Bool {
            SteamHandOff.shouldNoteWaiting(waited: waited, gameAppeared: appeared, steamRunning: running,
                                           steamUpdating: updating, alreadyNoted: noted)
        }
        #expect(!note(waited: 30))
        #expect(note(waited: 60))
        #expect(note(waited: 150))
        #expect(!note(waited: 90, appeared: true))
        #expect(!note(waited: 90, running: false))    // Steam closed: nothing to look at
        #expect(!note(waited: 90, updating: true))    // its update is shown on the Play button instead
        #expect(!note(waited: 90, noted: true))
        #expect(SteamHandOff.waitingNote == "Steam hasn't started the game yet. It may be waiting for an answer in its own window (which way to start the game, or a cloud-sync question). Open Steam's window to check.")
    }

    /// The log line alone told nobody: it is also a finding on the game's page, from the run's log, until the game
    /// appears. Not said for a log without the line, and gone once Steam started the game.
    @Test func steamWaitingForAnAnswerIsAFinding() throws {
        let waiting = """
        [Alloy] Steam is starting the game; Alloy follows it until it closes
        [Alloy] \(SteamHandOff.waitingNote)
        """
        let found = try #require(DiagnosticService.analyze(log: waiting).first { $0.kind == .steamWaiting })
        #expect(found.severity == .warning)    // shown on the game's page, where notes of severity info are left out
        #expect(found.title == "Steam may be waiting for you")
        #expect(found.detail == "Alloy asked Steam to start the game, and no game appeared within a minute. Steam may be showing a question in its own window: which way to start the game, a cloud-save conflict, an update or a first-time setup. Its window can be behind Alloy's.")
        #expect(found.suggestion == "Bring Steam's window to the front and answer it.")
        #expect(found.evidence == "[Alloy] " + SteamHandOff.waitingNote)
        #expect(found.fixes.isEmpty)
        // The finding shown while the game is still awaited is the same one the log gives afterwards (no second row).
        #expect(SteamHandOff.waitingFinding(evidence: "[Alloy] " + SteamHandOff.waitingNote) == found)

        // Steam never started it (three minutes, or the player pressed Stop): the finding stays as the explanation.
        let never = waiting + "\n[Alloy] Steam didn't start the game within 3 minutes"
        #expect(DiagnosticService.analyze(log: never, exitState: .exited(code: 0)).contains { $0.kind == .steamWaiting })
        // With the session log's time stamps in front of each line, too.
        #expect(DiagnosticService.analyze(log: "[  61.02s] [Alloy] \(SteamHandOff.waitingNote)").contains { $0.kind == .steamWaiting })

        // The game appeared after the question was answered: nothing is left to say.
        let started = waiting + "\n[Alloy] \(SteamHandOff.startedNote)\n[Alloy] The game closed"
        #expect(!DiagnosticService.analyze(log: started, exitState: .exited(code: 0)).contains { $0.kind == .steamWaiting })
        // A run where Steam started the game in time never has the line.
        let plain = "[Alloy] Steam is starting the game; Alloy follows it until it closes\n[Alloy] The game closed"
        #expect(!DiagnosticService.analyze(log: plain).contains { $0.kind == .steamWaiting })
        // A game that prints the same words itself is not Alloy's line.
        #expect(!DiagnosticService.analyze(log: SteamHandOff.waitingNote).contains { $0.kind == .steamWaiting })
    }
}
