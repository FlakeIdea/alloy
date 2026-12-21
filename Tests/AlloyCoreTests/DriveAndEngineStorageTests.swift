import Foundation
import Testing
@testable import AlloyCore

@Suite struct DriveCheckTests {
    let ssd = DriveCheck.Facts(volumeName: "Fast", isInternal: false, format: "apfs")

    @Test func theVerdictFollowsFormatKindAndSpeed() {
        #expect(DriveCheck.verdict(facts: ssd, speed: .init(writeMBps: 600, seekMs: 0.2)) == .fine)
        #expect(DriveCheck.verdict(facts: ssd, speed: .init(writeMBps: 110, seekMs: 9)) == .hardDisk)
        #expect(DriveCheck.verdict(facts: ssd, speed: .init(writeMBps: 30, seekMs: 0.4)) == .slowConnection)
        var disk = ssd; disk.rotational = true
        #expect(DriveCheck.verdict(facts: disk, speed: nil) == .hardDisk)
        // The Mac's own drive isn't measured.
        #expect(DriveCheck.verdict(facts: .init(volumeName: "Macintosh HD", isInternal: true, format: "apfs", rotational: false), speed: nil) == .fine)
    }

    @Test func drivesThatCannotHoldAlloyAreRefused() {
        var d = ssd; d.format = "exfat"
        #expect(DriveCheck.verdict(facts: d, speed: nil) == .wrongFormat("ExFAT"))
        #expect(DriveCheck.verdict(facts: d, speed: nil).refuses)
        d = ssd; d.caseSensitive = true
        #expect(DriveCheck.verdict(facts: d, speed: nil) == .caseSensitive)
        d = ssd; d.isLocal = false
        #expect(DriveCheck.verdict(facts: d, speed: nil) == .network)
        #expect(DriveCheck.Verdict.network.warns && DriveCheck.Verdict.hardDisk.warns && DriveCheck.Verdict.tooSlow.warns)
        #expect(!DriveCheck.Verdict.fine.warns && !DriveCheck.Verdict.fine.refuses)
    }

    @Test func theWordsNameTheDriveAndWhatGoesOnIt() {
        let text = DriveCheck.explanation(.hardDisk, name: "Backup", what: "Alloy's game engine")
        #expect(text.contains("“Backup”") && text.contains("hard disk") && text.contains("Alloy's game engine"))
        #expect(DriveCheck.label(.hardDisk).contains("not recommended"))
    }

    @Test func thisMacsOwnDiskIsReadWithoutWritingAnything() throws {
        let report = try #require(DriveCheck.inspect(FileManager.default.temporaryDirectory))
        #expect(report.facts.format == "apfs" || report.facts.format == "hfs")
        if report.facts.isInternal { #expect(report.speed == nil) }
    }
}

@Suite struct EngineStorageTests {
    let fm = FileManager.default
    func scratch() throws -> URL {
        let dir = fm.temporaryDirectory.appendingPathComponent("alloy-engine-storage-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func enginesMoveAwayAndBackWithALinkInBetween() throws {
        let root = try scratch(); defer { try? fm.removeItem(at: root) }
        let runtimes = root.appendingPathComponent("Alloy/Runtimes")
        try fm.createDirectory(at: runtimes.appendingPathComponent("engine-1/wine/bin"), withIntermediateDirectories: true)
        try Data("wine".utf8).write(to: runtimes.appendingPathComponent("engine-1/wine/bin/wine"))
        try fm.createSymbolicLink(atPath: runtimes.appendingPathComponent("engine-1/wine/bin/wine64").path, withDestinationPath: "wine")
        let destination = EngineStorage.destination(for: root.appendingPathComponent("Drive"))
        #expect(destination.lastPathComponent == "Alloy Engine")
        #expect(EngineStorage.problem(moving: runtimes, to: destination, needed: 4) == nil)

        try EngineStorage.move(runtimes, to: destination)
        #expect(EngineStorage.movedTo(runtimes)?.resolvingSymlinksInPath().path == destination.resolvingSymlinksInPath().path)
        // The old path still reads the engine, through the link; links inside stay links.
        #expect(try String(contentsOf: runtimes.appendingPathComponent("engine-1/wine/bin/wine"), encoding: .utf8) == "wine")
        #expect(try fm.destinationOfSymbolicLink(atPath: destination.appendingPathComponent("engine-1/wine/bin/wine64").path) == "wine")
        #expect(EngineStorage.problem(moving: runtimes, to: destination, needed: 4) == .same)
        #expect(EngineStorage.missingDisk(runtimes) == nil)

        try EngineStorage.move(runtimes, to: runtimes)
        #expect(EngineStorage.movedTo(runtimes) == nil)
        #expect(try String(contentsOf: runtimes.appendingPathComponent("engine-1/wine/bin/wine"), encoding: .utf8) == "wine")
        #expect(!fm.fileExists(atPath: destination.path))
        #expect(try fm.contentsOfDirectory(atPath: runtimes.deletingLastPathComponent().path) == ["Runtimes"])
    }

    @Test func aDriveThatIsGoneIsNamedAndNothingIsInstalledIntoTheLink() throws {
        let root = try scratch(); defer { try? fm.removeItem(at: root) }
        let runtimes = root.appendingPathComponent("Runtimes")
        try fm.createSymbolicLink(atPath: runtimes.path, withDestinationPath: "/Volumes/Not Connected 1220/Alloy Engine")
        #expect(EngineStorage.missingDisk(runtimes) == "Not Connected 1220")
        #expect(EngineStorage.problem(moving: runtimes, to: root.appendingPathComponent("x/Alloy Engine"), needed: 0) == .driveMissing("Not Connected 1220"))
    }

    @Test func beforeAnyEngineIsInstalledTheLinkIsSimplyMade() throws {
        let root = try scratch(); defer { try? fm.removeItem(at: root) }
        let runtimes = root.appendingPathComponent("Alloy/Runtimes")
        let destination = root.appendingPathComponent("Drive/Alloy Engine")
        try EngineStorage.move(runtimes, to: destination)
        #expect(EngineStorage.movedTo(runtimes) != nil && fm.fileExists(atPath: destination.path))
        // A folder with engines in it is never taken over.
        try Data().write(to: destination.appendingPathComponent("something"))
        #expect(EngineStorage.problem(moving: root.appendingPathComponent("Other/Runtimes"), to: destination, needed: 0) == .alreadyThere)
    }

    @Test func aLinkedEnginesFolderStillListsAndAcceptsEngines() throws {
        let root = try scratch(); defer { try? fm.removeItem(at: root) }
        let real = root.appendingPathComponent("Drive/Alloy Engine")
        try fm.createDirectory(at: real.appendingPathComponent("engine-1/wine/bin"), withIntermediateDirectories: true)
        try Data().write(to: real.appendingPathComponent("engine-1/wine/bin/wine"))
        try fm.createSymbolicLink(atPath: real.appendingPathComponent("engine-1/wine/bin/wine64").path, withDestinationPath: "wine")
        try fm.createSymbolicLink(atPath: real.appendingPathComponent("engine-1/wine/bin/out").path, withDestinationPath: "/usr/bin/true")
        let runtimes = root.appendingPathComponent("Runtimes")
        try fm.createSymbolicLink(at: runtimes, withDestinationURL: real)
        // Each engine is listed under Alloy's own path, not the drive's.
        #expect(EngineStorage.folders(in: runtimes).map(\.path) == [runtimes.appendingPathComponent("engine-1").path])
        // A link inside a package is judged from its real folder: one that stays inside passes, one that leaves is named.
        #expect(RuntimeInstaller.linkEscaping(runtimes.appendingPathComponent("engine-1"), fileManager: fm)?.hasPrefix("out") == true)
        try fm.removeItem(at: real.appendingPathComponent("engine-1/wine/bin/out"))
        #expect(RuntimeInstaller.linkEscaping(runtimes.appendingPathComponent("engine-1"), fileManager: fm) == nil)
    }
}
