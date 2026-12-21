import Foundation
import Testing
@testable import AlloyCore

@Suite struct WindowsFontLinksTests {
    private let fm = FileManager.default

    /// An environment with C:\windows, and a stand-in for the Mac's font folder holding Arial and Verdana only.
    private func setUp(_ dir: TempDir) throws -> (prefix: URL, mac: URL) {
        let prefix = dir.url.appendingPathComponent("prefix")
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/windows"), withIntermediateDirectories: true)
        let mac = dir.url.appendingPathComponent("Supplemental")
        try fm.createDirectory(at: mac, withIntermediateDirectories: true)
        for name in ["Arial.ttf", "Arial Bold.ttf", "Verdana.ttf"] {
            try Data("font".utf8).write(to: mac.appendingPathComponent(name))
        }
        return (prefix, mac)
    }

    @Test func theMacsFontsAreLinkedUnderTheirWindowsNames() throws {
        let dir = TempDir()
        let (prefix, mac) = try setUp(dir)
        let linked = WindowsFontLinks.link(in: prefix, macFonts: mac)
        #expect(linked == ["arial.ttf", "arialbd.ttf", "verdana.ttf"])
        let folder = prefix.appendingPathComponent("drive_c/windows/Fonts")
        #expect(try fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("arial.ttf").path)
                == mac.appendingPathComponent("Arial.ttf").path)
        // Fonts the Mac doesn't have are left out; a second start changes nothing.
        #expect(!fm.fileExists(atPath: folder.appendingPathComponent("times.ttf").path))
        #expect(WindowsFontLinks.link(in: prefix, macFonts: mac).isEmpty)
    }

    @Test func aGamesOwnFontFileStays() throws {
        let dir = TempDir()
        let (prefix, mac) = try setUp(dir)
        let folder = prefix.appendingPathComponent("drive_c/windows/Fonts")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("the game's own Arial".utf8).write(to: folder.appendingPathComponent("arial.ttf"))
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("arialbd.ttf").path, withDestinationPath: "/elsewhere/arialbd.ttf")
        let linked = WindowsFontLinks.link(in: prefix, macFonts: mac)
        #expect(linked == ["verdana.ttf"])
        #expect(try String(contentsOf: folder.appendingPathComponent("arial.ttf"), encoding: .utf8) == "the game's own Arial")
        #expect(try fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("arialbd.ttf").path) == "/elsewhere/arialbd.ttf")
    }

    @Test func aLinkWhoseMacFontIsGoneIsRedoneOrRemoved() throws {
        let dir = TempDir()
        let (prefix, mac) = try setUp(dir)
        WindowsFontLinks.link(in: prefix, macFonts: mac)
        try fm.removeItem(at: mac.appendingPathComponent("Verdana.ttf"))
        #expect(WindowsFontLinks.link(in: prefix, macFonts: mac).isEmpty)
        let folder = prefix.appendingPathComponent("drive_c/windows/Fonts")
        #expect((try? fm.attributesOfItem(atPath: folder.appendingPathComponent("verdana.ttf").path)) == nil)
        #expect(fm.fileExists(atPath: folder.appendingPathComponent("arial.ttf").path))
    }

    @Test func nothingIsDoneOutsideAFinishedEnvironment() throws {
        let dir = TempDir()
        let (_, mac) = try setUp(dir)
        // No C:\windows yet: nothing made.
        let empty = dir.url.appendingPathComponent("new")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(WindowsFontLinks.link(in: empty, macFonts: mac).isEmpty)
        #expect(!fm.fileExists(atPath: empty.appendingPathComponent("drive_c").path))
        // A Fonts folder that is a link to somewhere else is not written through.
        let prefix = dir.url.appendingPathComponent("linked")
        try fm.createDirectory(at: prefix.appendingPathComponent("drive_c/windows"), withIntermediateDirectories: true)
        let outside = dir.url.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: prefix.appendingPathComponent("drive_c/windows/Fonts").path, withDestinationPath: outside.path)
        #expect(WindowsFontLinks.link(in: prefix, macFonts: mac).isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @Test func windowsFontListNamesTheLinkedFiles() throws {
        let dir = TempDir()
        let (prefix, mac) = try setUp(dir)
        WindowsFontLinks.link(in: prefix, macFonts: mac)
        // Wine's list after it kept the Fonts folder's copies: the Mac's Arial entry is gone, nothing for the files.
        let before = """
            WINE REGISTRY Version 2

            [Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\Fonts] 1797643591
            #time=1dd8f57fa429d5a
            "Tahoma (TrueType)"="Z:\\\\System\\\\Library\\\\Fonts\\\\Supplemental\\\\Tahoma.ttf"
            """
        try before.write(to: prefix.appendingPathComponent("system.reg"), atomically: true, encoding: .utf8)
        #expect(!WindowsFontLinks.registryIsSet(in: prefix, macFonts: mac))

        let launch = LaunchCommand(executable: URL(fileURLWithPath: "/engine/wine/bin/wine"), arguments: ["game.exe"],
                                   environment: ["WINEPREFIX": prefix.path])
        let command = try #require(try WindowsFontLinks.registryCommand(like: launch, prefix: prefix, macFonts: mac))
        #expect(command.arguments == ["reg", "import", #"C:\windows\temp\alloy-fonts.reg"#])
        #expect(command.environment == launch.environment)
        let file = try String(contentsOf: prefix.appendingPathComponent("drive_c/windows/temp/alloy-fonts.reg"), encoding: .utf8)
        #expect(file.hasPrefix("REGEDIT4\r\n"))
        #expect(file.contains("[HKEY_CURRENT_USER\\Software\\Wine\\Fonts\\External Fonts]\r\n\"Arial (TrueType)\"=-\r\n"))
        #expect(file.contains("[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\Fonts]\r\n\"Arial (TrueType)\"=\"arial.ttf\"\r\n\"Arial Bold (TrueType)\"=\"arialbd.ttf\"\r\n\"Verdana (TrueType)\"=\"verdana.ttf\"\r\n"))
        #expect(file.contains("[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows\\CurrentVersion\\Fonts]\r\n"))
        #expect(!file.contains("times.ttf"))
        #expect(file.contains("[HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\r\n\"msi\"=\"builtin\"\r\n\"ole32\"=\"builtin\"\r\n\"oleaut32\"=\"builtin\"\r\n"))

        // After the import, as Wine saves it.
        let after = before + """

            "Arial (TrueType)"="arial.ttf"
            "Arial Bold (TrueType)"="arialbd.ttf"
            "Verdana (TrueType)"="verdana.ttf"
            """
        try after.write(to: prefix.appendingPathComponent("system.reg"), atomically: true, encoding: .utf8)
        #expect(WindowsFontLinks.registryIsSet(in: prefix, macFonts: mac))
    }

    @Test func noFontListChangeWithoutLinks() throws {
        let dir = TempDir()
        let (prefix, mac) = try setUp(dir)
        #expect(WindowsFontLinks.registryIsSet(in: prefix, macFonts: mac))
        let launch = LaunchCommand(executable: URL(fileURLWithPath: "/engine/wine/bin/wine"), arguments: [], environment: [:])
        #expect(try WindowsFontLinks.registryCommand(like: launch, prefix: prefix, macFonts: mac) == nil)
    }

    @Test func aCrossOverBottleIsNeverChanged() throws {
        let dir = TempDir()
        let mac = try setUp(dir).mac
        let bottle = dir.url.appendingPathComponent("Library/Application Support/CrossOver/Bottles/Steam")
        try fm.createDirectory(at: bottle.appendingPathComponent("drive_c/windows"), withIntermediateDirectories: true)
        #expect(WindowsFontLinks.link(in: bottle, macFonts: mac).isEmpty)
        #expect(!fm.fileExists(atPath: bottle.appendingPathComponent("drive_c/windows/Fonts").path))
        let launch = LaunchCommand(executable: URL(fileURLWithPath: "/engine/wine/bin/wine"), arguments: [], environment: [:])
        #expect(try WindowsFontLinks.registryCommand(like: launch, prefix: bottle, macFonts: mac) == nil)
    }

    @Test func everyWindowsNameIsUniqueAndLowerCase() {
        let names = WindowsFontLinks.fonts.map(\.windows)
        #expect(Set(names).count == names.count)
        #expect(names.allSatisfy { $0 == $0.lowercased() && $0.hasSuffix(".ttf") })
    }
}
