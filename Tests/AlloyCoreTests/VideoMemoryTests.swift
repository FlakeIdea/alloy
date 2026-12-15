import Foundation
import Testing
@testable import AlloyCore

@Suite struct VideoMemoryTests {
    private func gb(_ n: UInt64) -> UInt64 { n << 30 }

    @Test func automaticFollowsTheMacsMemory() {
        #expect(VideoMemory.automaticMB(physicalMemoryBytes: gb(8)) == 2048)
        #expect(VideoMemory.automaticMB(physicalMemoryBytes: gb(16)) == 6144)
        // A 16 GB Mac reports a little under 16 GB.
        #expect(VideoMemory.automaticMB(physicalMemoryBytes: gb(16) - (1 << 20)) == 6144)
        #expect(VideoMemory.automaticMB(physicalMemoryBytes: gb(24)) == 8192)
        #expect(VideoMemory.automaticMB(physicalMemoryBytes: gb(64)) == 16384)
    }

    @Test func largeGamesGetMore() {
        #expect(VideoMemory.automaticMB(physicalMemoryBytes: gb(16), largeGame: true) == 8192)
        #expect(VideoMemory.effectiveMB(nil, physicalMemoryBytes: gb(16), largeGame: true) == 8192)
        // The person's pick wins.
        #expect(VideoMemory.effectiveMB(4096, physicalMemoryBytes: gb(16), largeGame: true) == 4096)
        var last = 0
        for n: UInt64 in [8, 16, 18, 24, 32, 36, 48, 64, 128] {
            let normal = VideoMemory.automaticMB(physicalMemoryBytes: gb(n))
            let large = VideoMemory.automaticMB(physicalMemoryBytes: gb(n), largeGame: true)
            #expect(large >= normal && normal >= last)
            last = normal
            // Both are among the Mac's choices, and neither needs the warning.
            #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(n)).contains(normal))
            #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(n)).contains(large))
            #expect(!VideoMemory.needsWarning(large, physicalMemoryBytes: gb(n)))
        }
        let small = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-small-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: small, withIntermediateDirectories: true)
        try? Data(count: 1000).write(to: small.appendingPathComponent("game.exe"))
        #expect(!VideoMemory.isLargeGame(folder: small))
        try? FileManager.default.removeItem(at: small)
    }

    @Test func aSteamGamesSizeComesFromSteamsRecord() throws {
        let steam = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-steam-\(UUID().uuidString)")
        let apps = steam.appendingPathComponent("steamapps")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: steam) }
        try "\"AppState\"\n{\n\t\"appid\"\t\"11\"\n\t\"SizeOnDisk\"\t\"76623598521\"\n}\n".write(to: apps.appendingPathComponent("appmanifest_11.acf"), atomically: true, encoding: .utf8)
        try "\"AppState\"\n{\n\t\"appid\"\t\"12\"\n\t\"SizeOnDisk\"\t\"337208736\"\n}\n".write(to: apps.appendingPathComponent("appmanifest_12.acf"), atomically: true, encoding: .utf8)
        func game(_ arguments: [String]) -> Game {
            Game(name: "G", folder: steam, executableRelativePath: "steam.exe", arguments: arguments)
        }
        #expect(VideoMemory.isLargeGame(game(["-silent", "steam://rungameid/11"])))
        #expect(!VideoMemory.isLargeGame(game(["steam://rungameid/12"])))
        #expect(!VideoMemory.isLargeGame(game(["steam://rungameid/99"])))
        // Steam itself, and a game behind another launcher's link, are not measured.
        #expect(!VideoMemory.isLargeGame(game([])))
        #expect(!VideoMemory.isLargeGame(game(["com.epicgames.launcher://apps/x"])))
    }

    @Test func choicesStopAtThreeQuartersOfTheMacsMemory() {
        #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(8)) == [2048, 3072, 4096, 6144])
        #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(16)) == [2048, 3072, 4096, 6144, 8192, 10240, 11264, 12288])
        // Larger Macs get larger sizes, up to three quarters of whatever they have.
        #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(18)).last == 13824)
        #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(64)).suffix(4) == [16384, 24576, 32768, 49152])
        #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(128)).suffix(3) == [49152, 65536, 98304])
        #expect(VideoMemory.choicesMB(physicalMemoryBytes: gb(1024)).last == 786432)
        #expect(VideoMemory.displayName(786432) == "768 GB")
        for n: UInt64 in [8, 16, 24, 36, 48, 96, 192, 512, 2048] {
            let sizes = VideoMemory.choicesMB(physicalMemoryBytes: gb(n))
            #expect(sizes == sizes.sorted() && Set(sizes).count == sizes.count)
            #expect(sizes.last == Int(n) * 768)
        }
    }

    @Test func sizesOverHalfTheMacsMemoryWarn() {
        #expect(!VideoMemory.needsWarning(8192, physicalMemoryBytes: gb(16)))
        #expect(VideoMemory.needsWarning(10240, physicalMemoryBytes: gb(16) - (1 << 20)))
        #expect(VideoMemory.needsWarning(12288, physicalMemoryBytes: gb(16)))
        #expect(VideoMemory.warning(11264, physicalMemoryBytes: gb(16)).contains("quit every other app"))
    }

    @Test func theNextStepUpIsAskedFor() {
        #expect(VideoMemory.nextStepMB(after: nil, physicalMemoryBytes: gb(16)) == 8192)
        #expect(VideoMemory.nextStepMB(after: nil, physicalMemoryBytes: gb(16), largeGame: true) == 10240)
        #expect(VideoMemory.nextStepMB(after: 4096, physicalMemoryBytes: gb(16)) == 6144)
        #expect(VideoMemory.nextStepMB(after: 12288, physicalMemoryBytes: gb(16)) == nil)
        #expect(VideoMemory.displayName(3072) == "3 GB")
        #expect(VideoMemory.displayName(2560) == "2.5 GB")
    }

    @Test func aGamesOwnWordsForRunningOut() {
        #expect(VideoMemory.ranOutOfVideoMemory(log: "0124:err:msgbox:MSGBOX_OnInit L\"Out of video memory trying to allocate a rendering resource.\""))
        #expect(VideoMemory.ranOutOfVideoMemory(log: "Fatal: Not enough VRAM available"))
        #expect(!VideoMemory.ranOutOfVideoMemory(log: "info:  DEBUG video memory in use: 3008 MB of 4095 MB local"))
        #expect(!VideoMemory.ranOutOfVideoMemory(log: "err:virtual:try_map_free_area mmap() error Cannot allocate memory"))
    }

    @Test func theSettingIsSavedAndOldSettingsStillLoad() throws {
        var g = GraphicsConfiguration(backend: .dxmt)
        #expect(g.videoMemoryMB == nil)
        g.videoMemoryMB = 4096
        let back = try JSONDecoder().decode(GraphicsConfiguration.self, from: JSONEncoder().encode(g))
        #expect(back.videoMemoryMB == 4096)
        let old = try JSONDecoder().decode(GraphicsConfiguration.self, from: Data(#"{"backend":"dxmt"}"#.utf8))
        #expect(old.videoMemoryMB == nil)
    }

    @Test func theFrameMakerIsAlloysUnlessChosen() throws {
        #expect(FrameGenerator.engineDrawsItsOwn(nil))
        #expect(FrameGenerator.engineDrawsItsOwn(.alloy))
        #expect(!FrameGenerator.engineDrawsItsOwn(.metalFX))
        var g = GraphicsConfiguration(backend: .dxmt)
        #expect(g.frameGenerator == nil)
        g.frameGenerator = .metalFX
        #expect(try JSONDecoder().decode(GraphicsConfiguration.self, from: JSONEncoder().encode(g)).frameGenerator == .metalFX)
        #expect(try JSONDecoder().decode(GraphicsConfiguration.self, from: Data(#"{"backend":"dxmt"}"#.utf8)).frameGenerator == nil)
    }

    @Test func frameGenerationGuideSaysWhenToTurnItOff() {
        for data in [true, false] {
            let guide = FrameGenerationChoice.guide(usesGameData: data)
            #expect(!guide.pros.isEmpty && !guide.cons.isEmpty && !guide.steps.isEmpty)
            #expect(guide.whenToTurnOff.contains("off"))
        }
        #expect(FrameGenerationChoice.guide(usesGameData: true).steps.contains { $0.contains("FSR 3") })
    }
}
