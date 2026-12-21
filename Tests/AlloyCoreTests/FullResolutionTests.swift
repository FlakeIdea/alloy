import Foundation
import Testing
@testable import AlloyCore

/// Players' reports: games offered nothing above the size the Mac's display looks like (about 1500×900).
struct FullResolutionTests {
    @Test func readsWinesRetinaSettingFromTheEnvironment() {
        let off = """
        [Software\\\\Wine\\\\Mac Driver] 1797020501
        #time=1dd89ad3bea132e
        "AllowSetGamma"=dword:00000000

        [Software\\\\Wine\\\\X11 Driver] 1797020501
        "RetinaMode"="y"
        """
        // Absent (and in another key) counts as off, Wine's default.
        #expect(FullResolution.isSet(false, userRegistry: off))
        #expect(!FullResolution.isSet(true, userRegistry: off))
        let on = off.replacingOccurrences(of: "\"AllowSetGamma\"=dword:00000000", with: "\"AllowSetGamma\"=dword:00000000\n\"RetinaMode\"=\"y\"")
        #expect(FullResolution.isSet(true, userRegistry: on))
        #expect(FullResolution.isSet(true, userRegistry: on.replacingOccurrences(of: "\"RetinaMode\"=\"y\"", with: "\"RetinaMode\"=\"True\"")))
        #expect(FullResolution.isSet(false, userRegistry: on.replacingOccurrences(of: "\"RetinaMode\"=\"y\"", with: "\"RetinaMode\"=\"n\"")))
        #expect(FullResolution.isSet(false, userRegistry: ""))
    }

    @Test func writesItWithTheGamesOwnEnvironment() {
        let launch = LaunchCommand(executable: URL(fileURLWithPath: "/rt/bin/wine"), arguments: ["C:\\game.exe"],
                                   environment: ["WINEPREFIX": "/p"])
        let on = FullResolution.command(on: true, like: launch)
        #expect(on.executable == launch.executable && on.environment == launch.environment)
        #expect(on.arguments == ["reg", "add", #"HKCU\Software\Wine\Mac Driver"#, "/v", "RetinaMode", "/t", "REG_SZ", "/d", "y", "/f"])
        #expect(FullResolution.command(on: false, like: launch).arguments.dropLast().last == "n")
    }

    @Test func isOffForGamesSavedBeforeIt() throws {
        let old = try JSONDecoder().decode(GraphicsConfiguration.self, from: Data(#"{"backend":"dxmt","dlss":true}"#.utf8))
        #expect(!old.fullResolution && old.dlss)
        var on = GraphicsConfiguration(); on.fullResolution = true
        #expect(try JSONDecoder().decode(GraphicsConfiguration.self, from: JSONEncoder().encode(on)).fullResolution)
    }
}
