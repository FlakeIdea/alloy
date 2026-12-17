import Foundation
import Testing
@testable import AlloyCore

/// Moving environments to another folder (an external SSD): Reddit, 16 Dec 2026.
struct EnvironmentStorageTests {
    @Test func copiesEnvironmentsWithLinksAsLinksAndMovesTheirGames() throws {
        let dir = TempDir()
        let fm = FileManager.default
        let old = dir.url.appendingPathComponent("Old")
        let manager = PrefixManager(storageRoot: old)
        let steam = try manager.createPrefix(name: "Steam", runtimeID: "r")
        dir.write("Old/Prefixes/\(steam.path.lastPathComponent)/system.reg", Data("WINE REGISTRY".utf8))
        dir.write("Old/Prefixes/\(steam.path.lastPathComponent)/drive_c/Program Files (x86)/Steam/steamapps/common/Game/Game.exe",
                  Data(repeating: 7, count: 5000))
        // Wine's drive Z: is the whole disk, and Documents points into the home folder: both must stay links.
        let devices = steam.path.appendingPathComponent("dosdevices")
        try fm.createDirectory(at: devices, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: devices.appendingPathComponent("z:").path, withDestinationPath: "/")
        try fm.createSymbolicLink(atPath: devices.appendingPathComponent("c:").path, withDestinationPath: "../drive_c")
        let home = dir.url.appendingPathComponent("Home/Documents")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        dir.write("Home/Documents/private.txt", Data("not Alloy's".utf8))
        try fm.createSymbolicLink(atPath: steam.path.appendingPathComponent("drive_c/Documents").path, withDestinationPath: home.path)
        dir.write("Old/Save Backups/x/save.sav", Data("save".utf8))
        // An environment kept elsewhere stays where it is.
        let elsewhere = WinePrefix(name: "Elsewhere", path: dir.url.appendingPathComponent("Elsewhere"))

        let inSteam = Game(name: "Game", folder: steam.path.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps/common/Game"),
                           executableRelativePath: "Game.exe", prefixID: steam.id)
        let outside = Game(name: "Other", folder: dir.url.appendingPathComponent("Games/Other"), executableRelativePath: "o.exe")
        let new = EnvironmentStorage.destination(for: dir.url.appendingPathComponent("SSD"))
        #expect(new.lastPathComponent == "Alloy")
        let prefixes = manager.allPrefixes + [elsewhere]
        let needed = EnvironmentStorage.movingFolders(prefixes: prefixes, storage: old).reduce(0) { $0 + EnvironmentStorage.size(of: $1) }
        #expect(needed >= 5000)
        #expect(EnvironmentStorage.problem(moving: prefixes, from: old, to: new, needed: needed) == nil)

        var reported: Int64 = 0
        let result = try EnvironmentStorage.copy(prefixes: prefixes, games: [inSteam, outside], from: old, to: new) { reported = $0 }
        #expect(reported >= 5000)
        let moved = try #require(result.prefixes.first { $0.id == steam.id })
        #expect(moved.path.path.hasPrefix(new.path + "/Prefixes/"))
        #expect(result.prefixes.first { $0.id == elsewhere.id }?.path == elsewhere.path)
        #expect(fm.fileExists(atPath: moved.path.appendingPathComponent("system.reg").path))
        #expect(try fm.destinationOfSymbolicLink(atPath: moved.path.appendingPathComponent("dosdevices/z:").path) == "/")
        #expect(try fm.destinationOfSymbolicLink(atPath: moved.path.appendingPathComponent("dosdevices/c:").path) == "../drive_c")
        #expect(try fm.destinationOfSymbolicLink(atPath: moved.path.appendingPathComponent("drive_c/Documents").path) == home.path)
        #expect(fm.fileExists(atPath: new.appendingPathComponent("Save Backups/x/save.sav").path))
        #expect(result.games[0].folder.path.hasPrefix(moved.path.path + "/drive_c/"))
        #expect(fm.fileExists(atPath: result.games[0].executableURL.path))
        #expect(result.games[1].folder == outside.folder)
        // Alloy reads the new place as it would after the switch.
        #expect(PrefixManager(storageRoot: new).prefix(id: steam.id)?.path == moved.path)
        // Nothing at the old place has changed until the originals are removed.
        #expect(fm.fileExists(atPath: steam.path.appendingPathComponent("system.reg").path))
        EnvironmentStorage.removeOriginals(result, storage: old)
        #expect(!fm.fileExists(atPath: steam.path.path))
        #expect(fm.fileExists(atPath: dir.url.appendingPathComponent("Home/Documents/private.txt").path))
        #expect(fm.fileExists(atPath: old.appendingPathComponent("prefixes.json.before-move").path))
        // The folder now holds environments, so a second move there is refused.
        #expect(EnvironmentStorage.problem(moving: result.prefixes, from: old, to: new, needed: 0) == .same
            || EnvironmentStorage.problem(moving: result.prefixes, from: old, to: new, needed: 0) == .alreadyUsed)
    }

    @Test func refusesBadPlaces() throws {
        let dir = TempDir()
        let old = dir.url.appendingPathComponent("Old")
        let manager = PrefixManager(storageRoot: old)
        let p = try manager.createPrefix(name: "Game", runtimeID: nil)
        #expect(EnvironmentStorage.problem(moving: [p], from: old, to: old, needed: 0) == .same)
        #expect(EnvironmentStorage.problem(moving: [p], from: old, to: p.path.appendingPathComponent("drive_c"), needed: 0) == .insideAnEnvironment)
        #expect(EnvironmentStorage.problem(moving: [p], from: old, to: URL(fileURLWithPath: "/System/Alloy"), needed: 0) == .notWritable)
        #expect(EnvironmentStorage.missingDisk(for: URL(fileURLWithPath: "/Volumes/No Such Drive \(UUID().uuidString)/Alloy")) != nil)
        #expect(EnvironmentStorage.missingDisk(for: old) == nil)
    }

    @Test func aFailedCopyLeavesNothingBehind() throws {
        let dir = TempDir()
        let old = dir.url.appendingPathComponent("Old")
        let manager = PrefixManager(storageRoot: old)
        let p = try manager.createPrefix(name: "Game", runtimeID: nil)
        dir.write("Old/Prefixes/\(p.path.lastPathComponent)/system.reg", Data("x".utf8))
        let new = dir.url.appendingPathComponent("New/Alloy")
        #expect(throws: (any Error).self) {
            try EnvironmentStorage.copy(prefixes: manager.allPrefixes, games: [], from: old, to: new, isCancelled: { true })
        }
        #expect(!FileManager.default.fileExists(atPath: new.appendingPathComponent("Prefixes").path))
        #expect(!FileManager.default.fileExists(atPath: new.appendingPathComponent("prefixes.json").path))
        #expect(FileManager.default.fileExists(atPath: p.path.appendingPathComponent("system.reg").path))
    }
}
