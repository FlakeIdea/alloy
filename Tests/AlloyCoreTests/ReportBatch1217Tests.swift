import Foundation
import Testing
@testable import AlloyCore

/// Fixes from the 94 reports of 16–17 Dec 2026 (numbers 174–267, all sent from Alloy 3.0.1).
@Suite struct ReportBatch1217Tests {
    let backend = WineBackend(installRoots: [], managedRuntimesDirectory: URL(fileURLWithPath: "/nonexistent"))
    static let lib = "Wine Devel.app/Contents/Resources/wine/lib/wine/"

    func alloyEngine(in dir: TempDir, d3dMetal: Bool = false) -> WineRuntime {
        dir.write(Self.lib + "x86_64-windows/winemetal.dll", Data())
        dir.write(Self.lib + "x86_64-unix/winemetal.so", Data())
        dir.write(Self.lib + "x86_64-windows/d3d12.dll", Data("MZ\0KERNEL32.dll\0winemetal.dll\0".utf8))
        return makeFakeRuntime(in: dir, d3dMetal: d3dMetal)
    }

    func version(_ major: Int, _ minor: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    /// Elden Ring on macOS 14.7 (two reports): the engine's DirectX 12 asks Metal for a residency set, which
    /// macOS 14 doesn't have, and the game ended at once.
    @Test func directX12OnAlloysEngineNeedsMacOS15() throws {
        #expect(!DirectX12OnAlloy.systemAllows(version(14, 7)))
        #expect(DirectX12OnAlloy.systemAllows(version(15)))
        #expect(DirectX12OnAlloy.systemAllows(version(27, 2)))

        let line = "*** Terminating app due to uncaught exception 'NSInvalidArgumentException', reason: '-[AGXG15SDevice newResidencySetWithDescriptor:error:]: unrecognized selector sent to instance 0x7fb4f1043c00'"
        let found = try #require(DiagnosticService.analyze(log: line).first { $0.kind == .directX12Unsupported })
        #expect(found.title == "DirectX 12 on Alloy’s engine needs macOS 15 or later")
        #expect(found.fixes == [.forceDX11, .addD3DMetal])

        guard SystemCheck.isAppleSilicon else { return }
        let dir = TempDir()
        var game = makeGame(in: dir)
        let prefix = makeInitializedPrefix(in: dir)
        let runtime = alloyEngine(in: dir, d3dMetal: true)
        let backend = WineBackend(installRoots: [], managedRuntimesDirectory: dir.url)
        game.graphics.backend = .dxmt
        var old = LaunchOptions(metalGuardLibrary: nil); old.directX12OnEngine = false
        var new = LaunchOptions(metalGuardLibrary: nil); new.directX12OnEngine = true
        // macOS 14: the engine's Direct3D 12 is left out, so a game with DirectX 11 too uses that.
        let onOld = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: old)
        #expect(onOld.environment["WINEDLLOVERRIDES"]?.contains("d3d12,d3d12core=") == true)
        let onNew = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: new)
        #expect(onNew.environment["WINEDLLOVERRIDES"]?.contains("d3d12,d3d12core=") != true)
        // D3DMetal brings its own Direct3D 12 and keeps it.
        if backend.capabilities(of: runtime).status(of: .d3dMetal).isUsable {
            game.graphics.backend = .d3dMetal
            let apple = try backend.launchCommand(for: game, prefix: prefix, runtime: runtime, options: old)
            #expect(apple.environment["WINEDLLOVERRIDES"]?.contains("d3d12,d3d12core=") != true)
        }
        // A new DirectX 12 game isn't put on the engine's DirectX 12 there, even one measured on it.
        let onlyEngine = alloyEngine(in: TempDir())
        let chosenOld = GraphicsDefaults.choose(usage: [.d3d12], machine: .x64, runtimes: [onlyEngine], preferredRuntime: nil,
                                                backend: backend, directX12Tested: true, directX12OnEngine: false)
        let chosenNew = GraphicsDefaults.choose(usage: [.d3d12], machine: .x64, runtimes: [onlyEngine], preferredRuntime: nil,
                                                backend: backend, directX12Tested: true, directX12OnEngine: true)
        #expect(chosenNew.backend == .dxmt)
        #expect(!chosenOld.reason.contains("experimental DirectX 12") || chosenOld.backend != .dxmt || chosenOld.reason != chosenNew.reason)
    }

    /// On macOS 14 a DirectX 12-only game then stops at d3d12.dll: said as what it is, not as a file to look for.
    @Test func aDirectX12OnlyGameOnMacOS14IsToldWhy() throws {
        let dir = TempDir()
        let runtime = alloyEngine(in: dir)
        #expect(runtime.hasDXMTD3D12)
        let log = #"00d4:err:module:import_dll Library d3d12.dll (which is needed by L"Z:\\Games\\ELDEN RING\\Game\\eldenring.exe") not found"#
        let found = DiagnosticService.analyze(log: log)
        #expect(found.contains { $0.kind == .missingDLL })
        let old = DiagnosticService.environmentFindings(found, runtime: runtime, system: version(14, 7))
        let said = try #require(old.first { $0.kind == .directX12Unsupported })
        #expect(said.title.contains("macOS 15") && said.fixes == [.addD3DMetal])
        #expect(!old.contains { $0.kind == .missingDLL || $0.kind == .environmentIncomplete })
        // On macOS 15 and later nothing changes.
        let new = DiagnosticService.environmentFindings(found, runtime: runtime, system: version(15))
        #expect(!new.contains { $0.kind == .directX12Unsupported })
    }

    /// Two reports: D3DMetal's files failed to load. Alloy said "D3DMetal confirmed active" on the very line
    /// that says it didn't, and nothing else.
    @Test func d3dMetalThatDidNotLoadIsSaidSoAndNeverConfirmed() throws {
        let log = """
        msync: up and running.
        Assertion failed: (GFXTHandle && "Failed to dlopen D3DMetal"), function D3DRMDispatch_Init_block_invoke, file shared.mm, line 1342.
        0024:err:seh:NtRaiseException Exception frame is not in stack limits => unable to dispatch exception.
        """
        #expect(GraphicsVerifier.verify(backend: .d3dMetal, log: log)?.kind == .graphicsBackendNotConfirmed)
        #expect(GraphicsVerifier.verify(backend: .d3dMetal, log: "D3DM: Version 3.0\n")?.kind == .graphicsBackendConfirmed)
        let found = try #require(DiagnosticService.analyze(log: log).first { $0.subject == "d3dmetal-load" })
        #expect(found.kind == .runtimeBroken && found.fixes == [.useAlloyEngine])

        // The fix puts the game back on Alloy's engine, and is only offered to a game that is on D3DMetal.
        var game = Game(name: "Game", folder: URL(fileURLWithPath: "/Games/Game"), executableRelativePath: "Game.exe")
        game.graphics.backend = .d3dMetal
        #expect(DiagnosticFix.useAlloyEngine.apply(to: &game))
        #expect(game.graphics.backend == .dxmt)
        #expect(!DiagnosticFix.useAlloyEngine.applies(to: game, capabilities: nil, traits: nil, visualCppInstalled: true,
                                                      dotNetInstalled: true, hasD3DMetal: true))

        // With a D3DMetal built for a newer macOS than this Mac's, the finding gives that as the reason.
        let dir = TempDir()
        let runtime = makeFakeRuntime(in: dir)
        dir.write("Wine Devel.app/Contents/Resources/wine/lib/external/D3DMetal.framework/Versions/A/D3DMetal",
                  Self.machO(minimumMacOS: (15, 0)))
        let old = DiagnosticService.environmentFindings([found], runtime: runtime, system: version(14, 3))
        #expect(old.first?.detail.contains("built for macOS 15.0 or later, and this Mac has macOS 14.3") == true)
        let new = DiagnosticService.environmentFindings([found], runtime: runtime, system: version(27, 2))
        #expect(new.first?.detail == found.detail)
    }

    /// A 64-bit Mach-O file with one LC_BUILD_VERSION command for macOS.
    static func machO(minimumMacOS v: (Int, Int)) -> Data {
        func le(_ x: UInt32) -> [UInt8] { [UInt8(x & 0xff), UInt8(x >> 8 & 0xff), UInt8(x >> 16 & 0xff), UInt8(x >> 24)] }
        var b: [UInt8] = le(0xFEED_FACF) + le(0x0100_0007) + le(3) + le(6) + le(1) + le(24) + le(0) + le(0)
        b += le(0x32) + le(24) + le(1) + le(UInt32(v.0) << 16 | UInt32(v.1) << 8) + le(UInt32(v.0) << 16) + le(0)
        return Data(b)
    }

    @Test func aMachOFilesMinimumMacOSIsRead() throws {
        let dir = TempDir()
        dir.write("thin", Self.machO(minimumMacOS: (14, 4)))
        let thin = try #require(MachOInspector.minimumMacOS(of: dir.url.appendingPathComponent("thin")))
        #expect(thin.major == 14 && thin.minor == 4)
        dir.write("text", Data("not a program".utf8))
        #expect(MachOInspector.minimumMacOS(of: dir.url.appendingPathComponent("text")) == nil)
        // A real one: this Mac's own /bin/ls says some macOS version, and it is not above the running one.
        if let ls = MachOInspector.minimumMacOS(of: URL(fileURLWithPath: "/bin/ls")) {
            #expect(ls.major >= 10 && ls.major <= ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        }
    }

    /// Two reports: Steam stopped at PSAPI.DLL on an engine that had lost 62 of its 32-bit files. "Repair
    /// This Environment" copies from the engine, so it could never bring the file back.
    @Test func anEngineThatLostFilesIsNotAnEnvironmentToRepair() throws {
        let dir = TempDir()
        dir.write("engine/wine/bin/wine", Data(), executable: true)
        dir.write("engine/wine/lib/wine/x86_64-windows/psapi.dll", Data())
        dir.write("engine/wine/lib/wine/x86_64-windows/bcrypt.dll", Data())
        dir.write("engine/wine/lib/wine/i386-windows/bcrypt.dll", Data())
        dir.write("engine/wine/lib/wine/x86_64-windows/vcruntime140_1.dll", Data())
        let runtime = WineRuntime(kind: .custom, wineBinary: dir.url.appendingPathComponent("engine/wine/bin/wine"),
                                  root: dir.url.appendingPathComponent("engine/wine"))
        func findings(_ dll: String) -> [DiagnosticFinding] {
            let log = "00d4:err:module:import_dll Library \(dll) (which is needed by L\"C:\\\\Program Files (x86)\\\\Steam\\\\steam.exe\") not found"
            return DiagnosticService.environmentFindings(DiagnosticService.analyze(log: log), runtime: runtime)
        }
        let broken = try #require(findings("psapi.dll").first { $0.kind == .runtimeBroken })
        #expect(broken.title == "The game engine on this Mac is missing files")
        #expect(broken.fixes.isEmpty && broken.suggestion.contains("Install the engine again"))
        #expect(!findings("psapi.dll").contains { $0.kind == .environmentIncomplete })
        // A file the engine has for both sides is still an incomplete environment, and one that only exists for
        // 64-bit programs says nothing about the engine.
        #expect(findings("bcrypt.dll").contains { $0.kind == .environmentIncomplete })
        #expect(!findings("vcruntime140_1.dll").contains { $0.kind == .runtimeBroken })
    }

    /// A report (ESCAPEAWAY!): a .NET 9 program with no .NET 9 in the environment.
    @Test func aModernDotNetProgramAsksForTheDesktopRuntime() throws {
        let log = #"0578:err:eventlog:ReportEventW L"https://aka.ms/dotnet-core-applaunch?missing_runtime=true&arch=x64&rid=win-x64&os=win10&apphost_version=9.0.12\n""#
        let found = try #require(DiagnosticService.analyze(log: log).first { $0.kind == .missingRuntimeComponent })
        #expect(found.title == "The game needs Microsoft’s .NET 9 Desktop Runtime")
        #expect(found.subject == "dotnet-desktop-9-x64" && found.fixes == [.installDotNetDesktop])
        let need = try #require(DotNetDesktopRuntime.need(subject: found.subject))
        #expect(need == DotNetDesktopRuntime.Need(major: 9, x86: false))
        // The other form, when another version is installed, and a 32-bit program.
        let other = #"L"https://aka.ms/dotnet-core-applaunch?framework=Microsoft.WindowsDesktop.App&framework_version=8.0.0&arch=x86&rid=win-x86&os=win10""#
        #expect(DiagnosticService.analyze(log: other).first { $0.kind == .missingRuntimeComponent }?.subject == "dotnet-desktop-8-x86")

        // Every release comes from Microsoft's own download host and carries Microsoft's SHA-512.
        #expect(DotNetDesktopRuntime.releases.map(\.major) == [6, 8, 9, 10, 11])
        for release in DotNetDesktopRuntime.releases {
            for x86 in [false, true] {
                let url = release.url(x86: x86)
                #expect(url.scheme == "https" && url.host == "builds.dotnet.microsoft.com")
                #expect(url.lastPathComponent == "windowsdesktop-runtime-\(release.version)-win-\(x86 ? "x86" : "x64").exe")
                #expect(release.sha512(x86: x86).count == 128)
            }
            #expect(release.version.hasPrefix("\(release.major)."))
        }
        // .NET 7 has no pinned download: the finding then says where to get it instead of offering the button.
        #expect(DotNetDesktopRuntime.release(for: .init(major: 7, x86: false)) == nil)
        let seven = DiagnosticService.analyze(log: log.replacingOccurrences(of: "9.0.12", with: "7.0.20")).first { $0.kind == .missingRuntimeComponent }
        #expect(seven?.suggestion.contains("dotnet.microsoft.com") == true)

        // Installed means a Desktop Runtime of that major version is in the environment.
        let dir = TempDir()
        let prefix = makeInitializedPrefix(in: dir)
        #expect(!DotNetDesktopRuntime.isInstalled(need, in: prefix))
        dir.write("prefix/drive_c/Program Files/dotnet/shared/Microsoft.WindowsDesktop.App/9.0.23/WindowsBase.dll", Data())
        #expect(DotNetDesktopRuntime.isInstalled(need, in: prefix))
        #expect(!DotNetDesktopRuntime.isInstalled(.init(major: 8, x86: false), in: prefix))
        #expect(!DotNetDesktopRuntime.isInstalled(.init(major: 9, x86: true), in: prefix))
    }

    /// A report: a launcher that draws its window with Edge WebView2.
    @Test func aLauncherThatNeedsWebView2IsNamed() throws {
        let log = "Creating the hidden launcher window failed, retrying visible: runtime error: Could not find the webview runtime, make sure it is installed"
        let found = try #require(DiagnosticService.analyze(log: log).first { $0.subject == "webview2" })
        #expect(found.title == "The launcher needs Microsoft Edge WebView2" && found.severity == .error)
    }

    /// A report (World of Warships): the web installer got no further than its temporary folder, and Alloy added
    /// "…/AppData/Local/Temp/is-2CGA0.tmp/7za.exe" as the game.
    @Test func whatASetupUnpacksToWorkWithIsNotTheGame() {
        let helper: Set<String> = ["users/crossover/AppData/Local/Temp/is-2CGA0.tmp/7za.exe"]
        #expect(GameInstaller.installFolder(newExecutables: helper) == nil)
        #expect(GameInstaller.isTemporary("users/me/Temp/a.exe") && GameInstaller.isTemporary("users/me/AppData/Local/Temp/is-X.tmp/b.exe"))
        #expect(!GameInstaller.isTemporary("Games/Temple Run/temp.exe"))
        // With the real game beside the helper, the game's folder is the one.
        let both = helper.union(["Games/World_of_Warships/WorldOfWarships.exe", "Games/World_of_Warships/bin/WorldOfWarships64.exe"])
        #expect(GameInstaller.installFolder(newExecutables: both) == "Games/World_of_Warships")
    }

    /// Three reports (DOOM): the game has an OpenGL program and a Vulkan one; the Vulkan one goes first.
    @Test func theVulkanProgramOfAPairGoesFirst() {
        typealias C = ExecutableScanner.Candidate
        let pair = [C(relativePath: "DOOMx64.exe", score: 75, machine: .x64), C(relativePath: "DOOMx64vk.exe", score: 75, machine: .x64),
                    C(relativePath: "tools/idTech.exe", score: 40, machine: .x64)]
        let sorted = ExecutableScanner.preferringVulkanTwins(pair).sorted { $0.score > $1.score }
        #expect(sorted.first?.relativePath == "DOOMx64vk.exe")
        // A program that merely ends in "vk" with no twin is left alone.
        let alone = [C(relativePath: "Game.exe", score: 75, machine: .x64), C(relativePath: "Mvk.exe", score: 60, machine: .x64)]
        #expect(ExecutableScanner.preferringVulkanTwins(alone) == alone)
    }

    /// A finding's suggestion goes through the same redaction as its title and detail in a report.
    @Test func suggestionsInReportsAreRedacted() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let finding = DiagnosticFinding(kind: .gameMessage, severity: .warning, title: "A", detail: "B",
                                        suggestion: "Look in \(home)/Games/x", subject: "s", evidence: nil)
        let report = DiagnosticReport(game: nil, runtime: nil, prefix: nil, state: nil, findings: [finding], log: "")
        let text = report.markdown()
        #expect(text.contains("~/Games/x") && !text.contains(home))
    }
}
