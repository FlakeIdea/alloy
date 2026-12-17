import Foundation
import Testing
@testable import AlloyCore

struct CrossOverSteamTests {
    func manifest(_ id: Int, _ name: String, installed: Bool = true) -> Data {
        Data("\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"\(name)\"\n\t\"StateFlags\"\t\t\"\(installed ? 4 : 1026)\"\n}\n".utf8)
    }

    func vdf(_ paths: [String]) -> String {
        "\"libraryfolders\"\n{\n" + paths.enumerated().map { i, p in
            "\t\"\(i)\"\n\t{\n\t\t\"path\"\t\t\"\(p.replacingOccurrences(of: #"\"#, with: #"\\"#))\"\n\t\t\"contentid\"\t\t\"\(7000000000000000000 + i)\"\n\t\t\"apps\"\n\t\t{\n\t\t}\n\t}\n"
        }.joined() + "}\n"
    }

    /// A bottle whose Steam has a game in its own folder and lists a second library on the Mac and one on a drive.
    func makeBottles(_ dir: TempDir) -> URL {
        let steam = "Bottles/Steam/drive_c/Program Files (x86)/Steam"
        dir.write("\(steam)/steam.exe", Data("MZ".utf8))
        dir.write("\(steam)/steamapps/appmanifest_1.acf", manifest(1, "Clair Obscur: Expedition 33"))
        dir.write("\(steam)/steamapps/appmanifest_228980.acf", manifest(228980, "Steamworks Common Redistributables"))
        dir.write("\(steam)/steamapps/appmanifest_2.acf", manifest(2, "Half Downloaded", installed: false))
        let other = dir.url.appendingPathComponent("CX Steam Library/SteamLibrary")
        dir.write("CX Steam Library/SteamLibrary/steamapps/appmanifest_3.acf", manifest(3, "Path of Exile 2"))
        dir.write("CX Steam Library/SteamLibrary/libraryfolder.vdf", Data("\"libraryfolder\"\n{\n\t\"contentid\"\t\t\"1234567890123456789\"\n}\n".utf8))
        dir.write("\(steam)/steamapps/libraryfolders.vdf", Data(vdf([#"C:\Program Files (x86)\Steam"#,
                                                                    "Z:" + other.path.replacingOccurrences(of: "/", with: #"\"#),
                                                                    #"E:\SteamLibrary"#]).utf8))
        // E: points at another disk: never read.
        let devices = dir.url.appendingPathComponent("Bottles/Steam/dosdevices")
        try! FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        try! FileManager.default.createSymbolicLink(atPath: devices.appendingPathComponent("e:").path, withDestinationPath: "/Volumes/Games")
        try! FileManager.default.createSymbolicLink(atPath: devices.appendingPathComponent("z:").path, withDestinationPath: "/")
        // A bottle without Steam.
        dir.write("Bottles/Office/drive_c/windows/win.ini", Data())
        return dir.url.appendingPathComponent("Bottles")
    }

    @Test func findsInstalledGamesOnThisDiskOnly() {
        let dir = TempDir()
        let found = CrossOverSteam.libraries(bottlesFolder: makeBottles(dir))
        #expect(found.map(\.games) == [["Clair Obscur: Expedition 33"], ["Path of Exile 2"]])
        #expect(found.allSatisfy { $0.bottle == "Steam" })
        #expect(!found.contains { $0.folder.path.hasPrefix("/Volumes") })
        #expect(CrossOverSteam.libraries(bottlesFolder: dir.url.appendingPathComponent("none")).isEmpty)
    }

    /// Another Wine app's prefix chosen by hand (FF7 Remake from NotProton, 17 Dec): its Steam and the library it lists
    /// are found without following the prefix's links; choosing the steamapps or common folder finds the same library.
    @Test func findsSteamGamesInAChosenWinePrefix() {
        let dir = TempDir()
        let bottles = makeBottles(dir)
        let prefix = bottles.appendingPathComponent("Steam")
        // A link out of the prefix (as Wine links Documents to the home folder) must not be walked.
        try! FileManager.default.createSymbolicLink(atPath: prefix.appendingPathComponent("drive_c/linked").path,
                                                    withDestinationPath: dir.url.appendingPathComponent("CX Steam Library").path)
        let found = CrossOverSteam.libraries(in: prefix)
        #expect(found.map(\.games) == [["Clair Obscur: Expedition 33"], ["Path of Exile 2"]])
        #expect(found.allSatisfy { $0.bottle == "Steam" })
        #expect(!found.contains { $0.folder.path.hasPrefix("/Volumes") })
        let apps = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps")
        #expect(CrossOverSteam.libraries(in: apps).first?.games == ["Clair Obscur: Expedition 33"])
        dir.write("Loose/SteamLibrary/steamapps/common/FF7R/game.exe", Data("MZ".utf8))
        dir.write("Loose/SteamLibrary/steamapps/appmanifest_1462040.acf", manifest(1462040, "FINAL FANTASY VII REMAKE INTERGRADE"))
        #expect(CrossOverSteam.libraries(in: dir.url.appendingPathComponent("Loose/SteamLibrary/steamapps/common")).map(\.games)
                == [["FINAL FANTASY VII REMAKE INTERGRADE"]])
        #expect(CrossOverSteam.libraries(in: dir.url.appendingPathComponent("Loose")).first?.bottle == "Loose")
        #expect(CrossOverSteam.libraries(in: dir.url.appendingPathComponent("Bottles/Office")).isEmpty)
    }

    @Test func addsEachLibraryOnceKeepingTheOldFile() throws {
        let dir = TempDir()
        let found = CrossOverSteam.libraries(bottlesFolder: makeBottles(dir))
        let alloySteam = dir.url.appendingPathComponent("Alloy/Steam")
        let original = vdf([#"C:\Program Files (x86)\Steam"#])
        dir.write("Alloy/Steam/steamapps/libraryfolders.vdf", Data(original.utf8))
        #expect(try CrossOverSteam.add(found, toSteamFolder: alloySteam) == 2)
        let file = alloySteam.appendingPathComponent("steamapps/libraryfolders.vdf")
        let text = try String(contentsOf: file, encoding: .utf8)
        let paths = SteamLibraryFolders.windowsPaths(inVDF: text)
        #expect(paths.count == 3)
        #expect(paths.dropFirst().allSatisfy { $0.hasPrefix("Z:\\") })
        #expect(text.contains("\t\"1\"\n") && text.contains("\t\"2\"\n"))
        #expect(text.contains("\"1234567890123456789\""))
        // The bottle's own Steam folder keeps the ID its Steam gave it (entry "0" of its list).
        #expect(text.contains("\"7000000000000000000\""))
        #expect(text.contains("\t\t\t\"3\"\t\t\"0\"\n") && text.contains("\t\t\t\"1\"\t\t\"0\"\n"))
        #expect(text.hasSuffix("}\n"))
        #expect(try String(contentsOf: file.appendingPathExtension("alloy-backup"), encoding: .utf8) == original)
        // Again: nothing to add, and Alloy's Steam reads the same games through its libraries.
        #expect(try CrossOverSteam.add(found, toSteamFolder: alloySteam) == 0)
        // Alloy's Steam then reads the games there: Z: is the Mac's own disk in Alloy's environments.
        let prefix = dir.url.appendingPathComponent("Alloy")
        let devices = prefix.appendingPathComponent("dosdevices")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: devices.appendingPathComponent("z:").path, withDestinationPath: "/")
        let libraries = SteamLibraryFolders.folders(steamFolder: alloySteam, prefix: prefix).map { $0.resolvingSymlinksInPath().path }
        #expect(found.allSatisfy { libraries.contains($0.folder.resolvingSymlinksInPath().path) })
    }

    @Test func needsSteamToHaveRunOnce() {
        let dir = TempDir()
        let found = CrossOverSteam.libraries(bottlesFolder: makeBottles(dir))
        #expect(throws: CrossOverSteam.AddError.steamNotSetUp) {
            try CrossOverSteam.add(found, toSteamFolder: dir.url.appendingPathComponent("NoSteam"))
        }
    }

    @Test func windowsPathUsesTheMacDisk() {
        #expect(CrossOverSteam.windowsPath(for: URL(fileURLWithPath: "/Users/a/Documents/CX Steam Library/SteamLibrary"))
                == #"Z:\Users\a\Documents\CX Steam Library\SteamLibrary"#)
    }
}
