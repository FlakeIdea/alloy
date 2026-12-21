import Foundation
import Testing
@testable import AlloyCore

@Suite struct GameStoreTests {
    @Test func everyStoreDownloadsOverHTTPSFromItsOwnHosts() {
        for store in GameStore.allCases {
            let host = store.installerURL.host!.lowercased()
            #expect(store.installerURL.scheme == "https")
            #expect(store.downloadHosts.contains { host == $0 || host.hasSuffix("." + $0) }, "\(store) installer host \(host)")
            #expect(store.serviceURL.scheme == "https")
            #expect(!store.executablePaths.isEmpty && !store.installerFileName.isEmpty)
        }
        #expect(Set(GameStore.allCases.map(\.environmentName)).count == GameStore.allCases.count)
    }

    @Test func findsTheStoreAppAndBuildsItsEntry() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        #expect(StoreInstaller.executable(of: .epic, in: prefix) == nil)
        dir.write("prefix/drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe", PEFixture.make())
        let epic = try #require(StoreInstaller.executable(of: .epic, in: prefix))
        #expect(epic.path.hasSuffix("Win32/EpicGamesLauncher.exe"))
        // The 64-bit launcher wins once it is there.
        dir.write("prefix/drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe", PEFixture.make())
        #expect(StoreInstaller.executable(of: .epic, in: prefix)?.path.hasSuffix("Win64/EpicGamesLauncher.exe") == true)
        // Epic's current installer (20.x) uses Program Files, not Program Files (x86).
        let current = TempDir()
        let fresh = makeInitializedPrefix(in: current)
        current.write("prefix/drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe", PEFixture.make())
        #expect(StoreInstaller.executable(of: .epic, in: fresh)?.path.hasSuffix("drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe") == true)
        // EA: the version folder wins over "EA Desktop\EA Desktop", which is only a real folder for a moment while the
        // installer runs and then becomes a link the Mac can't follow (fresh install, 20 Dec).
        let ea = TempDir()
        let eaPrefix = makeInitializedPrefix(in: ea)
        ea.write("prefix/drive_c/Program Files/Electronic Arts/EA Desktop/EA Desktop/EADesktop.exe", PEFixture.make())
        #expect(StoreInstaller.executable(of: .ea, in: eaPrefix)?.path.hasSuffix("EA Desktop/EA Desktop/EADesktop.exe") == true)
        ea.write("prefix/drive_c/Program Files/Electronic Arts/EA Desktop/13.847.2.6362/EA Desktop/EADesktop.exe", PEFixture.make())
        #expect(StoreInstaller.executable(of: .ea, in: eaPrefix)?.path.hasSuffix("13.847.2.6362/EA Desktop/EADesktop.exe") == true)
        // A download the server cut short is refused.
        #expect(StoreInstaller.isComplete(size: 264_237_056, expected: 264_237_056))
        #expect(!StoreInstaller.isComplete(size: 131_160_888, expected: 264_237_056))
        #expect(StoreInstaller.isComplete(size: 5, expected: -1) && !StoreInstaller.isComplete(size: 0, expected: -1))

        let entry = StoreInstaller.libraryEntry(.epic, executable: epic, prefix: prefix, graphics: GraphicsConfiguration(backend: .dxmt))
        #expect(entry.name == "Epic Games" && entry.arguments == ["-SkipBuildPatchPrereq"] && entry.prefixID == prefix.id)
        #expect(GameStore.store(for: entry) == .epic && !StoreLibraryScanner.startsAGame(entry))
        #expect(GameStore.store(for: makeGame(in: dir)) == nil)
    }

    /// An `.msi` runs through the environment's msiexec with the package's Z: path; an `.exe` runs directly.
    @Test func runsEachKindOfInstaller() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let msi = StoreInstaller.installerGame(.epic, installer: URL(fileURLWithPath: "/Users/me/Library/Downloads/Epic Installer.msi"),
                                               prefix: prefix, graphics: GraphicsConfiguration())
        #expect(msi.executableRelativePath == "msiexec.exe" && msi.folder.path.hasSuffix("drive_c/windows/system32"))
        #expect(msi.arguments == ["/i", #"Z:\Users\me\Library\Downloads\Epic Installer.msi"#, "/qb"])
        let ea = StoreInstaller.installerGame(.ea, installer: URL(fileURLWithPath: "/tmp/dl/EAappInstaller.exe"), prefix: prefix,
                                              graphics: GraphicsConfiguration())
        // EA's installer is told not to start the EA app itself; it still shows its pages (not silent).
        #expect(ea.executableRelativePath == "EAappInstaller.exe" && ea.arguments == ["EAX_LAUNCH_CLIENT=0"])
        #expect(!GameStore.ea.installerIsSilent && GameStore.steam.installerIsSilent && !GameStore.gog.installerIsSilent)
        #expect(GameStore.ea.launchArguments == ["--in-process-gpu"])
        // GOG Galaxy's Qt WebEngine windows only show with Chromium's GPU drawing off.
        #expect(GameStore.gog.launchEnvironment == ["QTWEBENGINE_CHROMIUM_FLAGS": "--disable-gpu"] && GameStore.steam.launchEnvironment.isEmpty)
        // Battle.net's browser stops itself unless Wine tracks written pages.
        #expect(GameStore.battlenet.launchEnvironment == ["WINE_SIMULATE_WRITECOPY": "1"])
        // Amazon Games: its app is in the Windows user's folder, it needs .NET (Wine Mono), and its installer has no pages.
        #expect(GameStore.amazon.executablePaths == ["users/crossover/AppData/Local/Amazon Games/App/Amazon Games.exe"])
        #expect(GameStore.amazon.appNeedsWineMono && GameStore.amazon.isExperimental && !GameStore.amazon.installerIsSilent)
        #expect(GameStore.amazon.installerURL.host == "download.amazongames.com" && GameStore.amazon.installerArguments.isEmpty)
        let amazonApp = prefix.path.appendingPathComponent("drive_c/users/crossover/AppData/Local/Amazon Games/App/Amazon Games.exe")
        try FileManager.default.createDirectory(at: amazonApp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: amazonApp)
        #expect(StoreInstaller.executable(of: .amazon, in: prefix)?.lastPathComponent == "Amazon Games.exe")
        // EA's app sits in a folder named for its version, behind a Windows link Alloy can't follow on disk.
        let eaRoot = prefix.path.appendingPathComponent("drive_c/Program Files/Electronic Arts/EA Desktop")
        #expect(StoreInstaller.executable(of: .ea, in: prefix) == nil)
        for version in ["13.847.2.6362", "13.9.0.1", "VC"] {
            try FileManager.default.createDirectory(at: eaRoot.appendingPathComponent("\(version)/EA Desktop"), withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(at: eaRoot.appendingPathComponent("EA Desktop?"), withIntermediateDirectories: true)
        try Data([1]).write(to: eaRoot.appendingPathComponent("13.9.0.1/EA Desktop/EADesktop.exe"))
        #expect(StoreInstaller.executable(of: .ea, in: prefix)?.path.hasSuffix("EA Desktop/13.9.0.1/EA Desktop/EADesktop.exe") == true)
        try Data([1]).write(to: eaRoot.appendingPathComponent("13.847.2.6362/EA Desktop/EADesktop.exe"))
        #expect(StoreInstaller.executable(of: .ea, in: prefix)?.path.hasSuffix("EA Desktop/13.847.2.6362/EA Desktop/EADesktop.exe") == true)
        #expect(!GameStore.ea.installerExitsWhenDone && GameStore.steam.installerExitsWhenDone && GameStore.epic.installerExitsWhenDone)
    }

    @Test func onlySteamNeedsTheWebHelperFix() {
        let root = URL(fileURLWithPath: "/rt")
        let tls = WineRuntime(kind: .custom, wineBinary: root.appendingPathComponent("bin/wine"), root: root, hasGnuTLS: true)
        #expect(GameStore.epic.missingRequirements(in: tls).isEmpty)
        #expect(GameStore.steam.missingRequirements(in: tls).count == 1)
        let bare = WineRuntime(kind: .custom, wineBinary: root.appendingPathComponent("bin/wine"), root: root)
        #expect(GameStore.ubisoft.missingRequirements(in: bare).count == 1)
    }

    /// Battle.net's browser sign-in ends with a battlenet:// link, which goes to Battle.net's environment; other links
    /// and links that could split a Windows command line don't.
    @Test func storeSignInLinksGoToTheirStore() {
        let link = URL(string: "battlenet://login?ST=abc&flow=1")!
        #expect(StoreReturnLink.handOff(link)?.store == .battlenet)
        #expect(StoreReturnLink.handOff(URL(string: "BLIZZARD://x")!)?.store == .battlenet)
        #expect(StoreReturnLink.handOff(URL(string: "alloy://play/1")!) == nil)
        #expect(StoreReturnLink.handOff(URL(string: "steam://run/1")!) == nil)
        #expect(StoreReturnLink.handOff(URL(string: "battlenet://a%20b")!) != nil)
        #expect(StoreReturnLink.wineArguments(for: "battlenet://x") == ["start", "battlenet://x"])
        #expect(GameStore.allCases.filter { !$0.returnLinkSchemes.isEmpty } == [.battlenet])
    }

    /// A store app its installer started (Amazon) is told apart from the installer: anything run from the app's
    /// folder, helpers in subfolders included, is the app; other programs that aren't Wine's own are the installer.
    @Test func anAppStartedByItsInstallerIsToldApartFromTheInstaller() {
        let app = URL(fileURLWithPath: "/p/drive_c/users/crossover/AppData/Local/Amazon Games/App/Amazon Games.exe")
        let folder = StoreInstaller.appFolderKey(app)
        #expect(folder == "amazon games/app/")
        func process(_ path: String) -> WindowsProcesses.Process {
            let lower = path.lowercased().replacingOccurrences(of: "\\", with: "/")
            return .init(pid: 1, program: String(lower.split(separator: "/").last!), prefix: "/p", path: lower)
        }
        let appOnly = [process(#"C:\users\crossover\AppData\Local\Amazon Games\App\Amazon Games.exe"#),
                       process(#"C:\users\crossover\AppData\Local\Amazon Games\App\Amazon Games UI\Amazon Games UI.exe"#),
                       process(#"C:\windows\system32\services.exe"#), process(#"C:\windows\system32\explorer.exe"#)]
        #expect(StoreInstaller.splitAppAndInstaller(appOnly, appFolder: folder, besides: []) == (true, false))
        let stillInstalling = appOnly + [process(#"C:\users\crossover\AppData\Local\Temp\is-X\GalaxySetup.tmp"#),
                                         process(#"C:\Downloads\AmazonGamesSetup.exe"#)]
        #expect(StoreInstaller.splitAppAndInstaller(stillInstalling, appFolder: folder, besides: []).installerRunning)
        #expect(!StoreInstaller.splitAppAndInstaller([process(#"C:\Downloads\AmazonGamesSetup.exe"#)], appFolder: folder,
                                                    besides: ["amazongamessetup.exe"]).installerRunning)
        #expect(StoreInstaller.splitAppAndInstaller([], appFolder: folder, besides: []) == (false, false))
    }
}

@Suite struct StoreLibraryTests {
    @Test func readsInstalledSteamGames() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let steam = "prefix/drive_c/Program Files (x86)/Steam"
        dir.write("\(steam)/steam.exe", PEFixture.make())
        func manifest(_ id: String, _ name: String, flags: Int) -> Data {
            Data("\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"Universe\"\t\t\"1\"\n\t\"name\"\t\t\"\(name)\"\n\t\"StateFlags\"\t\t\"\(flags)\"\n\t\"UserConfig\"\n\t{\n\t\t\"name\"\t\t\"Other\"\n\t}\n}\n".utf8)
        }
        dir.write("\(steam)/steamapps/appmanifest_1091500.acf", manifest("1091500", "Cyberpunk 2077", flags: 4))
        dir.write("\(steam)/steamapps/appmanifest_570.acf", manifest("570", "Dota 2", flags: 1026))  // still downloading
        dir.write("\(steam)/steamapps/appmanifest_228980.acf", manifest("228980", "Steamworks Common Redistributables", flags: 4))
        let found = StoreLibraryScanner.installedGames(of: .steam, in: prefix)
        #expect(found.map(\.name) == ["Cyberpunk 2077"])
        #expect(found.first?.launchArgument == "steam://rungameid/1091500")

        let store = Game(name: "Steam", folder: dir.url.appendingPathComponent(steam), executableRelativePath: "steam.exe",
                         prefixID: prefix.id, arguments: ["-cef-disable-gpu"])
        let added = StoreLibraryScanner.newEntries(for: found, storeEntry: store, existing: [store])
        #expect(added.count == 1 && added[0].arguments == ["-cef-disable-gpu", "steam://rungameid/1091500"])
        #expect(StoreLibraryScanner.startsAGame(added[0]) && GameStore.store(for: added[0]) == .steam)
        // Found again later, it is not added twice.
        #expect(StoreLibraryScanner.newEntries(for: found, storeEntry: store, existing: [store] + added).isEmpty)

        // The editor shows a store game's arguments without its address, and a save always puts the address back:
        // an emptied box once turned the game into a second Steam entry, which the library hides.
        #expect(StoreLibraryScanner.editableArguments(of: added[0]) == ["-cef-disable-gpu"])
        #expect(StoreLibraryScanner.arguments([], keepingAddressOf: added[0]) == ["steam://rungameid/1091500"])
        #expect(StoreLibraryScanner.arguments(["-dx11"], keepingAddressOf: added[0]) == ["-dx11", "steam://rungameid/1091500"])
        #expect(StoreLibraryScanner.startsAGame({ var g = added[0]; g.arguments = StoreLibraryScanner.arguments([], keepingAddressOf: g); return g }()))
        // The store itself, and a game that is not a store's, keep exactly what was typed.
        #expect(StoreLibraryScanner.arguments(["-silent"], keepingAddressOf: store) == ["-silent"])
        #expect(StoreLibraryScanner.editableArguments(of: store) == ["-cef-disable-gpu"])
    }

    @Test func readsInstalledEpicGamesAndRejectsOddManifests() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let manifests = "prefix/drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests"
        func item(_ name: String, app: String, incomplete: Bool = false) -> Data {
            try! JSONSerialization.data(withJSONObject: ["DisplayName": name, "AppName": app, "CatalogNamespace": "ns1",
                                                         "CatalogItemId": "abc123", "bIsIncompleteInstall": incomplete])
        }
        dir.write("\(manifests)/A.item", item("Fortnite", app: "Fortnite"))
        dir.write("\(manifests)/B.item", item("Half Done", app: "Half", incomplete: true))
        dir.write("\(manifests)/C.item", item("Sneaky", app: "x?action=uninstall&y"))
        dir.write("\(manifests)/notes.txt", Data("ignore".utf8))
        let found = StoreLibraryScanner.installedGames(of: .epic, in: prefix)
        #expect(found.map(\.name) == ["Fortnite"])
        #expect(found.first?.launchArgument == "com.epicgames.launcher://apps/ns1%3Aabc123%3AFortnite?action=launch&silent=true")
        #expect(StoreLibraryScanner.installedGames(of: .ea, in: prefix).isEmpty)
    }
}

@Suite struct StoreConnectivityTests {
    @Test func recognisesFilterPages() {
        let forti = Data("<html><head><title>Web Filter Violation</title></head><body>FortiGuard Intrusion Prevention - Access Blocked</body></html>".utf8)
        #expect(StoreConnectivity.looksLikeBlockPage(status: 403, body: forti))
        #expect(StoreConnectivity.looksLikeBlockPage(status: 200, body: Data("This site is blocked by your administrator".utf8)))
        #expect(!StoreConnectivity.looksLikeBlockPage(status: 200, body: Data(#"{"response":{"servertime":1793549537}}"#.utf8)))
        // A real server's own refusal still means the network let us through.
        #expect(!StoreConnectivity.looksLikeBlockPage(status: 401, body: Data(#"{"errorCode":"errors.com.epicgames.common.authentication"}"#.utf8)))
        #expect(!StoreConnectivity.looksLikeBlockPage(status: 404, body: forti))
    }

    @Test func explainsWhatToDo() {
        #expect(StoreConnectivity.explanation(.reachable, store: .steam) == nil)
        #expect(StoreConnectivity.explanation(.blockedByNetwork, store: .steam)?.contains("another network") == true)
        #expect(StoreConnectivity.explanation(.offline, store: .epic)?.contains("not connected") == true)
    }
}

@Suite struct MetricsTests {
    @Test func loadsTheHUDForTheShortcutOrWhenShownAtStart() throws {
        let dir = TempDir()
        let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
        let game = makeGame(in: dir)
        let prefix = makeInitializedPrefix(in: dir), runtime = makeFakeRuntime(in: dir)
        let plain = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions())
        #expect(plain.environment["MTL_HUD_ENABLED"] == nil)
        let shortcut = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: LaunchOptions(loadMetricsHUD: true))
        #expect(shortcut.environment["MTL_HUD_ENABLED"] == "1")
        // Loaded only for the shortcut, it starts hidden in every process, so one press shows it in all of them.
        #expect(shortcut.environment["MTL_HUD_HIDDEN"] == "1")
        // Apple's default HUD, with the Retina scale under the resolution line.
        #expect(shortcut.environment["MTL_HUD_ELEMENTS"] == nil)
        #expect(shortcut.environment["MTL_HUD_EXTRA_ELEMENTS"] == "layerscale")
        // Alloy's library names the engine in the HUD whenever the HUD is loaded, and not otherwise.
        let library = dir.url.appendingPathComponent("libAlloyFrameGen.dylib")
        let named = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime,
                                              options: LaunchOptions(loadMetricsHUD: true, frameGenerationLibrary: library))
        #expect(named.environment["ALLOY_HUD_LABEL"] == MetricsHUD.label(for: game.graphics.backend))
        #expect(named.environment["DYLD_INSERT_LIBRARIES"]?.contains(library.path) == true)
        // It names the path the game was started with: a game on D3DMetal or WineD3D never shows Alloy's engine.
        var onOpenGL = game; onOpenGL.graphics.backend = .wined3dOpenGL
        let openGL = try backend.launchCommand(for: onOpenGL, prefix: prefix, runtime: runtime,
                                               options: LaunchOptions(loadMetricsHUD: true, frameGenerationLibrary: library))
        #expect(openGL.environment["ALLOY_HUD_LABEL"] == "WineD3D (OpenGL)")
        #expect(MetricsHUD.label(for: .d3dMetal) == "D3DMetal" && MetricsHUD.label(for: .dxmt) == "Alloy Game Engine")
        let unnamed = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime,
                                                options: LaunchOptions(frameGenerationLibrary: library))
        #expect(unnamed.environment["ALLOY_HUD_LABEL"] == nil && unnamed.environment["DYLD_INSERT_LIBRARIES"] == nil)
        // XNA games on Wine Mono's FNA draw through Direct3D 11 rather than SDL_GPU on Vulkan.
        #expect(plain.environment["FNA3D_FORCE_DRIVER"] == "D3D11")
        var shown = game; shown.graphics.metalHUD = true
        let atStart = try backend.launchCommand(for: shown, prefix: prefix, runtime: runtime, options: LaunchOptions(loadMetricsHUD: true))
        #expect(atStart.environment["MTL_HUD_ENABLED"] == "1" && atStart.environment["MTL_HUD_HIDDEN"] == nil)
    }

    @Test func shortcutIsOnUnlessTurnedOff() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.metricsShortcut)
        var off = AppSettings(); off.metricsShortcut = false
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off)).metricsShortcut == false)
    }
}

@Suite struct AntiCheatTests {
    @Test func findsAntiCheatAGameShips() {
        let dir = TempDir()
        dir.write("game/Game.exe", PEFixture.make())
        #expect(AntiCheat.detect(in: dir.url.appendingPathComponent("game")).isEmpty)
        dir.write("game/EasyAntiCheat/EasyAntiCheat_EOS_Setup.exe", PEFixture.make())
        dir.write("game/Binaries/Win64/BattlEye/BEService_x64.exe", PEFixture.make())
        #expect(AntiCheat.detect(in: dir.url.appendingPathComponent("game")) == ["Easy Anti-Cheat", "BattlEye"])
    }
}

@Suite struct DirectX12Tests {
    /// Only games that render with DirectX 12 alone need D3DMetal; games that also have DirectX 11 run on DXMT.
    @Test func flagsGamesThatOnlyHaveDirectX12() {
        #expect(GraphicsDefaults.needsD3DMetal([.d3d12]))
        #expect(GraphicsDefaults.needsD3DMetal([.d3d12, .d3d9]))
        #expect(!GraphicsDefaults.needsD3DMetal([.d3d12, .d3d11]))
        #expect(!GraphicsDefaults.needsD3DMetal([.d3d11]))
        #expect(!GraphicsDefaults.needsD3DMetal([]))
    }
}

@Suite struct WineTemporaryFilesTests {
    /// Links to a moved runtime are removed so Wine makes new ones; files and working links stay.
    @Test func removesOnlyDeadLinks() throws {
        let dir = TempDir()
        let fm = FileManager.default
        let temp = dir.url.appendingPathComponent("T")
        let wt = temp.appendingPathComponent("winetemp-1-2-3")
        let macos = wt.appendingPathComponent("Game.exe.app/Contents/MacOS")
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        dir.write("runtime/ntdll.so", Data("x".utf8))
        try fm.createSymbolicLink(atPath: wt.appendingPathComponent("ntdll.so").path, withDestinationPath: dir.url.appendingPathComponent("old/ntdll.so").path)
        try fm.createSymbolicLink(atPath: wt.appendingPathComponent("wine").path, withDestinationPath: dir.url.appendingPathComponent("runtime/ntdll.so").path)
        try fm.createSymbolicLink(atPath: macos.appendingPathComponent("ntdll.so").path, withDestinationPath: dir.url.appendingPathComponent("old/ntdll.so").path)
        dir.write("T/winetemp-1-2-3/explorer.exe", Data("x".utf8))
        try fm.createDirectory(at: temp.appendingPathComponent("other"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: temp.appendingPathComponent("other/dead").path, withDestinationPath: "/nonexistent")

        #expect(WineTemporaryFiles.removeDeadLinks(temporaryDirectory: temp) == 2)
        let names = try fm.contentsOfDirectory(atPath: wt.path)
        #expect(Set(names) == ["wine", "explorer.exe", "Game.exe.app"])
        #expect(try fm.contentsOfDirectory(atPath: macos.path).isEmpty)
        #expect((try? fm.destinationOfSymbolicLink(atPath: temp.appendingPathComponent("other/dead").path)) != nil)
    }
}
