import Foundation
import Testing
@testable import AlloyCore

struct CncDDrawTests {
    /// The repository's copy, as the app bundles it.
    var shipped: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/cnc-ddraw")
    }

    static func fakeFolder(_ dir: TempDir, sections: [String] = ["ddraw", "gamemd", "RA2MD"]) -> URL {
        dir.write("cnc/ddraw.dll", Data("cnc-ddraw".utf8))
        dir.write("cnc/ddraw.ini", Data(sections.map { "[\($0)]\r\nmaxfps=60\r\n" }.joined().utf8))
        return dir.url.appendingPathComponent("cnc")
    }

    func wineBuiltin() -> Data {
        var d = Data(count: 0x80); d[0] = 0x4D; d[1] = 0x5A
        d.replaceSubrange(0x40..<0x50, with: Data("Wine builtin DLL".utf8))
        return d
    }

    func launch(exe: String = "RA2MD.exe", machine: UInt16 = 0x014c, mode: DirectDrawMode = .automatic,
                folder: (TempDir) -> URL?) throws -> (LaunchCommand, WinePrefix, TempDir) {
        let dir = TempDir()
        var game = makeGame(in: dir, exe: exe, data: PEFixture.make(machine: machine, pe32Plus: machine == 0x8664))
        game.directDraw = mode
        let prefix = makeInitializedPrefix(in: dir)
        let command = try WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
            .launchCommand(for: game, prefix: prefix, runtime: makeFakeRuntime(in: dir),
                           options: LaunchOptions(metalGuardLibrary: nil, frameGenerationLibrary: nil, cncDDrawFolder: folder(dir)))
        return (command, prefix, dir)
    }

    @Test func shippedCopyIsCompleteAndListsRedAlert2() throws {
        #expect(CncDDraw.isComplete(shipped))
        let list = CncDDraw.listedPrograms(ini: shipped.appendingPathComponent("ddraw.ini"))
        #expect(list.count > 250)
        #expect(list.contains("gamemd") && list.contains("ra2md"))
        #expect(!list.contains("ddraw"))
        let dll = try PEInspector.inspect(shipped.appendingPathComponent("ddraw.dll"))
        #expect(dll.machine == .x86 && dll.isDLL)
        let ini = try String(contentsOf: shipped.appendingPathComponent("ddraw.ini"), encoding: .isoLatin1)
        #expect(ini.contains("\r\nfullscreen=true\r\n"))
        #expect(FileManager.default.fileExists(atPath: shipped.appendingPathComponent("LICENSE").path))
    }

    @Test func listedGameGetsCncDDraw() throws {
        let (command, prefix, dir) = try launch(folder: { Self.fakeFolder($0) })
        #expect(command.environment["WINEDLLOVERRIDES"]?.contains(CncDDraw.override) == true)
        #expect(command.notes.contains { $0.contains("cnc-ddraw") })
        let system = prefix.path.appendingPathComponent("drive_c/windows/syswow64")
        #expect(try Data(contentsOf: system.appendingPathComponent("ddraw.dll")) == Data("cnc-ddraw".utf8))
        #expect(FileManager.default.fileExists(atPath: system.appendingPathComponent("ddraw.ini").path))
        _ = dir
    }

    @Test func unlistedAnd64BitAndSteamDoNot() throws {
        #expect(try launch(exe: "Other.exe", folder: { Self.fakeFolder($0) }).0.environment["WINEDLLOVERRIDES"]?.contains("ddraw") != true)
        #expect(try launch(machine: 0x8664, mode: .cncDDraw, folder: { Self.fakeFolder($0) }).0.environment["WINEDLLOVERRIDES"]?.contains("ddraw") != true)
        #expect(try launch(exe: "steam.exe", mode: .cncDDraw, folder: { Self.fakeFolder($0) }).0.environment["WINEDLLOVERRIDES"]?.contains("ddraw") != true)
        #expect(try launch(mode: .wine, folder: { Self.fakeFolder($0) }).0.environment["WINEDLLOVERRIDES"]?.contains("ddraw") != true)
        #expect(try launch(folder: { _ in nil }).0.environment["WINEDLLOVERRIDES"]?.contains("ddraw") != true)
        // Turned on by hand for a game cnc-ddraw doesn't list.
        #expect(try launch(exe: "Other.exe", mode: .cncDDraw, folder: { Self.fakeFolder($0) }).0.environment["WINEDLLOVERRIDES"]?.contains(CncDDraw.override) == true)
    }

    @Test func keepsWinesFileAndLeavesOthersAlone() throws {
        let dir = TempDir()
        let folder = Self.fakeFolder(dir)
        let prefix = makeInitializedPrefix(in: dir)
        let target = dir.write("prefix/drive_c/windows/syswow64/ddraw.dll", wineBuiltin())
        #expect(try CncDDraw.install(from: folder, into: prefix) == .installed)
        #expect(try Data(contentsOf: target.appendingPathExtension("alloy-original")) == wineBuiltin())
        // Again: nothing changes, and the settings cnc-ddraw saved are kept.
        let ini = target.deletingLastPathComponent().appendingPathComponent("ddraw.ini")
        try Data("saved".utf8).write(to: ini)
        #expect(try CncDDraw.install(from: folder, into: prefix) == .installed)
        #expect(try Data(contentsOf: ini) == Data("saved".utf8))
        // A ddraw.dll someone added is never replaced.
        try Data("someone else's".utf8).write(to: target)
        #expect(try CncDDraw.install(from: folder, into: prefix) == .otherDDrawPresent)
        #expect(try Data(contentsOf: target) == Data("someone else's".utf8))
    }

    @Test func oldSettingsDecodeAsAutomatic() throws {
        let game = Game(name: "G", folder: URL(fileURLWithPath: "/tmp"), executableRelativePath: "g.exe")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(game)) as! [String: Any]
        json["directDraw"] = nil
        let decoded = try JSONDecoder().decode(Game.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.directDraw == .automatic)
    }
}

struct CncDDrawThroughSteamTests {
    /// Steam not open: Alloy starts steam.exe, which starts the game with this environment.
    @Test func steamStartedDirectDrawGameGetsIt() throws {
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        let steam = prefix.path.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        let game = steam.appendingPathComponent("steamapps/common/Red Alert 2")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: steam.appendingPathComponent("appcache"), withIntermediateDirectories: true)
        try PEFixture.make(machine: 0x8664, pe32Plus: true).write(to: steam.appendingPathComponent("steam.exe"))
        try PEFixture.make(machine: 0x014c, pe32Plus: false).write(to: game.appendingPathComponent("RA2MD.exe"))
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"2229850\"\n\t\"installdir\"\t\t\"Red Alert 2\"\n}\n"
            .write(to: steam.appendingPathComponent("steamapps/appmanifest_2229850.acf"), atomically: true, encoding: .utf8)
        let w = SteamAppInfoTests.Writer()
        w.app(2229850) { d in
            w.section("config", { c in
                w.string("installdir", "Red Alert 2", into: &c)
                w.section("launch", { l in
                    w.section("0", { e in
                        w.string("executable", "RA2MD.exe", into: &e)
                        w.section("config", { w.string("oslist", "windows", into: &$0) }, into: &e)
                    }, into: &l)
                }, into: &c)
            }, into: &d)
        }
        try w.file().write(to: steam.appendingPathComponent("appcache/appinfo.vdf"))
        let entry = Game(name: "Red Alert 2", folder: steam, executableRelativePath: "steam.exe", prefixID: prefix.id,
                         arguments: ["steam://rungameid/2229850"])
        let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })
        func overrides(_ entry: Game) throws -> String {
            try backend.launchCommand(for: entry, prefix: prefix, runtime: makeFakeRuntime(in: dir),
                                      options: LaunchOptions(metalGuardLibrary: nil, frameGenerationLibrary: nil,
                                                             cncDDrawFolder: CncDDrawTests.fakeFolder(dir)))
                .environment["WINEDLLOVERRIDES"] ?? ""
        }
        #expect(try overrides(entry).contains(CncDDraw.override))
        #expect(FileManager.default.fileExists(atPath: prefix.path.appendingPathComponent("drive_c/windows/syswow64/ddraw.dll").path))
        // Switched to Wine's DirectDraw on the game's page: not used.
        var wine = entry
        wine.directDraw = .wine
        #expect(try !overrides(wine).contains("ddraw"))
    }
}
