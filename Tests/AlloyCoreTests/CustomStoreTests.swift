import Foundation
import Testing
@testable import AlloyCore

struct CustomStoreTests {
    @Test func needsANameAndAnHTTPSLinkOrInstallerFile() {
        let link = URL(string: "https://example.com/setup.exe")!
        #expect(CustomStore.problem(name: " ", source: .link(link)) != nil)
        #expect(CustomStore.problem(name: "itch.io", source: nil) != nil)
        #expect(CustomStore.problem(name: "itch.io", source: .link(link)) == nil)
        #expect(CustomStore.problem(name: "a/b", source: .link(link)) != nil)
        #expect(CustomStore.link(from: "http://example.com/setup.exe") == nil)
        #expect(CustomStore.link(from: "  https://example.com/setup.exe ") == link)
        #expect(CustomStore.problem(name: "Store", source: .file(URL(fileURLWithPath: "/tmp/notes.txt"))) != nil)
    }

    @Test func recognisesWindowsInstallersByTheirFirstBytes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("a.exe"), msi = dir.appendingPathComponent("b.msi"), html = dir.appendingPathComponent("c.exe")
        try Data([0x4D, 0x5A, 0x90, 0x00]).write(to: exe)
        try Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0]).write(to: msi)
        try Data("<html>".utf8).write(to: html)
        #expect(CustomStore.looksLikeInstaller(exe))
        #expect(CustomStore.looksLikeInstaller(msi))
        #expect(!CustomStore.looksLikeInstaller(html))
    }

    @Test func downloadNamesAreSafeAndKeepAnInstallerExtension() {
        let link = URL(string: "https://example.com/download?id=4")!
        #expect(CustomStore.fileName(suggested: "../../evil.exe", link: link, isMSI: false) == ".._.._evil.exe")
        #expect(CustomStore.fileName(suggested: nil, link: link, isMSI: true) == "download.msi")
        #expect(CustomStore.fileName(suggested: "Store Setup.exe", link: link, isMSI: false) == "Store Setup.exe")
    }
}
