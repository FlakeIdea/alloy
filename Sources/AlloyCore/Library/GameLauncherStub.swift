import Foundation

/// A game added by its launcher, a small program that opens the game (SWAT 4's GameLauncher.exe starts
/// Content/System/Swat4.exe). Launchers often don't work under Wine, and Alloy can't tell from one what the game needs,
/// so the game's own program is offered instead, found inside the game's folder by the Direct3D or OpenGL it uses.
public enum GameLauncherStub {
    /// Unreal Engine 1 and 2 draw from a renderer DLL beside the program (D3DDrv.dll, D3D9Drv.dll, OpenGLDrv.dll).
    static func isRendererDriver(_ dllName: String) -> Bool {
        let n = dllName.lowercased()
        return n.hasSuffix("drv.dll") && (n.hasPrefix("d3d") || n.hasPrefix("opengl"))
    }

    /// The game's own program, relative to its folder, or nil when the entry isn't a launcher or no single program
    /// in the folder clearly renders the game.
    /// Asked while drawing the game's page: each launcher's folder is walked once per run of Alloy.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: String?] = [:]

    public static func realProgram(for game: Game, fileManager: FileManager = .default) -> String? {
        let launcher = game.executableURL
        let stem = launcher.deletingPathExtension().lastPathComponent.lowercased()
        if GameStore.store(for: game) == nil {
            // A DirectX 12 program's DirectX 11 twin only matters on Alloy's engine, where DirectX 12 is experimental.
            let twin = directX11Sibling(of: launcher, fileManager: fileManager)
                ?? (game.graphics.backend == .dxmt ? directX11Twin(of: launcher, fileManager: fileManager) : nil)
            if let twin, let path = relativePath(of: twin, from: game.folder) { return path }
            if let vulkan = vulkanTwin(of: launcher, fileManager: fileManager),
               let path = relativePath(of: vulkan, from: game.folder) { return path }
            if let wide = sixtyFourBitProgram(for: launcher, fileManager: fileManager),
               let path = relativePath(of: wide, from: game.folder) { return path }
        }
        if GameStore.store(for: game) == nil, ExecutableScanner.isHelper(launcher.lastPathComponent) {
            let key = launcher.standardizedFileURL.path
            if let known = lock.withLock({ answers[key] }) { return known }
            let found = programBesideHelper(game, fileManager: fileManager)
            lock.withLock { answers[key] = found }
            return found
        }
        // CD Projekt's REDprelauncher is skipped with its own argument (LauncherSkip).
        guard stem.contains("launcher"), stem != "redprelauncher", GameStore.store(for: game) == nil else { return nil }
        let key = launcher.standardizedFileURL.path
        if let known = lock.withLock({ answers[key] }) { return known }
        let found = search(game, launcher: launcher, fileManager: fileManager)
        lock.withLock { answers[key] = found }
        return found
    }

    /// `program` as a path from the game's folder. One level outside it (a game added from `bin/x64_dx12`, whose
    /// DirectX 11 program is in `bin/x64`) it starts with "../", which `DiagnosticFix.startGameProgram` turns into
    /// the game's real folder.
    static func relativePath(of program: URL, from folder: URL) -> String? {
        let base = folder.standardizedFileURL.pathComponents
        let parts = program.standardizedFileURL.pathComponents
        if parts.count > base.count, Array(parts.prefix(base.count)) == base { return parts[base.count...].joined(separator: "/") }
        let above = Array(base.dropLast())
        if base.count > 2, parts.count > above.count, Array(parts.prefix(above.count)) == above {
            return "../" + parts[above.count...].joined(separator: "/")
        }
        return nil
    }

    /// The same program in the folder beside a DirectX 12 one: The Witcher 3 has `bin/x64_dx12/witcher3.exe` and
    /// `bin/x64/witcher3.exe` (16 Dec: the DirectX 12 one showed a black screen on Alloy's engine).
    static func directX11Twin(of program: URL, fileManager: FileManager) -> URL? {
        let folder = program.deletingLastPathComponent()
        let name = folder.lastPathComponent
        for suffix in ["_dx12", "_d3d12", "-dx12", "dx12"] where name.lowercased().hasSuffix(suffix) && name.count > suffix.count {
            let plain = String(name.dropLast(suffix.count))
            for twinFolder in [plain, plain + "_dx11", plain + "dx11"] {
                let twin = folder.deletingLastPathComponent().appendingPathComponent(twinFolder).appendingPathComponent(program.lastPathComponent)
                if fileManager.fileExists(atPath: twin.path) { return twin }
            }
        }
        return nil
    }

    /// A game that ships "DOOMx64.exe" for OpenGL and "DOOMx64vk.exe" for Vulkan, added by its OpenGL program (before
    /// 3.0.2 put the Vulkan one first, or picked by hand): the Vulkan program beside it. Only when the entry's own
    /// program names no Direct3D, so a DirectX game with some "…vk.exe" beside it stays as it is.
    static func vulkanTwin(of program: URL, fileManager: FileManager) -> URL? {
        let stem = program.deletingPathExtension().lastPathComponent
        guard program.pathExtension.lowercased() == "exe", !stem.lowercased().hasSuffix("vk") else { return nil }
        let folder = program.deletingLastPathComponent()
        let wanted = (stem + "vk.exe").lowercased()
        guard let name = ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []).first(where: { $0.lowercased() == wanted }),
              DirectXUsage.detect(in: program).isDisjoint(with: [.d3d9, .d3d10, .d3d11, .d3d12]) else { return nil }
        return folder.appendingPathComponent(name)
    }

    /// A small 32-bit program at the top that only starts the 64-bit game below it (BeamNG.drive.exe and
    /// Bin64/BeamNG.drive.x64.exe, 16 Dec): the game's graphics were chosen from the 32-bit starter.
    static func sixtyFourBitProgram(for launcher: URL, fileManager: FileManager) -> URL? {
        guard (try? PEInspector.inspect(launcher))?.machine == .x86 else { return nil }
        let stem = launcher.deletingPathExtension().lastPathComponent.lowercased()
        let top = launcher.deletingLastPathComponent()
        let wanted: Set<String> = ["bin64", "x64", "win64", "bin_x64", "binaries/win64", "bin/x64", "bin/win64"]
        var found: [URL] = []
        for sub in wanted {
            let folder = top.appendingPathComponent(sub)
            for name in (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.lowercased().hasSuffix(".exe") {
                let candidate = String(name.dropLast(4)).lowercased()
                guard candidate.hasPrefix(stem), !DirectXUsage.isNotTheGame(candidate),
                      (try? PEInspector.inspect(folder.appendingPathComponent(name)))?.machine == .x64 else { continue }
                found.append(folder.appendingPathComponent(name))
            }
        }
        // On a disk that ignores case, "Bin64" and "bin64" are one folder.
        let unique = Dictionary(grouping: found, by: { $0.standardizedFileURL.path.lowercased() }).compactMap(\.value.first)
        return unique.count == 1 ? unique[0] : unique.min { $0.lastPathComponent.count < $1.lastPathComponent.count }
    }

    /// An entry that starts a program that only watches or reports on the real one ("…ErrorMonitor.exe",
    /// "…Monitor….exe"), as two installs chose before the scan learned to put those last: the program the scan
    /// puts first now, when it is another one and not such a helper itself.
    static func programBesideHelper(_ game: Game, fileManager: FileManager) -> String? {
        let current = game.executableRelativePath.lowercased()
        guard let best = ExecutableScanner.scan(folder: game.folder, fileManager: fileManager)
            .first(where: { $0.score >= 0 && $0.machine?.isSupportedByWineOnMac == true }),
              best.relativePath.lowercased() != current,
              !ExecutableScanner.isHelper((best.relativePath as NSString).lastPathComponent) else { return nil }
        return best.relativePath
    }

    static func search(_ game: Game, launcher: URL, fileManager: FileManager) -> String? {
        guard DirectXUsage.detect(in: launcher).isEmpty,
              let walker = fileManager.enumerator(at: game.folder, includingPropertiesForKeys: [.fileSizeKey],
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        let base = game.folder.standardizedFileURL.pathComponents.count
        var found: [(path: URL, size: Int)] = []
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > 20_000 { break }
            if url.standardizedFileURL.pathComponents.count - base > 4 { walker.skipDescendants(); continue }
            let name = url.lastPathComponent.lowercased()
            guard name.hasSuffix(".exe"), url.standardizedFileURL != launcher.standardizedFileURL else { continue }
            let candidate = String(name.dropLast(4))
            guard !DirectXUsage.isNotTheGame(candidate),
                  let info = try? PEInspector.inspect(url), info.subsystem == .gui, !info.isDLL,
                  info.machine.isSupportedByWineOnMac else { continue }
            let beside = (try? fileManager.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
            let renders = !DirectXUsage.detect(in: url).isEmpty || beside.contains(where: isRendererDriver)
                || PEImports.dlls(of: url).map { $0.contains("opengl32.dll") || $0.contains("vulkan-1.dll") } == true
            guard renders else { continue }
            found.append((url, (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        }
        // Several candidates (a game and its editor): the largest is the game.
        guard let best = found.max(by: { $0.size < $1.size }) else { return nil }
        let parts = best.path.standardizedFileURL.pathComponents
        return parts[base...].joined(separator: "/")
    }

    /// A Vulkan program with its game's DirectX 11 program beside it (Baldur's Gate 3: bin/bg3.exe and bin/bg3_dx11.exe).
    /// Vulkan goes through MoltenVK, whose shaders don't all build on every macOS (BG3 on the macOS 27.4 beta); the
    /// DirectX 11 program runs on Alloy's engine, its tested part.
    static func directX11Sibling(of program: URL, fileManager: FileManager) -> URL? {
        let stem = program.deletingPathExtension().lastPathComponent
        guard !stem.lowercased().hasSuffix("dx11"),
              PEImports.dlls(of: program)?.contains("vulkan-1.dll") == true else { return nil }
        let folder = program.deletingLastPathComponent()
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        let wanted = [stem + "_dx11.exe", stem + "dx11.exe"].map { $0.lowercased() }
        return names.first { wanted.contains($0.lowercased()) }.map { folder.appendingPathComponent($0) }
    }

    public static func finding(for game: Game, program: String) -> DiagnosticFinding {
        let name = (program as NSString).lastPathComponent
        if vulkanTwin(of: game.executableURL, fileManager: .default)?.lastPathComponent == name {
            var f = DiagnosticFinding(kind: .launcherStub, severity: .warning,
                title: "\(game.name) has a Vulkan version",
                detail: "\(game.executableURL.lastPathComponent) draws with OpenGL, and macOS stops at OpenGL 4.1, below what this game asks for, so it closes at start. \(name) beside it is the same game on Vulkan, which reaches the Mac through MoltenVK.",
                suggestion: "Click Start the Game's Own Program: Alloy then starts \(name) instead.",
                subject: "launcher", evidence: nil)
            f.fixes = [.startGameProgram]
            return f
        }
        if let twin = directX11Twin(of: game.executableURL, fileManager: .default), twin.lastPathComponent == name {
            var f = DiagnosticFinding(kind: .launcherStub, severity: .warning,
                title: "\(game.name) has a DirectX 11 version",
                detail: "\(game.executableURL.lastPathComponent) in \(game.executableURL.deletingLastPathComponent().lastPathComponent) is the game's DirectX 12 version. DirectX 12 on Alloy's engine is still experimental, and some games show a black screen with it. The same program in \(twin.deletingLastPathComponent().lastPathComponent) is the game on DirectX 11, which runs on the tested part of Alloy's engine.",
                suggestion: "Click Start the Game's Own Program: Alloy then starts the DirectX 11 version. To keep DirectX 12, switch the game to D3DMetal instead.",
                subject: "launcher", evidence: nil)
            f.fixes = [.startGameProgram]
            return f
        }
        if directX11Sibling(of: game.executableURL, fileManager: .default)?.lastPathComponent == name {
            var f = DiagnosticFinding(kind: .launcherStub, severity: .warning,
                title: "\(game.name) has a DirectX 11 version",
                detail: "\(game.executableURL.lastPathComponent) draws with Vulkan, which reaches the Mac through MoltenVK and fails on some macOS versions. \(name) beside it is the same game on DirectX 11, which runs on Alloy's engine.",
                suggestion: "Click Start the Game's Own Program: Alloy then starts \(name) instead.",
                subject: "launcher", evidence: nil)
            f.fixes = [.startGameProgram]
            return f
        }

        if ExecutableScanner.isHelper(game.executableURL.lastPathComponent) {
            var f = DiagnosticFinding(kind: .launcherStub, severity: .warning,
                title: "\(game.executableURL.lastPathComponent) isn't the game",
                detail: "By its name, \(game.executableURL.lastPathComponent) is a helper that watches or reports on the real program, and it closes at once when started by itself. The setup also installed \(name), which Alloy would pick today.",
                suggestion: "Click Start the Game's Own Program: Alloy then starts \(name) instead.",
                subject: "launcher", evidence: nil)
            f.fixes = [.startGameProgram]
            return f
        }

        var f = DiagnosticFinding(kind: .launcherStub, severity: .warning,
            title: "\(game.executableURL.lastPathComponent) is the game's launcher",
            detail: "\(game.executableURL.lastPathComponent) only opens the game, which is \(name) (in \((program as NSString).deletingLastPathComponent.isEmpty ? "the game's folder" : (program as NSString).deletingLastPathComponent)). Launchers often stop at their first picture under Wine, and Alloy can't tell from one which graphics the game needs.",
            suggestion: "Click Start the Game's Own Program: Alloy then starts \(name) directly and picks its graphics from it.",
            subject: "launcher", evidence: nil)
        f.fixes = [.startGameProgram]
        return f
    }
}
