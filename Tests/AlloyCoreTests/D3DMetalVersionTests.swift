import Foundation
import Testing
@testable import AlloyCore

/// D3DMetal's version numbers as Apple writes them, and when Alloy offers Apple's newer D3DMetal (4.0 beta 4).
@Suite struct D3DMetalVersionTests {
    @Test func readsApplesNumbers() {
        #expect(D3DMetalVersion("4.0b4") == D3DMetalVersion(major: 4, minor: 0, beta: 4))
        #expect(D3DMetalVersion("4.0 beta 4") == D3DMetalVersion(major: 4, minor: 0, beta: 4))
        #expect(D3DMetalVersion("3.0") == D3DMetalVersion(major: 3))
        #expect(D3DMetalVersion("2.1.1")?.patch == 1)
        #expect(D3DMetalVersion("") == nil)
        #expect(D3DMetalVersion("unknown") == nil)
        #expect(D3DMetalVersion("4.0b") == nil)
        #expect(D3DMetalVersion(nil) == nil)
    }

    @Test func aReleaseComesAfterItsBetas() {
        let order = ["3.0", "4.0b3", "4.0b4", "4.0", "4.1b1", "4.1"].compactMap { D3DMetalVersion($0) }
        #expect(order.count == 6)
        #expect(order == order.sorted())
        #expect(D3DMetalVersion.isOlder("4.0b4", than: "4.0"))
        #expect(!D3DMetalVersion.isOlder("4.0", than: "4.0b4"))
        #expect(D3DMetalVersion.isOlder(nil, than: "3.0"))
        #expect(!D3DMetalVersion.isOlder("3.0", than: nil))
    }

    @Test func showsBetasInWords() {
        #expect(D3DMetalVersion.display("4.0b4") == "4.0 beta 4")
        #expect(D3DMetalVersion.display("3.0") == "3.0")
        #expect(D3DMetalVersion.display("odd") == "odd")
        #expect(D3DMetalVersion.display(nil) == nil)
        #expect(D3DMetalVersion.recommended.description == "4.0 beta 4")
    }

    @Test func offersBeta4WhereItIsNewerAndRunsOnTheMac() {
        #expect(D3DMetalVersion.offersRecommended(over: nil, macOSMajor: 27))
        #expect(D3DMetalVersion.offersRecommended(over: "3.0", macOSMajor: 15))
        #expect(D3DMetalVersion.offersRecommended(over: "4.0b3", macOSMajor: 26))
        #expect(!D3DMetalVersion.offersRecommended(over: "4.0b4", macOSMajor: 27))
        #expect(!D3DMetalVersion.offersRecommended(over: "4.0", macOSMajor: 27))
        // Apple's Read Me: 4.0 beta 4 runs on macOS 15 or later only.
        #expect(!D3DMetalVersion.offersRecommended(over: "3.0", macOSMajor: 14))
        #expect(!D3DMetalVersion.offersRecommended(over: nil, macOSMajor: 14))
        // A version Alloy can't read isn't second-guessed.
        #expect(!D3DMetalVersion.offersRecommended(over: "", macOSMajor: 27))
    }

    func keepFakeD3DMetal(_ version: String, in support: TempDir) {
        let lib = "D3DMetal/\(PrefixManager.slug(version))/lib/external"
        let plist = try! PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version],
                                                        format: .xml, options: 0)
        support.write("\(lib)/D3DMetal.framework/Versions/A/Resources/Info.plist", plist)
        support.write("\(lib)/libd3dshared.dylib", Data("shared".utf8))
    }

    @Test func theNewestKeptCopyIsTheReleaseNotItsBeta() {
        let support = TempDir()
        for version in ["3.0", "4.0b4", "4.0"] { keepFakeD3DMetal(version, in: support) }
        #expect(D3DMetalImporter.keptCopy(supportDirectory: support.url)?.version == "4.0")
        let older = TempDir()
        for version in ["3.0", "4.0b4"] { keepFakeD3DMetal(version, in: older) }
        #expect(D3DMetalImporter.keptCopy(supportDirectory: older.url)?.version == "4.0b4")
    }
}
