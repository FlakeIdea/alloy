import Foundation
import Testing
@testable import AlloyCore

@Suite struct DriveLinksTests {
    @Test func otherVolumesAreRemovedAndTheRestStays() throws {
        let dir = TempDir()
        let devices = dir.url.appendingPathComponent("dosdevices")
        let fm = FileManager.default
        try fm.createDirectory(at: devices, withIntermediateDirectories: true)
        func link(_ name: String, _ target: String) throws { try fm.createSymbolicLink(atPath: devices.appendingPathComponent(name).path, withDestinationPath: target) }
        try link("c:", "../drive_c"); try link("z:", "/")
        try link("d:", "/Volumes/Backup Drive"); try link("d::", "/dev/rdisk6s2")
        try link("e:", "/Volumes/Games"); try link("e::", "/dev/rdisk5s2")
        try link("f:", "/Users/Shared/somewhere")
        let removed = DriveLinks.removeOtherVolumes(in: dir.url, keeping: URL(fileURLWithPath: "/Volumes/Games/Steam/game"))
        #expect(removed == ["d:"])
        let left = try fm.contentsOfDirectory(atPath: devices.path).sorted()
        #expect(left == ["c:", "e:", "e::", "f:", "z:"])
    }

    @Test func onlyApplesToolkitImagesAreLookedInto() {
        #expect(D3DMetalImporter.isToolkitVolume(named: "Game Porting Toolkit-1.1"))
        #expect(D3DMetalImporter.isToolkitVolume(named: "Evaluation environment for Windows games 3.0"))
        #expect(!D3DMetalImporter.isToolkitVolume(named: "Backup Drive"))
        #expect(!D3DMetalImporter.isToolkitVolume(named: "Games"))
    }
}
