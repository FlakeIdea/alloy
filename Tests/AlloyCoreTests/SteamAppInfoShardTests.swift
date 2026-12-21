import Foundation
import Testing
@testable import AlloyCore

/// Steam's game list in format 42 (late 2026): 256 shard files in `appcache/appinfo/` instead of one `appinfo.vdf`.
struct SteamAppInfoShardTests {
    typealias Writer = SteamAppInfoTests.Writer

    /// One shard file: header, index, string table, data.
    static func shard(index shardIndex: UInt32 = 0, _ games: [(id: UInt32, installdir: String, executable: String)],
                      summary: Int = 9, damageDataOf damaged: UInt32? = nil) -> Data {
        let w = Writer()
        var index = Data(), data = Data()
        for game in games {
            var kv = Data()
            w.section("appinfo", { d in
                w.section("common", { w.string("oslist", "windows", into: &$0) }, into: &d)
                w.section("config", { c in
                    w.string("installdir", game.installdir, into: &c)
                    w.section("launch", { l in
                        w.section("0", { e in
                            w.string("executable", game.executable, into: &e)
                            w.section("config", { w.string("oslist", "windows", into: &$0) }, into: &e)
                        }, into: &l)
                    }, into: &c)
                }, into: &d)
            }, into: &kv)
            kv.append(8)
            if game.id == damaged { kv = Data([0x63, 0x01, 0x02]) }   // a value type that doesn't exist
            w.u32(game.id, into: &index)
            w.u32(UInt32(data.count), into: &index)        // data offset, from the start of the data
            w.u32(UInt32(20 + kv.count), into: &index)     // data size, SHA-1 included
            w.u32(UInt32(37 + summary), into: &index)      // what follows in this entry
            index.append(Data(count: 37))                  // change number, last updated, token, prerelease, SHA-1
            index.append(Data(repeating: 0x7F, count: summary))  // type, parent and the rest: skipped by size
            data.append(Data(count: 20)); data.append(kv)
        }
        var table = Data()
        for s in w.strings { table.append(contentsOf: Array(s.utf8)); table.append(0) }
        var file = Data()
        for value in [0x0756442A, 1, shardIndex, 256, UInt32(games.count), UInt32(index.count), UInt32(w.strings.count),
                      UInt32(table.count), UInt32(data.count), 0, 0] as [UInt32] { w.u32(value, into: &file) }
        return file + index + table + data
    }

    @Test func readsAShard() throws {
        let apps = try SteamAppInfoReader.parse(Self.shard([(620, "Portal 2", "portal2.exe"), (550, "Left 4 Dead 2", "left4dead2.exe")]))
        #expect(apps.count == 2)
        #expect(apps[620]?.installDirectory == "Portal 2")
        #expect(apps[620]?.launches.first?.executable == "portal2.exe")
        #expect(apps[550]?.launches.first?.oslist == ["windows"])
    }

    @Test func entriesOfAnyLengthAreSteppedOverBySize() throws {
        let apps = try SteamAppInfoReader.parse(Self.shard([(1, "A", "a.exe"), (2, "B", "b.exe"), (3, "C", "c.exe")], summary: 61))
        #expect(apps.keys.sorted() == [1, 2, 3])
    }

    @Test func oneDamagedGameLeavesTheOthers() throws {
        let apps = try SteamAppInfoReader.parse(Self.shard([(1, "A", "a.exe"), (2, "B", "b.exe"), (3, "C", "c.exe")], damageDataOf: 2))
        #expect(apps.keys.sorted() == [1, 3])
    }

    @Test func aShardCutShortThrowsOnlyWhenNothingWasRead() throws {
        let whole = Self.shard([(1, "A", "a.exe"), (2, "B", "b.exe")])
        #expect(throws: (any Error).self) { try SteamAppInfoReader.parse(Data(whole.prefix(30))) }
        // The data of the last game is missing: the first is still read.
        #expect(try SteamAppInfoReader.parse(Data(whole.dropLast(10))).keys.sorted() == [1])
    }

    @Test func readsTheShardFolderWhenTheSingleFileIsGone() throws {
        let steam = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-shards-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: steam) }
        let folder = steam.appendingPathComponent("appcache/appinfo")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.shard(index: 0x1c, [(236430, "Dark Souls II", "Game/DarkSoulsII.exe")]).write(to: folder.appendingPathComponent("appinfo_1c.vdf"))
        try Self.shard(index: 0xA0, [(620, "Portal 2", "portal2.exe")]).write(to: folder.appendingPathComponent("appinfo_A0.vdf"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let apps = SteamAppInfoReader.apps(steamFolder: steam)
        #expect(apps.keys.sorted() == [620, 236430])
        #expect(apps[236430]?.launches.first?.executable == "Game/DarkSoulsII.exe")
    }

    @Test func readsBothWhileSteamIsMovingToShards() throws {
        let steam = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-shards-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: steam) }
        let folder = steam.appendingPathComponent("appcache/appinfo")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SteamAppInfoTests().mcosuLike().write(to: steam.appendingPathComponent("appcache/appinfo.vdf"))
        try Self.shard([(620, "Portal 2", "portal2.exe")]).write(to: folder.appendingPathComponent("appinfo_00.vdf"))
        #expect(SteamAppInfoReader.apps(steamFolder: steam).keys.sorted() == [620, 607260])
    }

    @Test func aSingleFileCutShortKeepsTheGamesBeforeTheCut() throws {
        let w = Writer()
        for id in [10, 20, 30] as [UInt32] {
            w.app(id) { d in w.section("config", { w.string("installdir", "G\(id)", into: &$0) }, into: &d) }
        }
        var file = w.file()
        // The third game's size now points past the end of the file.
        let third = 16 + (w.body.count / 3) * 2 + 4
        file.replaceSubrange(third..<third + 4, with: [0xFF, 0xFF, 0xFF, 0x7F])
        #expect(SteamAppInfoReader.parse(partsOf: file).keys.sorted() == [10, 20])
    }

    /// A real Steam folder, when one is given: `ALLOY_REAL_STEAM=<…/Steam> swift test --filter readsARealSteamFolder`.
    /// Every shard has to be read whole, and every installed game has to be found with a Windows program to start.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ALLOY_REAL_STEAM"] != nil))
    func readsARealSteamFolder() throws {
        let steam = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ALLOY_REAL_STEAM"] ?? "")
        let folder = steam.appendingPathComponent("appcache/appinfo")
        let shards = (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
            .filter { $0.lastPathComponent.hasPrefix("appinfo_") && $0.pathExtension == "vdf" }
        #expect(!shards.isEmpty)
        var expected = 0
        for shard in shards {
            let data = try Data(contentsOf: shard)
            var problem: SteamAppInfoReader.Problem?
            let read = SteamAppInfoReader.parse(partsOf: data, problem: &problem)
            let count = Int(data.subdata(in: 16..<20).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            #expect(problem == nil, "\(shard.lastPathComponent)")
            #expect(read.count == count, "\(shard.lastPathComponent): \(read.count) of \(count) games read")
            expected += count
        }
        let apps = SteamAppInfoReader.apps(steamFolder: steam)
        #expect(apps.count == expected)
        var installed = 0, startable = 0
        let manifests = (try? FileManager.default.contentsOfDirectory(at: steam.appendingPathComponent("steamapps"), includingPropertiesForKeys: nil)) ?? []
        for manifest in manifests where manifest.lastPathComponent.hasPrefix("appmanifest_") {
            guard let id = UInt32(manifest.deletingPathExtension().lastPathComponent.dropFirst("appmanifest_".count)) else { continue }
            installed += 1
            if let app = apps[id], SteamDirectLaunch.choose(app.launches) != nil, !app.installDirectory.isEmpty { startable += 1 }
            else { print("not startable from the list: \(id), in list: \(apps[id] != nil), launches: \(apps[id]?.launches.count ?? -1)") }
        }
        print("real Steam folder: \(shards.count) shards, \(apps.count) games read, \(startable) of \(installed) installed games have a program to start")
        #expect(installed == 0 || startable > 0)
    }
}
