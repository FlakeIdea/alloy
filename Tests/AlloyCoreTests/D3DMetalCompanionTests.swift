import Foundation
import Testing
@testable import AlloyCore

/// D3DMetal beside Alloy's engine, and store games read from their own program. Every file here is a stand-in made by
/// the test: no D3DMetal, Wine or game is used.
@Suite struct D3DMetalCompanionTests {
    let fm = FileManager.default

    /// A toolkit-like `lib`: D3DMetal's framework and shared library, its DLLs as links to it, and a Wine file that
    /// isn't D3DMetal's (Apple's toolkit carries a whole Wine, which must never be taken).
    func fakeToolkit(in dir: TempDir) throws -> D3DMetalRedistributable {
        dir.write("toolkit/lib/external/D3DMetal.framework/D3DMetal", Data("framework".utf8))
        dir.write("toolkit/lib/external/libd3dshared.dylib", Data("shared".utf8))
        dir.write("toolkit/lib/wine/x86_64-unix/ntdll.so", Data("old wine".utf8))
        let lib = dir.url.appendingPathComponent("toolkit/lib")
        for name in ["d3d12", "dxgi", "d3d11"] {
            dir.write("toolkit/lib/wine/x86_64-windows/\(name).dll", Data("\(name) dll".utf8))
            try fm.createSymbolicLink(atPath: lib.appendingPathComponent("wine/x86_64-unix/\(name).so").path,
                                      withDestinationPath: "../../external/libd3dshared.dylib")
        }
        dir.write("toolkit/lib/wine/x86_64-windows/ntdll.dll", Data("old wine".utf8))
        return D3DMetalRedistributable(lib: lib, version: "3.0")
    }

    @Test func takesOnlyD3DMetalsOwnLibraries() throws {
        let dir = TempDir()
        let toolkit = try fakeToolkit(in: dir)
        #expect(D3DMetalCompanion.libraries(in: toolkit) == ["d3d11", "d3d12", "dxgi"])

        // An engine copy with DXMT's d3d11 and dxgi: D3DMetal's replace them, Wine's own files stay.
        dir.write("engine/lib/wine/x86_64-unix/d3d11.so", Data("dxmt".utf8))
        dir.write("engine/lib/wine/x86_64-windows/d3d11.dll", Data("dxmt".utf8))
        dir.write("engine/lib/wine/x86_64-unix/ntdll.so", Data("engine wine".utf8))
        let engine = dir.url.appendingPathComponent("engine")
        try D3DMetalCompanion.layer(toolkit, into: engine, fileManager: fm)
        let unix = engine.appendingPathComponent("lib/wine/x86_64-unix")
        #expect(try fm.destinationOfSymbolicLink(atPath: unix.appendingPathComponent("d3d11.so").path) == "../../external/libd3dshared.dylib")
        #expect(try String(contentsOf: engine.appendingPathComponent("lib/wine/x86_64-windows/d3d11.dll"), encoding: .utf8) == "d3d11 dll")
        #expect(try String(contentsOf: unix.appendingPathComponent("ntdll.so"), encoding: .utf8) == "engine wine")
        #expect(fm.fileExists(atPath: engine.appendingPathComponent("lib/external/D3DMetal.framework/D3DMetal").path))
        #expect(!fm.fileExists(atPath: engine.appendingPathComponent("lib/wine/x86_64-windows/ntdll.dll").path))
    }

    @Test func refusesAFolderWithoutDirectX12() throws {
        let dir = TempDir()
        dir.write("toolkit/lib/external/D3DMetal.framework/D3DMetal", Data())
        dir.write("toolkit/lib/external/libd3dshared.dylib", Data())
        let redist = D3DMetalRedistributable(lib: dir.url.appendingPathComponent("toolkit/lib"), version: nil)
        #expect(throws: AlloyError.self) { try D3DMetalCompanion.layer(redist, into: dir.url.appendingPathComponent("engine"), fileManager: fm) }
    }

    @Test func keepsJustD3DMetalForEnginesInstalledLater() throws {
        let dir = TempDir()
        let toolkit = try fakeToolkit(in: dir)
        let support = dir.url.appendingPathComponent("support")
        let kept = try D3DMetalImporter.keep(toolkit, supportDirectory: support)
        #expect(kept.lib.path.hasPrefix(support.path))
        #expect(D3DMetalCompanion.libraries(in: kept) == ["d3d11", "d3d12", "dxgi"])
        #expect(!fm.fileExists(atPath: kept.lib.appendingPathComponent("wine/x86_64-unix/ntdll.so").path))
        let found = try #require(D3DMetalImporter.keptCopy(supportDirectory: support))
        #expect(found.lib.standardizedFileURL == kept.lib.standardizedFileURL)
        // Kept again (the same version): replaced, not doubled.
        _ = try D3DMetalImporter.keep(toolkit, supportDirectory: support)
        #expect(try fm.contentsOfDirectory(atPath: D3DMetalImporter.keptCopiesFolder(supportDirectory: support).path).count == 1)
    }

    @Test func aCopyMadeFromAnOlderEngineIsNotUsed() throws {
        let dir = TempDir()
        let root = dir.url.appendingPathComponent("Runtimes/engine-1/wine")
        dir.write("Runtimes/engine-1/wine/lib/wine/x86_64-unix/ntdll.so", Data("engine".utf8))
        let companion = D3DMetalCompanion.location(forEngineRoot: root)
        #expect(companion.path.hasSuffix("Runtimes/engine-1/d3dmetal/wine"))
        dir.write("Runtimes/engine-1/d3dmetal/wine/bin/wine", Data("#!/bin/sh\n".utf8), executable: true)
        dir.write("Runtimes/engine-1/d3dmetal/wine/lib/external/D3DMetal.framework/D3DMetal", Data())
        let now = try #require(D3DMetalCompanion.ntdllStamp(engineRoot: root, fileManager: fm))
        let stamp = companion.deletingLastPathComponent().appendingPathComponent(D3DMetalCompanion.stampName)
        try JSONFileStore<D3DMetalCompanion.Stamp>(fileURL: stamp)
            .save(.init(engineNtdllSize: now.size, engineNtdllModified: now.modified, d3dMetalVersion: "3.0", createdAt: Date()))
        #expect(D3DMetalCompanion.find(forEngineRoot: root, binaryName: "wine")?.standardizedFileURL == companion.standardizedFileURL)
        // The engine was updated: its copy is stale until made again.
        dir.write("Runtimes/engine-1/wine/lib/wine/x86_64-unix/ntdll.so", Data("updated engine".utf8))
        #expect(D3DMetalCompanion.find(forEngineRoot: root, binaryName: "wine") == nil)
    }

    /// The engine's stand-ins forward to DXMT's d3d12, which the D3DMetal copy doesn't have: they are left out of it,
    /// also from a copy an older Alloy made. A game's or NVIDIA's own file of the same name would not be touched.
    @Test func theEnginesStandInsAreNotInTheD3DMetalCopy() throws {
        let dir = TempDir()
        let root = dir.url.appendingPathComponent("Runtimes/engine-1/wine")
        dir.write("Runtimes/engine-1/wine/lib/wine/x86_64-unix/ntdll.so", Data("engine".utf8))
        let companion = D3DMetalCompanion.location(forEngineRoot: root)
        dir.write("Runtimes/engine-1/d3dmetal/wine/bin/wine", Data("#!/bin/sh\n".utf8), executable: true)
        dir.write("Runtimes/engine-1/d3dmetal/wine/lib/external/D3DMetal.framework/D3DMetal", Data())
        let windows = "Runtimes/engine-1/d3dmetal/wine/lib/wine/x86_64-windows"
        dir.write("\(windows)/\(StreamlineStandIn.fileName)", Data("MZ \(StreamlineStandIn.marker)".utf8))
        dir.write("\(windows)/\(FidelityFXStandIn.fileName)", Data("MZ \(FidelityFXStandIn.marker)".utf8))
        dir.write("\(windows)/nvngx.dll", Data("MZ d3dmetal".utf8))
        let now = try #require(D3DMetalCompanion.ntdllStamp(engineRoot: root, fileManager: fm))
        try JSONFileStore<D3DMetalCompanion.Stamp>(fileURL: companion.deletingLastPathComponent().appendingPathComponent(D3DMetalCompanion.stampName))
            .save(.init(engineNtdllSize: now.size, engineNtdllModified: now.modified, d3dMetalVersion: "3.0", createdAt: Date()))
        #expect(D3DMetalCompanion.find(forEngineRoot: root, binaryName: "wine") != nil)
        let win = dir.url.appendingPathComponent(windows)
        #expect(!fm.fileExists(atPath: win.appendingPathComponent(StreamlineStandIn.fileName).path))
        #expect(!fm.fileExists(atPath: win.appendingPathComponent(FidelityFXStandIn.fileName).path))
        #expect(fm.fileExists(atPath: win.appendingPathComponent("nvngx.dll").path))
        // A file of that name that isn't Alloy's stand-in stays.
        dir.write("\(windows)/\(StreamlineStandIn.fileName)", Data("MZ NVIDIA Streamline".utf8))
        D3DMetalCompanion.removeEngineStandIns(wineRoot: companion, fileManager: fm)
        #expect(fm.fileExists(atPath: win.appendingPathComponent(StreamlineStandIn.fileName).path))
    }

    /// Game Porting Toolkit 4.0 beta 4 names its DLSS library only `nvngx-on-metalfx`. In the D3DMetal copy it has to
    /// stand under `nvngx`, in place of the engine's own (DXMT's), also in a copy an older Alloy made.
    @Test func theD3DMetalCopyUsesD3DMetalsDLSSLibrary() throws {
        let dir = TempDir()
        let root = dir.url.appendingPathComponent("Runtimes/engine-1/wine")
        dir.write("Runtimes/engine-1/wine/lib/wine/x86_64-unix/ntdll.so", Data("engine".utf8))
        dir.write("Runtimes/engine-1/wine/lib/wine/x86_64-windows/nvngx.dll", Data("MZ dxmt ngx".utf8))
        let companion = D3DMetalCompanion.location(forEngineRoot: root)
        dir.write("Runtimes/engine-1/d3dmetal/wine/bin/wine", Data("#!/bin/sh\n".utf8), executable: true)
        dir.write("Runtimes/engine-1/d3dmetal/wine/lib/external/D3DMetal.framework/D3DMetal", Data())
        let lib = "Runtimes/engine-1/d3dmetal/wine/lib/wine"
        dir.write("\(lib)/x86_64-windows/nvngx.dll", Data("MZ dxmt ngx".utf8))
        dir.write("\(lib)/x86_64-windows/nvngx-on-metalfx.dll", Data("MZ apple ngx".utf8))
        dir.write("\(lib)/x86_64-unix/nvngx-on-metalfx.so", Data("apple ngx unix".utf8))
        let now = try #require(D3DMetalCompanion.ntdllStamp(engineRoot: root, fileManager: fm))
        try JSONFileStore<D3DMetalCompanion.Stamp>(fileURL: companion.deletingLastPathComponent().appendingPathComponent(D3DMetalCompanion.stampName))
            .save(.init(engineNtdllSize: now.size, engineNtdllModified: now.modified, d3dMetalVersion: "4.0b4", createdAt: Date()))
        #expect(D3DMetalCompanion.find(forEngineRoot: root, binaryName: "wine") != nil)
        let copy = dir.url.appendingPathComponent(lib)
        #expect(try Data(contentsOf: copy.appendingPathComponent("x86_64-windows/nvngx.dll")) == Data("MZ apple ngx".utf8))
        #expect(try Data(contentsOf: copy.appendingPathComponent("x86_64-unix/nvngx.so")) == Data("apple ngx unix".utf8))
        // Apple's files stay under their own names, and the engine keeps its own library.
        #expect(fm.fileExists(atPath: copy.appendingPathComponent("x86_64-windows/nvngx-on-metalfx.dll").path))
        #expect(try Data(contentsOf: root.appendingPathComponent("lib/wine/x86_64-windows/nvngx.dll")) == Data("MZ dxmt ngx".utf8))
        // A copy from a toolkit that has no file of that name (or names it nvngx itself) is left as it is.
        try fm.removeItem(at: copy.appendingPathComponent("x86_64-windows/nvngx-on-metalfx.dll"))
        dir.write("\(lib)/x86_64-windows/nvngx.dll", Data("MZ gptk 3 ngx".utf8))
        D3DMetalCompanion.useD3DMetalsDLSSLibrary(wineRoot: companion, fileManager: fm)
        #expect(try Data(contentsOf: copy.appendingPathComponent("x86_64-windows/nvngx.dll")) == Data("MZ gptk 3 ngx".utf8))
    }

    @Test func theD3DMetalCopyGetsWinesOwnDirect3D10Core() throws {
        let dir = TempDir(); let fm = FileManager.default
        let windows = "copy/lib/wine/x86_64-windows"
        dir.write("\(windows)/d3d10core.dll", Data("MZ dxmt d3d10core".utf8))
        let copy = dir.url.appendingPathComponent("copy")
        // An engine without Wine's file: the copy is left as it is.
        D3DMetalCompanion.useWinesDirect3D10Core(wineRoot: copy, fileManager: fm)
        #expect(try Data(contentsOf: dir.url.appendingPathComponent("\(windows)/d3d10core.dll")) == Data("MZ dxmt d3d10core".utf8))
        dir.write("\(windows)/d3d10core-wine.dll", Data("MZ wine d3d10core".utf8))
        D3DMetalCompanion.useWinesDirect3D10Core(wineRoot: copy, fileManager: fm)
        D3DMetalCompanion.useWinesDirect3D10Core(wineRoot: copy, fileManager: fm)
        #expect(try Data(contentsOf: dir.url.appendingPathComponent("\(windows)/d3d10core.dll")) == Data("MZ wine d3d10core".utf8))
        #expect(fm.fileExists(atPath: dir.url.appendingPathComponent("\(windows)/d3d10core-wine.dll").path))
    }

    @Test func steamsConnectionLogLosesAccountAndAddresses() {
        let line = "[2026-12-19 10:00:01] [Connecting, 4, 7] [U:1:123456789] ConnectFailed('Timeout') (162.254.196.84:27017, WebSocket) ext1-fra1.steamserver.net:443 76561198000000001"
        let out = SteamConnectionLog.scrub(line)
        for secret in ["123456789", "162.254", "fra1", "7656119"] { #expect(!out.contains(secret)) }
        #expect(out.contains("ConnectFailed") && out.contains("WebSocket") && out.contains("Connecting"))
        // A report about Steam that signed in gets no connection log; one that never did gets it.
        let exe = URL(fileURLWithPath: "/p/drive_c/Program Files (x86)/Steam/steam.exe")
        let on = "[2026-12-19 10:00:05] [Logged On, 4, 7] [U:1:1] ok"
        var zone = TimeZone.current; zone = TimeZone(identifier: "UTC") ?? zone
        #expect(SteamConnectionLog.belongsInReport(executable: exe, arguments: [], connectionLog: line, since: nil))
        #expect(!SteamConnectionLog.belongsInReport(executable: exe, arguments: [], connectionLog: on, since: nil))
        #expect(!SteamConnectionLog.belongsInReport(executable: URL(fileURLWithPath: "/g/Game.exe"), arguments: [], connectionLog: line, since: nil))
        #expect(GameStore.battlenet.helperOverrides == "systemsurvey.exe=" && GameStore.steam.helperOverrides == nil)
        #expect(WindowsFontLinks.registryFile(for: []).contains("\"SimSun\"=\"Songti SC\""))
    }

    @Test func aDirectX12OnlyProgramStaysDirectX12() {
        let dir = TempDir()
        var twelve = PEFixture.make(); twelve.append(Data("d3d12.dll dxgi.dll".utf8))
        dir.write("G/bin/x64/Game.exe", twelve)
        // GPU vendors' helpers beside it name older Direct3D too; they don't make the game DirectX 11.
        dir.write("G/bin/x64/amd_ags_x64.dll", Data("d3d11.dll d3d12.dll".utf8))
        dir.write("G/bin/x64/sl.interposer.dll", Data("d3d11.dll".utf8))
        let game = Game(name: "G", folder: dir.url.appendingPathComponent("G"), executableRelativePath: "bin/x64/Game.exe")
        #expect(DirectXUsage.detect(game: game) == [.d3d12])
        #expect(GraphicsDefaults.needsD3DMetal(DirectXUsage.detect(game: game)))
    }

    @Test func aLauncherThatNamesNoDirect3DIsReadThroughTheGamesLargestProgram() {
        let dir = TempDir()
        dir.write("G/REDprelauncher.exe", PEFixture.make())
        var game = PEFixture.make(); game.append(Data(count: 6_000_000)); game.append(Data("d3d12.dll".utf8))
        dir.write("G/bin/x64/Game.exe", game)
        // Bigger, but an uninstaller or crash reporter is never the game.
        var crash = PEFixture.make(); crash.append(Data(count: 8_000_000)); crash.append(Data("d3d11.dll".utf8))
        dir.write("G/bin/x64/CrashReporter.exe", crash)
        let entry = Game(name: "G", folder: dir.url.appendingPathComponent("G"), executableRelativePath: "REDprelauncher.exe")
        #expect(DirectXUsage.detect(game: entry) == [.d3d12])
    }

    @Test func anEpicGameIsReadFromItsOwnProgram() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        var program = PEFixture.make(); program.append(Data("d3d12.dll".utf8))
        dir.write("prefix/drive_c/Program Files/Epic Games/Fortnite/FortniteGame/Binaries/Win64/Game.exe", program)
        let manifest: [String: Any] = ["AppName": "Fortnite", "DisplayName": "Fortnite",
                                       "InstallLocation": "C:\\Program Files\\Epic Games\\Fortnite",
                                       "LaunchExecutable": "FortniteGame/Binaries/Win64/Game.exe"]
        dir.write("prefix/drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests/A1.item", try JSONSerialization.data(withJSONObject: manifest))
        dir.write("prefix/drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                  { var d = PEFixture.make(); d.append(Data("d3d9.dll d3d11.dll d3d12.dll".utf8)); return d }())
        let launcher = prefix.path.appendingPathComponent("drive_c/Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64")
        let entry = Game(name: "Fortnite", folder: launcher, executableRelativePath: "EpicGamesLauncher.exe", prefixID: prefix.id,
                         arguments: ["com.epicgames.launcher://apps/fn%3A4fe75%3AFortnite?action=launch&silent=true"])
        let found = try #require(StoreGameProgram.game(for: entry, in: prefix))
        #expect(found.id == entry.id)
        #expect(found.executableURL.lastPathComponent == "Game.exe")

        let cache = GameScanCache(url: dir.url.appendingPathComponent("scans.json"))
        #expect(cache.traits(forEntry: entry, in: prefix)?.usage == [.d3d12])
        // The store app itself, and a game the store hasn't written down, give nothing rather than the store's own files.
        let store = Game(name: "Epic Games", folder: launcher, executableRelativePath: "EpicGamesLauncher.exe", prefixID: prefix.id)
        #expect(cache.traits(forEntry: store, in: prefix) == nil)
        var unknown = entry; unknown.arguments = ["com.epicgames.launcher://apps/x%3Ay%3ANotInstalled?action=launch"]
        #expect(cache.traits(forEntry: unknown, in: prefix) == nil)
        // A manifest path that climbs out of the install folder is not followed.
        let escaping: [String: Any] = ["AppName": "Fortnite", "InstallLocation": "C:\\Program Files\\Epic Games\\Fortnite",
                                       "LaunchExecutable": "..\\..\\..\\windows\\system32\\cmd.exe"]
        dir.write("prefix/drive_c/ProgramData/Epic/EpicGamesLauncher/Data/Manifests/A1.item", try JSONSerialization.data(withJSONObject: escaping))
        #expect(StoreGameProgram.game(for: entry, in: prefix) == nil)
    }
}

@Test func gamesAreToldAnAMDCardUnlessTheyWantAnother() {
    let game = URL(fileURLWithPath: "/g/Game-Win64-Shipping.exe")
    #expect(ReportedGraphicsCard.identity(.automatic, program: game, nvidiaMode: false) == .amd)
    #expect(ReportedGraphicsCard.engineConfig(.automatic, program: game, nvidiaMode: false).contains("dxgi.customVendorId=1002"))
    // DLSS on: the engine names its own NVIDIA card, so nothing is set.
    #expect(ReportedGraphicsCard.engineConfig(.automatic, program: game, nvidiaMode: true).isEmpty)
    #expect(ReportedGraphicsCard.engineConfig(.amd, program: game, nvidiaMode: true).isEmpty)
    // Frostbite and Naughty Dog games keep Apple, as D3DMetal answers them.
    #expect(ReportedGraphicsCard.engineConfig(.automatic, program: URL(fileURLWithPath: "/g/BFV.exe"), nvidiaMode: false).isEmpty)
    #expect(ReportedGraphicsCard.identity(.automatic, program: URL(fileURLWithPath: "/g/tlou-i.exe"), nvidiaMode: false) == .apple)
    #expect(ReportedGraphicsCard.engineConfig(.apple, program: game, nvidiaMode: false).isEmpty)
    // A name with spaces is quoted for the engine's settings reader.
    #expect(ReportedGraphicsCard.engineConfig(.amd, program: game, nvidiaMode: false).contains("dxgi.customDeviceDesc=\"AMD Radeon VII\""))
    // Settings saved before the choice existed read as Automatic.
    #expect(GraphicsConfiguration().graphicsCard == .automatic)
}

@Test func longEngineSettingsGoInAFile() throws {
    let fm = FileManager.default
    let prefix = fm.temporaryDirectory.appendingPathComponent("alloy-settings-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: prefix) }
    let id = UUID()
    let path = try #require(EngineSettingsFile.write(["dxgi.customDeviceDesc=\"AMD Radeon VII\"", "d3d12.shaderModel=6.6"], gameID: id, prefix: prefix))
    #expect(path == #"C:\windows\temp\alloy-engine-"# + id.uuidString + ".conf")
    let text = try String(contentsOf: prefix.appendingPathComponent("drive_c/windows/temp/alloy-engine-\(id.uuidString).conf"), encoding: .utf8)
    #expect(text == "dxgi.customDeviceDesc = \"AMD Radeon VII\"\nd3d12.shaderModel = 6.6\n")
    // Never through a link out of the environment.
    let linked = fm.temporaryDirectory.appendingPathComponent("alloy-settings-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: linked) }
    try fm.createDirectory(at: linked.appendingPathComponent("drive_c/windows"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: linked.appendingPathComponent("drive_c/windows/temp"), withDestinationURL: fm.temporaryDirectory)
    #expect(EngineSettingsFile.write(["a=b"], gameID: id, prefix: linked) == nil)
}
