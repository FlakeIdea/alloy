import Foundation
import Testing
@testable import AlloyCore

/// "Add to Applications" (players' suggestion, 18 Dec): a game's own app that starts it in Alloy.
@Suite struct GameShortcutTests {
    let bundleID = "in.co.flake.Alloy.test"
    /// Tests delete instead of using the Trash, so nothing lands in the Trash of the Mac running them.
    let delete: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shortcut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func linksOnlyEverStartAGameByItsID() {
        let id = UUID()
        let link = GameShortcut.link(for: id, scheme: "alloy")
        #expect(link.absoluteString == "alloy://play/\(id.uuidString)")
        #expect(GameShortcut.gameID(in: link, scheme: "alloy") == id)
        #expect(GameShortcut.gameID(in: URL(string: "ALLOY://PLAY/\(id.uuidString.lowercased())")!, scheme: "alloy") == id)
        // Another Alloy's links, other actions, extra parts and non-ids are ignored.
        #expect(GameShortcut.gameID(in: link, scheme: "alloy-test") == nil)
        for other in ["alloy://stop/\(id.uuidString)", "alloy://play/\(id.uuidString)/x", "alloy://play/\(id.uuidString)?run=1",
                      "alloy://play/not-an-id", "alloy://play/", "alloy://user@play/\(id.uuidString)", "https://play/\(id.uuidString)"] {
            #expect(GameShortcut.gameID(in: URL(string: other)!, scheme: "alloy") == nil, "\(other)")
        }
    }

    @Test func fileNamesAreSafeInFinder() {
        #expect(GameShortcut.fileName(for: "Baldur's Gate 3") == "Baldur's Gate 3.app")
        #expect(GameShortcut.fileName(for: "Half-Life 2: Episode One") == "Half-Life 2  Episode One.app".replacingOccurrences(of: "  ", with: " "))
        #expect(GameShortcut.fileName(for: "AC/DC\nLive") == "AC DC Live.app")
        #expect(GameShortcut.fileName(for: "..hidden") == "hidden.app")
        #expect(GameShortcut.fileName(for: "   ") == "Game.app")
        #expect(GameShortcut.fileName(for: String(repeating: "x", count: 200)).count == 84)
        #expect(GameShortcut.fileName(for: "Steam", suffix: " (Alloy)") == "Steam (Alloy).app")
    }

    @Test func theShortcutOpensItsGameInAlloyAndCarriesNoNameInItsScript() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let game = Game(name: "It's $(touch x) `Game`", folder: URL(fileURLWithPath: "/tmp/g"), executableRelativePath: "g.exe")
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let app = try GameShortcut.make(for: game, in: dir, appBundleID: bundleID, scheme: "alloy-test", iconPNGs: [("ic07", png)])
        #expect(app.lastPathComponent == "It's $(touch x) `Game`.app")
        let info = try #require(NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any])
        #expect(info["CFBundleIdentifier"] as? String == "\(bundleID).shortcut.\(game.id.uuidString.lowercased())")
        #expect(info["CFBundleDisplayName"] as? String == game.name)
        #expect(info["CFBundlePackageType"] as? String == "APPL")
        #expect(info["LSUIElement"] as? Bool == true)
        #expect(info["CFBundleIconFile"] as? String == "AppIcon")
        #expect(info[GameShortcut.marker] as? String == game.id.uuidString)
        let scriptURL = app.appendingPathComponent("Contents/MacOS/\(try #require(info["CFBundleExecutable"] as? String))")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        #expect(script.hasPrefix("#!/bin/sh\n"))
        // -g: Alloy isn't brought forward; it stays out of sight while the game starts (21 Dec).
        #expect(script.contains("exec /usr/bin/open -g -b '\(bundleID)' 'alloy-test://play/\(game.id.uuidString)'"))
        #expect(!script.contains("touch"))
        let mode = try FileManager.default.attributesOfItem(atPath: scriptURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
        // The icon file: "icns", its length, then the PNG under its type.
        let icns = try Data(contentsOf: app.appendingPathComponent("Contents/Resources/AppIcon.icns"))
        #expect(icns.prefix(4) == Data("icns".utf8))
        #expect(icns.count == 8 + 8 + png.count)
        #expect(Array(icns[4..<8]) == [0, 0, 0, UInt8(icns.count)])
        #expect(icns[8..<12] == Data("ic07".utf8))
        #expect(icns.suffix(png.count) == png)
        // Found again, and found after the game is renamed.
        #expect(GameShortcut.existing(for: game, appBundleID: bundleID, in: [dir]) == app)
        // Made again with a new look: a new icon file name, so Finder and the Dock don't keep the old picture.
        let again = try GameShortcut.make(for: game, in: dir, appBundleID: bundleID, scheme: "alloy-test", iconPNGs: [("ic07", png)],
                                          iconName: "AppIcon-1766300000000", trash: { try FileManager.default.removeItem(at: $0) })
        let infoAgain = try #require(NSDictionary(contentsOf: again.appendingPathComponent("Contents/Info.plist")) as? [String: Any])
        #expect(infoAgain["CFBundleIconFile"] as? String == "AppIcon-1766300000000")
        #expect(FileManager.default.fileExists(atPath: again.appendingPathComponent("Contents/Resources/AppIcon-1766300000000.icns").path))
        #expect(!FileManager.default.fileExists(atPath: again.appendingPathComponent("Contents/Resources/AppIcon.icns").path))
        var renamed = game; renamed.name = "New Name"
        #expect(GameShortcut.existing(for: renamed, appBundleID: bundleID, in: [dir]) == app)
        // Alloy's own shortcuts and Alloy Test's never mix.
        #expect(GameShortcut.existing(for: game, appBundleID: "in.co.flake.Alloy", in: [dir]) == nil)
    }

    @Test func anAppAlloyDidntMakeIsNeverReplaced() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let other = dir.appendingPathComponent("Steam.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("<plist/>".utf8).write(to: other.appendingPathComponent("Info.plist"))
        let game = Game(name: "Steam", folder: URL(fileURLWithPath: "/tmp/s"), executableRelativePath: "steam.exe")
        let app = try GameShortcut.make(for: game, in: dir, appBundleID: bundleID, scheme: "alloy", trash: delete)
        #expect(app.lastPathComponent == "Steam (Alloy).app")
        #expect(FileManager.default.fileExists(atPath: other.appendingPathComponent("Info.plist").path))
        #expect(GameShortcut.existing(for: game, appBundleID: bundleID, in: [dir]) == app)
    }

    @Test func makingItAgainReplacesTheOldOneAndRemovingTakesOnlyAlloysApps() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        var game = Game(name: "Old Name", folder: URL(fileURLWithPath: "/tmp/g"), executableRelativePath: "g.exe")
        let first = try GameShortcut.make(for: game, in: dir, appBundleID: bundleID, scheme: "alloy", trash: delete)
        game.name = "New Name"
        let second = try GameShortcut.make(for: game, in: dir, appBundleID: bundleID, scheme: "alloy", trash: delete)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        let otherGame = Game(name: "Other", folder: URL(fileURLWithPath: "/tmp/o"), executableRelativePath: "o.exe")
        let kept = try GameShortcut.make(for: otherGame, in: dir, appBundleID: bundleID, scheme: "alloy", trash: delete)
        #expect(GameShortcut.remove(for: game, appBundleID: bundleID, in: [dir], trash: delete) == 1)
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: kept.path))
        // Nothing half-built is left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") }.isEmpty)
    }

    @Test func theFolderIsApplicationsWhenWritableElseTheHomeOne() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let system = dir.appendingPathComponent("Applications", isDirectory: true)
        let home = dir.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        #expect(GameShortcut.folder(system: system, home: home) == system)
        #expect(GameShortcut.folders(system: system, home: home).first == system)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: system.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: system.path) }
        #expect(GameShortcut.folder(system: system, home: home) == home.appendingPathComponent("Applications", isDirectory: true))
    }
}
