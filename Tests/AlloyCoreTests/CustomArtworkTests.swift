import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import AlloyCore

/// A player's own cover and background (report 21 Dec: picked pictures seemed to do nothing, with no message).
@Suite struct CustomArtworkTests {
    private func png(_ url: URL, width: Int, height: Int) {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test func picturesAreCheckedAndCopiedIntoAlloysFolder() throws {
        let dir = TempDir(), support = TempDir()
        let picked = dir.url.appendingPathComponent("my cover.png")
        png(picked, width: 600, height: 900)
        let id = UUID()
        let first = try CustomArtwork.importImage(picked, kind: .cover, gameID: id, supportDirectory: support.url,
                                                  now: Date(timeIntervalSince1970: 1)).get()
        #expect(FileManager.default.fileExists(atPath: first.path))
        #expect(first.deletingLastPathComponent().standardizedFileURL == OnlineArtwork.folder(for: id, supportDirectory: support.url).standardizedFileURL)
        #expect(CustomArtwork.isAlloysCopy(first, gameID: id, supportDirectory: support.url))
        #expect(!CustomArtwork.isAlloysCopy(picked, gameID: id, supportDirectory: support.url))
        // The person's file stays where it was; a game keeps its cover when the original is deleted.
        try FileManager.default.removeItem(at: picked)
        #expect(FileManager.default.fileExists(atPath: first.path))

        // A new pick gets a new name (no stale picture from memory) and replaces only Alloy's earlier copy.
        let again = dir.url.appendingPathComponent("another.png"); png(again, width: 640, height: 960)
        let second = try CustomArtwork.importImage(again, kind: .cover, gameID: id, supportDirectory: support.url,
                                                   now: Date(timeIntervalSince1970: 2)).get()
        #expect(second != first)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        let background = try CustomArtwork.importImage(again, kind: .background, gameID: id, supportDirectory: support.url).get()
        #expect(FileManager.default.fileExists(atPath: second.path))
        CustomArtwork.remove(.cover, gameID: id, supportDirectory: support.url)
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: background.path))
        #expect(FileManager.default.fileExists(atPath: again.path))
    }

    @Test func unusableFilesSayWhy() {
        let dir = TempDir(), support = TempDir()
        let text = dir.url.appendingPathComponent("notes.png")
        dir.write("notes.png", Data("not a picture".utf8))
        #expect(CustomArtwork.importImage(text, kind: .cover, gameID: UUID(), supportDirectory: support.url) == .failure(.notAnImage))
        let tiny = dir.url.appendingPathComponent("tiny.png"); png(tiny, width: 16, height: 16)
        #expect(CustomArtwork.check(tiny).isFailure(.tooSmall(width: 16, height: 16)))
        let gone = dir.url.appendingPathComponent("gone.png")
        #expect(CustomArtwork.check(gone).isFailure(.unreadable))
        for failure in [CustomArtwork.Failure.unreadable, .notAnImage, .tooLarge(megabytes: 90), .tooSmall(width: 1, height: 1)] {
            #expect(!(failure.errorDescription ?? "").isEmpty)
        }
    }

    /// The background was always Steam's when the game had Steam art: the person's own now wins.
    @Test func ownBackgroundWinsAndOldLibrariesStillLoad() throws {
        var game = Game(name: "Test", folder: URL(fileURLWithPath: "/tmp/test"), executableRelativePath: "game.exe")
        let hero = URL(fileURLWithPath: "/tmp/hero.png")
        game.heroArtwork = hero
        #expect(CoverArt.images(for: game, prefix: nil).hero == hero)
        // A library saved by 3.0.2 has no heroArtwork.
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(game)) as! [String: Any]
        json["heroArtwork"] = nil
        let old = try JSONDecoder().decode(Game.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.heroArtwork == nil)
        let round = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(game))
        #expect(round.heroArtwork == hero)
    }
}

private extension Result where Failure == CustomArtwork.Failure {
    func isFailure(_ expected: CustomArtwork.Failure) -> Bool {
        if case .failure(let f) = self { return f == expected }
        return false
    }
}
