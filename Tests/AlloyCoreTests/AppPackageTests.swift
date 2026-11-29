import Foundation
import Testing
@testable import AlloyCore

struct AppPackageTests {
    static func manifest(name: String = "Example.Tool", arch: String = "x64", entryPoint: String = "Windows.FullTrustApplication",
                         executable: String = "App\\Tool.exe", displayName: String = "Example Tool") -> Data {
        Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
                 xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10">
          <Identity Name="\(name)" Publisher="CN=Example Ltd, O=Example Ltd, C=GB" Version="1.2.3.0" ProcessorArchitecture="\(arch)"/>
          <Properties>
            <DisplayName>\(displayName)</DisplayName>
            <PublisherDisplayName>ms-resource:Publisher</PublisherDisplayName>
          </Properties>
          <Dependencies><PackageDependency Name="Microsoft.VCLibs.140.00.UWPDesktop" MinVersion="14.0.0.0"/></Dependencies>
          <Applications>
            <Application Id="App" Executable="\(executable)" EntryPoint="\(entryPoint)">
              <uap:VisualElements DisplayName="Example Tool"/>
            </Application>
          </Applications>
        </Package>
        """.utf8)
    }

    static func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("apppkg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func readsADesktopPackagesManifest() throws {
        let info = try AppPackage.info(fromManifest: Self.manifest(), entries: ["AppxManifest.xml", "App/Tool.exe"])
        #expect(info.identityName == "Example.Tool")
        #expect(info.displayName == "Example Tool")
        #expect(info.publisher == "Example Ltd")
        #expect(info.version == "1.2.3.0")
        #expect(info.architecture == "x64")
        #expect(info.executable == "App/Tool.exe")
        #expect(info.dependencies == ["Microsoft.VCLibs.140.00.UWPDesktop"])
    }

    @Test func refusesUniversalArmAndMissingPrograms() {
        #expect(throws: AppPackage.Problem.universalApp) {
            try AppPackage.info(fromManifest: Self.manifest(entryPoint: "Tool.App"), entries: ["App/Tool.exe"])
        }
        #expect(throws: AppPackage.Problem.architecture("ARM64")) {
            try AppPackage.info(fromManifest: Self.manifest(arch: "arm64"), entries: ["App/Tool.exe"])
        }
        #expect(throws: AppPackage.Problem.noProgram) {
            try AppPackage.info(fromManifest: Self.manifest(), entries: ["AppxManifest.xml"])
        }
        #expect(throws: AppPackage.Problem.noProgram) {
            try AppPackage.info(fromManifest: Self.manifest(executable: "..\\..\\Windows\\cmd.exe"), entries: ["App/Tool.exe"])
        }
    }

    @Test func refusesEncryptedStorePackages() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let encrypted = dir.appendingPathComponent("Game.eappx")
        try Data("EXTX....".utf8).write(to: encrypted)
        #expect(throws: AppPackage.Problem.encrypted) { try AppPackage.inspect(encrypted) }
        // An encrypted package renamed to .msix is still not a ZIP file.
        let renamed = dir.appendingPathComponent("Game.msix")
        try Data("EXTX....".utf8).write(to: renamed)
        #expect(throws: AppPackage.Problem.encrypted) { try AppPackage.inspect(renamed) }
        #expect(throws: AppPackage.Problem.encrypted) { try AppPackage.inspect(dir.appendingPathComponent("Game.msixvc")) }
    }

    @Test func packageNamesThatClimbOutAreRejected() {
        #expect(AppPackage.safeRelativePath("Assets/My%20Logo.png") == "Assets/My Logo.png")
        #expect(AppPackage.safeRelativePath("Assets/") == "Assets")
        #expect(AppPackage.safeRelativePath("100%.txt") == "100%.txt")
        #expect(AppPackage.safeRelativePath("../evil.txt") == nil)
        #expect(AppPackage.safeRelativePath("%2E%2E/evil.txt") == nil)
        #expect(AppPackage.safeRelativePath("a/%2E%2E%2F%2E%2E/evil.txt") == nil)
        #expect(AppPackage.safeRelativePath("/etc/passwd") == nil)
        #expect(AppPackage.safeRelativePath("C:\\Windows\\evil.dll", percentEncoded: false) == nil)
        #expect(AppPackage.safeRelativePath("a\\..\\..\\evil", percentEncoded: false) == nil)
        #expect(AppPackage.commonName("O=Studio, CN=Studio Games, C=US") == "Studio Games")
        #expect(AppPackage.safeFolderName("../Evil Name") == "-Evil-Name")
    }

    @Test func installsAPackageIntoItsEnvironmentWithoutRunningIt() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let package = dir.appendingPathComponent("Tool.msix")
        try ZipFixture.write(to: package, entries: [
            ("[Content_Types].xml", Data("<Types/>".utf8)),
            ("AppxManifest.xml", Self.manifest()),
            ("AppxBlockMap.xml", Data("<BlockMap/>".utf8)),
            ("App/Tool.exe", PEFixture.make()),
            ("Assets/Store%20Logo.png", Data([0x89, 0x50, 0x4E, 0x47])),
            ("VFS/SystemX64/helper.dll", PEFixture.make(dll: true)),
        ])
        let info = try AppPackage.inspect(package)
        #expect(info.displayName == "Example Tool")
        let prefix = WinePrefix(name: "Tool", path: dir.appendingPathComponent("prefix"))
        try FileManager.default.createDirectory(at: prefix.path.appendingPathComponent("drive_c"), withIntermediateDirectories: true)
        let game = try AppPackage.install(package, info: info, name: "Example Tool", into: prefix)
        let folder = prefix.path.appendingPathComponent("drive_c/Program Files/Example.Tool")
        #expect(game.folder.standardizedFileURL == folder.standardizedFileURL)
        #expect(game.executableRelativePath == "App/Tool.exe")
        #expect(game.prefixID == prefix.id)
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: folder.appendingPathComponent("Assets/Store Logo.png").path))
        #expect(fm.fileExists(atPath: folder.appendingPathComponent("App/helper.dll").path))
        #expect(!fm.fileExists(atPath: folder.appendingPathComponent("AppxBlockMap.xml").path))
        #expect(!fm.fileExists(atPath: folder.appendingPathComponent("[Content_Types].xml").path))
        // Nothing is left behind next to Program Files.
        let leftovers = try fm.contentsOfDirectory(atPath: prefix.path.appendingPathComponent("drive_c").path)
        #expect(leftovers == ["Program Files"])
        #expect(throws: AppPackage.Problem.alreadyInstalled("Example Tool")) {
            try AppPackage.install(package, info: info, name: "Example Tool", into: prefix)
        }
    }

    @Test func aPackageWithAFileOutsideItsFolderInstallsNothing() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let package = dir.appendingPathComponent("Evil.msix")
        try ZipFixture.write(to: package, entries: [
            ("AppxManifest.xml", Self.manifest()),
            ("App/Tool.exe", PEFixture.make()),
            ("%2E%2E/%2E%2E/escaped.txt", Data("x".utf8)),
        ])
        let info = try AppPackage.inspect(package)
        let prefix = WinePrefix(name: "Evil", path: dir.appendingPathComponent("prefix"))
        try FileManager.default.createDirectory(at: prefix.path.appendingPathComponent("drive_c"), withIntermediateDirectories: true)
        #expect(throws: AppPackage.Problem.self) { try AppPackage.install(package, info: info, name: "Evil", into: prefix) }
        #expect(!FileManager.default.fileExists(atPath: prefix.path.appendingPathComponent("drive_c/Program Files").path))
        #expect(!FileManager.default.fileExists(atPath: prefix.path.appendingPathComponent("escaped.txt").path))
    }

    @Test func picksTheX64PackageFromABundle() throws {
        let dir = try Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let inner = dir.appendingPathComponent("inner.msix")
        try ZipFixture.write(to: inner, entries: [("AppxManifest.xml", Self.manifest()), ("App/Tool.exe", PEFixture.make())])
        let arm = dir.appendingPathComponent("arm.msix")
        try ZipFixture.write(to: arm, entries: [("AppxManifest.xml", Self.manifest(arch: "arm64")), ("App/Tool.exe", PEFixture.make(machine: 0xaa64))])
        let bundleManifest = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <Bundle xmlns="http://schemas.microsoft.com/appx/2013/bundle" SchemaVersion="5.0">
          <Identity Name="Example.Tool" Publisher="CN=Example Ltd" Version="1.2.3.0"/>
          <Packages>
            <Package Type="application" Version="1.2.3.0" Architecture="arm64" FileName="Tool_arm64.msix"/>
            <Package Type="resource" Version="1.2.3.0" FileName="Tool_language-fr.msix"/>
            <Package Type="application" Version="1.2.3.0" Architecture="x64" FileName="Tool_x64.msix"/>
          </Packages>
        </Bundle>
        """.utf8)
        let bundle = dir.appendingPathComponent("Tool.msixbundle")
        try ZipFixture.write(to: bundle, entries: [
            ("AppxMetadata/AppxBundleManifest.xml", bundleManifest),
            ("Tool_arm64.msix", try Data(contentsOf: arm)),
            ("Tool_x64.msix", try Data(contentsOf: inner)),
        ])
        let info = try AppPackage.inspect(bundle)
        #expect(info.innerPackage == "Tool_x64.msix")
        #expect(info.architecture == "x64")
        let prefix = WinePrefix(name: "Tool", path: dir.appendingPathComponent("prefix"))
        try FileManager.default.createDirectory(at: prefix.path.appendingPathComponent("drive_c"), withIntermediateDirectories: true)
        let game = try AppPackage.install(bundle, info: info, name: "Tool", into: prefix)
        #expect(FileManager.default.fileExists(atPath: game.executableURL.path))
    }
}

/// Writes a plain, uncompressed ZIP file, so tests can make packages with any file names.
enum ZipFixture {
    static func write(to url: URL, entries: [(String, Data)]) throws {
        var out = Data(), central = Data()
        for (name, data) in entries {
            let nameBytes = Data(name.utf8)
            let offset = UInt32(out.count)
            let crc = crc32(data)
            var local = Data()
            local.append(le32(0x04034b50)); local.append(le16(20)); local.append(le16(0)); local.append(le16(0))
            local.append(le16(0)); local.append(le16(0)); local.append(le32(crc))
            local.append(le32(UInt32(data.count))); local.append(le32(UInt32(data.count)))
            local.append(le16(UInt16(nameBytes.count))); local.append(le16(0))
            out.append(local); out.append(nameBytes); out.append(data)
            central.append(le32(0x02014b50)); central.append(le16(20)); central.append(le16(20)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le16(0)); central.append(le32(crc))
            central.append(le32(UInt32(data.count))); central.append(le32(UInt32(data.count)))
            central.append(le16(UInt16(nameBytes.count))); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(0)); central.append(le32(offset))
            central.append(nameBytes)
        }
        let start = UInt32(out.count)
        out.append(central)
        out.append(le32(0x06054b50)); out.append(le16(0)); out.append(le16(0))
        out.append(le16(UInt16(entries.count))); out.append(le16(UInt16(entries.count)))
        out.append(le32(UInt32(central.count))); out.append(le32(start)); out.append(le16(0))
        try out.write(to: url)
    }

    private static func le16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }
}
