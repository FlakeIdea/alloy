import Foundation
import Testing
@testable import AlloyCore

/// Dune: Spice Wars on an M5 Pro: "OpenGL 3.2+ is required, please update your driver" (16 Dec 2026 report).
@Suite struct GameSettingsFixTests {
    @Test func aFirstStartGetsAnOptionsFileThatPicksDirectX() throws {
        let dir = TempDir()
        dir.write("D4X/D4X.exe", PEFixture.make())
        let program = dir.url.appendingPathComponent("D4X/D4X.exe")
        #expect(GameSettingsFix.apply(program: program) != nil)
        let text = try String(contentsOf: dir.url.appendingPathComponent("D4X/options.ini"), encoding: .utf8)
        #expect(text.contains("\nDriver = DirectX\n"))
        // Already DirectX: left alone, nothing logged.
        #expect(GameSettingsFix.apply(program: program) == nil)
    }

    @Test func onlyTheDriverLineChanges() {
        let game = "# Edit at your own risk!\r\n\r\n# Graphics\r\nDriver = OpenGL\r\nResolution = 3024x1964\r\n"
        #expect(GameSettingsFix.withDirectX(game) == "# Edit at your own risk!\r\n\r\n# Graphics\r\nDriver = DirectX\r\nResolution = 3024x1964\r\n")
        #expect(GameSettingsFix.withDirectX("Language = en") == "Language = en\nDriver = DirectX\n")
        #expect(GameSettingsFix.withDirectX("# Driver = OpenGL\nDriver=DirectX\n") == nil)
    }

    @Test func otherGamesAreNotTouched() {
        let dir = TempDir()
        dir.write("Game/Game.exe", PEFixture.make())
        #expect(GameSettingsFix.apply(program: dir.url.appendingPathComponent("Game/Game.exe")) == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.url.appendingPathComponent("Game/options.ini").path))
    }
}
