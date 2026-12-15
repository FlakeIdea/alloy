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
