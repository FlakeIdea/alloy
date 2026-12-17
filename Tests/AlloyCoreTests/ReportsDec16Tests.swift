import Foundation
import Testing
@testable import AlloyCore

/// 16 Dec 2026 reports and Reddit comments: Steam games on an external drive, Little Nightmares' Unreal fatal error,
/// Hogwarts Legacy stuck before it started.
@Suite struct ReportsDec16Tests {
    @Test func readsEverySteamLibraryFolder() throws {
        let dir = TempDir()
        let prefix = dir.url.appendingPathComponent("prefix")
        let steam = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam")
        let external = dir.url.appendingPathComponent("Volumes/Games/SteamLibrary")
        try FileManager.default.createDirectory(at: steam.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: prefix.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: prefix.appendingPathComponent("dosdevices/d:").path,
                                                   withDestinationPath: dir.url.appendingPathComponent("Volumes/Games").path)
        try """
        "libraryfolders"
        {
            "0"
            {
                "path"      "C:\\\\Program Files (x86)\\\\Steam"
                "label"     ""
            }
            "1"
            {
                "path"      "D:\\\\SteamLibrary"
            }
            "2"
            {
                "path"      "E:\\\\Missing"
            }
        }
        """.write(to: steam.appendingPathComponent("steamapps/libraryfolders.vdf"), atomically: true, encoding: .utf8)
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"1245620\"\n\t\"name\"\t\t\"ELDEN RING\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"ELDEN RING\"\n}\n"
            .write(to: external.appendingPathComponent("steamapps/appmanifest_1245620.acf"), atomically: true, encoding: .utf8)
        let folders = SteamLibraryFolders.folders(steamFolder: steam, prefix: prefix)
        #expect(folders.count == 2)
        #expect(folders.last?.resolvingSymlinksInPath().path == external.resolvingSymlinksInPath().path)
        #expect(SteamLibraryFolders.folder(holding: 1245620, steamFolder: steam, prefix: prefix).resolvingSymlinksInPath().path == external.resolvingSymlinksInPath().path)
        #expect(SteamLibraryFolders.driveLetters(steamFolder: steam) == ["d:", "e:"])
    }

    @Test func refusesPathsThatLeaveTheDrive() {
        #expect(SteamLibraryFolders.macPath(forWindows: #"C:\..\..\etc"#, prefix: URL(fileURLWithPath: "/tmp/p")) == nil)
        #expect(SteamLibraryFolders.macPath(forWindows: "SteamLibrary", prefix: URL(fileURLWithPath: "/tmp/p")) == nil)
    }

    @Test func readsUnrealsCrashMessage() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?><FGenericCrashContext><RuntimeProperties>
        <CrashType>Assert</CrashType>
        <ErrorMessage>Fatal error: [File:D:/Build/D3D12Util.cpp] [Line: 841] Result failed &amp; at D3D12Device.cpp with error E_INVALIDARG</ErrorMessage>
        <CallStack>Atlas_Win64_Shipping!FD3D12DynamicRHI::RHICreateTexture()
        Atlas_Win64_Shipping!FRHIResource::Init()
        </CallStack></RuntimeProperties></FGenericCrashContext>
        """
        let crash = try #require(UnrealCrash.parse(xml))
        #expect(crash.type == "Assert")
        #expect(crash.message.contains("Result failed & at"))
        let finding = UnrealCrash.finding(crash, ranDX12OnAlloy: true)
        #expect(finding.title.contains("graphics"))
        #expect(finding.fixes == [.forceDX11])
        #expect(UnrealCrash.finding(crash, ranDX12OnAlloy: false).fixes.isEmpty)
    }

    @Test func aSilentStartIsCalledStuck() {
        let log = """
        [   0.01s] [Alloy] Starting wine "HogwartsLegacy.exe"
        [Alloy] Steam is already open, so Alloy starts HogwartsLegacy.exe itself.
        """
        #expect(DiagnosticService.stuckAtStart(log: log, runningFor: 120, expectsEngineOutput: true)?.fixes == [.stopEnvironment])
        #expect(DiagnosticService.stuckAtStart(log: log, runningFor: 30, expectsEngineOutput: true) == nil)
        #expect(DiagnosticService.stuckAtStart(log: log, runningFor: 120, expectsEngineOutput: false) == nil)
        #expect(DiagnosticService.stuckAtStart(log: log + "\ninfo:  Vendor extension enabled: NVEXT", runningFor: 120, expectsEngineOutput: true) == nil)
    }

    @Test func anUnexplainedDX12ExitOffersDirectX11() {
        let log = "info:  D3D12CreateDevice: Created a Direct3D 12 device\ninfo:  D3D12 swap chain: 1 frames presented"
        let found = DiagnosticService.analyze(log: log, exitState: .exited(code: 3), requestedGraphics: .dxmt)
        let exit = found.first { $0.kind == .nonZeroExit }
        #expect(exit?.fixes == [.forceDX11, .addD3DMetal])
        #expect(exit?.severity == .warning)
    }
}
