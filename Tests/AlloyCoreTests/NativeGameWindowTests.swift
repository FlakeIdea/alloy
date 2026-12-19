import Foundation
import Testing
@testable import AlloyCore

@Suite struct NativeGameWindowTests {
    @Test func readsModePerExecutableFromUserRegistry() {
        let reg = """
        WINE REGISTRY Version 2

        [Software\\\\Wine\\\\AppDefaults\\\\Risk of Rain 2.exe\\\\Mac Driver] 1700000000
        "NativeGameWindow"="free"

        [Software\\\\Wine\\\\AppDefaults\\\\OtherGame.exe\\\\Mac Driver] 1700000000
        "NativeGameWindow"="y"
        """

        #expect(NativeGameWindow.isSet(.freeCursor, for: "Risk of Rain 2.exe", userRegistry: reg))
        #expect(!NativeGameWindow.isSet(.native, for: "Risk of Rain 2.exe", userRegistry: reg))
        #expect(NativeGameWindow.isSet(.native, for: "othergame.exe", userRegistry: reg))
        #expect(NativeGameWindow.isSet(.standard, for: "Unconfigured.exe", userRegistry: reg))
        #expect(!NativeGameWindow.isSet(.native, for: "Unconfigured.exe", userRegistry: reg))
    }

    @Test func buildsPerExecutableRegAddCommand() {
        let launch = LaunchCommand(executable: URL(fileURLWithPath: "/wine/bin/wine"),
                                   arguments: ["game.exe"],
                                   environment: ["WINEPREFIX": "/tmp/prefix"])
        let cmd = NativeGameWindow.command(mode: .freeCursor, for: "Risk of Rain 2.exe", like: launch)
        #expect(cmd.executable == launch.executable)
        #expect(cmd.environment == launch.environment)
        #expect(cmd.arguments == [
            "reg", "add", #"HKCU\Software\Wine\AppDefaults\Risk of Rain 2.exe\Mac Driver"#,
            "/v", "NativeGameWindow", "/t", "REG_SZ", "/d", "free", "/f"
        ])
    }

    @Test func gameDecodesDefaultAndRoundTripsNativeGameWindow() throws {
        var game = Game(name: "Test", folder: URL(fileURLWithPath: "/games/test"), executableRelativePath: "test.exe")
        #expect(game.nativeGameWindow == .standard)

        game.nativeGameWindow = .freeCursor
        let data = try JSONEncoder().encode(game)
        let decoded = try JSONDecoder().decode(Game.self, from: data)
        #expect(decoded.nativeGameWindow == .freeCursor)

        // Older library.json entries without `nativeGameWindow` default cleanly to `.standard`.
        var raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        raw.removeValue(forKey: "nativeGameWindow")
        let legacyData = try JSONSerialization.data(withJSONObject: raw)
        let legacyDecoded = try JSONDecoder().decode(Game.self, from: legacyData)
        #expect(legacyDecoded.nativeGameWindow == .standard)
    }

    @Test func capabilityReflectsRuntimeNativeWindowSupport() {
        let backend = WineBackend()
        let plain = WineRuntime(kind: .custom, wineBinary: URL(fileURLWithPath: "/w/bin/wine"),
                                root: URL(fileURLWithPath: "/w"), hasNativeGameWindowOption: false)
        let patched = WineRuntime(kind: .custom, wineBinary: URL(fileURLWithPath: "/w/bin/wine"),
                                  root: URL(fileURLWithPath: "/w"), hasNativeGameWindowOption: true)
        #expect(!backend.capabilities(of: plain).nativeGameWindow)
        #expect(backend.capabilities(of: patched).nativeGameWindow)
    }

    @Test func wineBackendDetectsUTF16NativeGameWindowInWinemac() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("alloy-ngw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin")
        let unix = root.appendingPathComponent("lib/wine/x86_64-unix")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unix, withIntermediateDirectories: true)
        let wine = bin.appendingPathComponent("wine")
        try Data("#!/bin/sh\n".utf8).write(to: wine)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)

        let backend = WineBackend(versionProbe: { _ in "wine-11.0" })
        try Data("plain winemac".utf8).write(to: unix.appendingPathComponent("winemac.so"))
        #expect(!backend.makeRuntime(kind: .custom, binary: wine, root: root).hasNativeGameWindowOption)

        var patchedBytes = Data("winemac ".utf8)
        patchedBytes.append(contentsOf: NativeGameWindow.valueName.utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] })
        try patchedBytes.write(to: unix.appendingPathComponent("winemac.so"))
        #expect(backend.makeRuntime(kind: .custom, binary: wine, root: root).hasNativeGameWindowOption)
    }
}
