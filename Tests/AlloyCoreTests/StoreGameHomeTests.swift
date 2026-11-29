import Foundation
import Testing
@testable import AlloyCore

struct StoreGameHomeTests {
    let steamPrefix = WinePrefix(name: "Steam", path: URL(fileURLWithPath: "/tmp/alloy-test/Prefixes/steam-1"), runtimeID: "engine-10")
    let movedPrefix = WinePrefix(name: "Cyberpunk 2077 (DXMT)", path: URL(fileURLWithPath: "/tmp/alloy-test/Prefixes/cp-dxmt"), runtimeID: "engine-10")

    func steamGame(prefix: WinePrefix, added: Date, played: Date? = nil) -> Game {
        var game = Game(name: "Cyberpunk 2077",
                        folder: steamPrefix.path.appendingPathComponent("drive_c/Program Files (x86)/Steam", isDirectory: true),
                        executableRelativePath: "steam.exe", prefixID: prefix.id,
                        arguments: ["-cef-disable-gpu", "steam://rungameid/1091500"], dateAdded: added)
        game.lastPlayed = played
        return game
    }

    @Test func aStoreGameMovedOutGoesBackAndItsDuplicateIsMerged() {
        let original = steamGame(prefix: movedPrefix, added: Date(timeIntervalSince1970: 100))
        let rescanned = steamGame(prefix: steamPrefix, added: Date(timeIntervalSince1970: 200), played: Date(timeIntervalSince1970: 300))
        let other = Game(name: "Own Game", folder: URL(fileURLWithPath: "/tmp/alloy-test/Games/own"), executableRelativePath: "own.exe",
                         prefixID: movedPrefix.id)
        let (changed, removed) = StoreGameHome.repair([original, rescanned, other], prefixes: [steamPrefix, movedPrefix])
        #expect(removed == [rescanned.id])
        #expect(changed.count == 1)
        #expect(changed.first?.id == original.id)
        #expect(changed.first?.prefixID == steamPrefix.id)
        #expect(changed.first?.lastPlayed == Date(timeIntervalSince1970: 300))
        // Nothing to do the second time, and a game that doesn't start through a store is never touched.
        let after = [changed[0], other]
        #expect(StoreGameHome.repair(after, prefixes: [steamPrefix, movedPrefix]).changed.isEmpty)
        #expect(StoreGameHome.home(of: other, among: [steamPrefix, movedPrefix]) == nil)
    }

    @Test func cyberpunkSkipsItsLauncher() {
        #expect(LauncherSkip.arguments(forSteamApp: 1091500) == ["--launcher-skip"])
        #expect(LauncherSkip.arguments(forSteamApp: 620).isEmpty)
        #expect(LauncherSkip.steamStartArguments(["-cef-disable-gpu", "steam://rungameid/1091500"])
                == ["-cef-disable-gpu", "-applaunch", "1091500", "--launcher-skip"])
        // Games without a launcher to skip keep starting the way they did.
        #expect(LauncherSkip.steamStartArguments(["-cef-disable-gpu", "steam://rungameid/620"])
                == ["-cef-disable-gpu", "steam://rungameid/620"])
    }
}
