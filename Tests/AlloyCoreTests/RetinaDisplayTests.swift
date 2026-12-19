import Foundation
import Testing
@testable import AlloyCore

struct RetinaDisplayTests {
    @Test func emptyUserRegistryMatchesOffDefault() {
        #expect(RetinaDisplay.isSet(.off, userRegistry: ""))
        #expect(!RetinaDisplay.isSet(.retina200, userRegistry: ""))
        #expect(!RetinaDisplay.isSet(.retina100, userRegistry: ""))
    }

    @Test func detectsRetina200WhenMacDriverAndLogPixelsMatch() {
        let reg = """
        [Control Panel\\\\Desktop] 1796989710
        "LogPixels"=dword:000000c0

        [Software\\\\Wine\\\\Fonts] 1796989710
        "LogPixels"=dword:000000c0

        [Software\\\\Wine\\\\Mac Driver] 1796989710
        "RetinaMode"="y"
        """
        #expect(RetinaDisplay.isSet(.retina200, userRegistry: reg))
        #expect(!RetinaDisplay.isSet(.retina100, userRegistry: reg))
        #expect(!RetinaDisplay.isSet(.off, userRegistry: reg))
    }

    @Test func detectsRetina100AndMismatchedFontsDPI() {
        let retina100 = """
        [Control Panel\\\\Desktop] 1796989710
        "LogPixels"=dword:00000060

        [Software\\\\Wine\\\\Mac Driver] 1796989710
        "RetinaMode"="y"
        """
        #expect(RetinaDisplay.isSet(.retina100, userRegistry: retina100))
        #expect(!RetinaDisplay.isSet(.retina200, userRegistry: retina100))

        let mismatched = """
        [Control Panel\\\\Desktop] 1796989710
        "LogPixels"=dword:000000c0

        [Software\\\\Wine\\\\Fonts] 1796989710
        "LogPixels"=dword:00000060

        [Software\\\\Wine\\\\Mac Driver] 1796989710
        "RetinaMode"="y"
        """
        #expect(!RetinaDisplay.isSet(.retina200, userRegistry: mismatched))
    }

    @Test func buildsExpectedRegAddCommands() {
        let base = LaunchCommand(executable: URL(fileURLWithPath: "/wine/bin/wine"),
                                 arguments: ["steam.exe"],
                                 environment: ["WINEPREFIX": "/tmp/prefix"])
        let cmds = RetinaDisplay.commands(mode: .retina200, like: base)
        #expect(cmds.count == 3)
        #expect(cmds[0].arguments == ["reg", "add", #"HKCU\Software\Wine\Mac Driver"#, "/v", "RetinaMode", "/t", "REG_SZ", "/d", "y", "/f"])
        #expect(cmds[1].arguments == ["reg", "add", #"HKCU\Control Panel\Desktop"#, "/v", "LogPixels", "/t", "REG_DWORD", "/d", "192", "/f"])
        #expect(cmds[2].arguments == ["reg", "add", #"HKCU\Software\Wine\Fonts"#, "/v", "LogPixels", "/t", "REG_DWORD", "/d", "192", "/f"])
        #expect(cmds.allSatisfy { $0.environment == base.environment })

        let offCmds = RetinaDisplay.commands(mode: .off, like: base)
        #expect(offCmds[0].arguments.contains("n"))
        #expect(offCmds[1].arguments.contains("96"))
        #expect(offCmds[2].arguments.contains("96"))
    }

    @Test func appSettingsDecodesMissingRetinaDisplayAsOffAndFollowsLiveValue() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(decoded.retinaDisplay == .off)

        let base = AppSettings()
        var live = base
        live.retinaDisplay = .retina200
        let followed = base.following(live, from: base)
        #expect(followed.retinaDisplay == .retina200)
    }
}
