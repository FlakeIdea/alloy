import Foundation

/// Which Direct3D DLLs an executable names. Found by reading the file's bytes; nothing is loaded or run.
public struct DirectXUsage: OptionSet, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let d3d9 = DirectXUsage(rawValue: 1 << 0)
    public static let d3d10 = DirectXUsage(rawValue: 1 << 1)
    public static let d3d11 = DirectXUsage(rawValue: 1 << 2)
    public static let d3d12 = DirectXUsage(rawValue: 1 << 3)

    /// "DirectX 9, 11 and 12", as reports and the command line show it.
    public var description: String {
        let names = [(Self.d3d9, "9"), (.d3d10, "10"), (.d3d11, "11"), (.d3d12, "12")].filter { contains($0.0) }.map(\.1)
        switch names.count {
        case 0: return "none found"
        case 1: return "DirectX " + names[0]
        default: return "DirectX " + names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    static let needles: [(DirectXUsage, [UInt8])] = [
        (.d3d9, Array("d3d9.dll".utf8)), (.d3d10, Array("d3d10".utf8)),
        (.d3d11, Array("d3d11.dll".utf8)), (.d3d12, Array("d3d12.dll".utf8)),
    ]

    /// Case-insensitive scan of the file's bytes (`BinaryScan`), stopping once every kind is found.
    public static func detect(in url: URL, maxBytes: Int = 512 * 1024 * 1024) -> DirectXUsage {
        let hits = BinaryScan.indexes(of: needles.map(\.1), in: url, maxBytes: maxBytes)
        return hits.reduce(into: DirectXUsage()) { $0.insert(needles[$1].0) }
    }

    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard let first = needle.first, haystack.count >= needle.count else { return false }
        var i = 0
        while let j = haystack[i...].firstIndex(of: first), j + needle.count <= haystack.count {
            if haystack[j..<(j + needle.count)].elementsEqual(needle) { return true }
            i = j + 1
        }
        return false
    }

    /// DLLs that name Direct3D without being the game's renderer (shader compilers, runtimes, UI toolkits, and GPU
    /// vendors' helper libraries, which support every DirectX version: AMD's AGS and FidelityFX, NVIDIA's Aftermath,
    /// Streamline and DLSS, Intel's XeSS).
    static let ignoredDLLPrefixes = ["d3d", "dxgi", "dxcompiler", "dxil", "msvc", "vcruntime", "ucrtbase", "api-ms-",
                                     "qt5", "qt6", "libegl", "libglesv2", "openal", "steam_api", "nvapi", "nvngx",
                                     "amd_ags", "amd_fidelityfx", "ffx_", "gfsdk_", "sl.", "libxess", "igxess",
                                     // Media and window libraries that can use any Direct3D for themselves: they made
                                     // Source 2 games read as "DirectX 9, 10, 11 and 12" (Deadlock, 16 Dec).
                                     "sdl2", "sdl3", "libcef", "chrome_elf", "avcodec", "avutil", "avformat", "swscale",
                                     "ffmpeg", "bink", "cef", "steamclient", "tier0", "vstdlib"]

    /// Parts of a name that make a program never the game, wherever they are in it ("REDlauncherSetup", "GameInstaller").
    /// Kept to long words, so a game's own name doesn't match by chance.
    static let notTheGameAnywhere = ["launcher", "setup", "installer", "redist", "uninstall"]

    /// Names that are never the game itself when looking for its program in its folder.
    static let notTheGame = ["unins", "setup", "install", "redist", "vc_redist", "vcredist", "dxsetup", "crashreport",
                             "crashhandler", "crashpad", "crashsender", "bugreport", "reporter",
                             "launcher", "prelauncher", "updater", "helper", "uploader", "dotnet", "ue4prereq", "easyanticheat",
                             "battleye", "unitycrash"]
    /// Short names that are only a helper when they are the whole name: as prefixes they threw out BeamNG.drive
    /// ("be") and Crash Bandicoot ("crash").
    static let notTheGameExactly: Set<String> = ["be", "eac", "crash", "report", "update", "beservice", "beservice_x64"]

    /// A program in a game's folder that is never the game itself.
    static func isNotTheGame(_ stem: String) -> Bool {
        let stem = stem.lowercased()
        return notTheGameExactly.contains(stem) || notTheGame.contains(where: { stem == $0 || stem.hasPrefix($0) })
            || notTheGameAnywhere.contains(where: stem.contains)
    }

    /// A program that names Direct3D 12 and no older Direct3D renders with DirectX 12 only: what the libraries beside
    /// it name doesn't change that (Cyberpunk 2077's program names only d3d12.dll; AMD's AGS beside it names d3d11.dll too).
    static func onlyDirectX12(_ usage: DirectXUsage) -> Bool {
        usage.contains(.d3d12) && usage.isDisjoint(with: [.d3d9, .d3d10, .d3d11])
    }

    /// Engines often render from a DLL next to the executable (e.g. Unigine_x64.dll), and Unreal Engine games
    /// ship a launcher stub whose real renderer lives in `*-Shipping.exe` under `Binaries/Win64`.
    public static func detect(game: Game, fileManager: FileManager = .default) -> DirectXUsage {
        var usage = detect(in: game.executableURL)
        if onlyDirectX12(usage) { return usage }
        let siblings = (try? fileManager.contentsOfDirectory(at: game.executableURL.deletingLastPathComponent(),
                                                             includingPropertiesForKeys: nil)) ?? []
        for dll in siblings.filter({ $0.pathExtension.lowercased() == "dll" }).sorted(by: { $0.path < $1.path }).prefix(200) {
            let name = dll.lastPathComponent.lowercased()
            guard !ignoredDLLPrefixes.contains(where: name.hasPrefix) || GameLauncherStub.isRendererDriver(name) else { continue }
            usage.formUnion(detect(in: dll))
        }
        if !usage.isEmpty { return usage }
        guard let walker = fileManager.enumerator(at: game.folder, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var checked = 0
        var programs: [(url: URL, size: Int)] = []
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > 20_000 { break }
            let name = url.lastPathComponent.lowercased()
            guard name.hasSuffix(".exe"), url != game.executableURL else { continue }
            if name.hasSuffix("-shipping.exe"), checked < 3 {
                let usage = detect(in: url)
                if !usage.isEmpty { return usage }
                checked += 1
            }
            let stem = String(name.dropLast(4))
            guard !isNotTheGame(stem) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            programs.append((url, size))
        }
        // The program started first is a launcher (a store's or the game's own, like Cyberpunk 2077's REDprelauncher)
        // that names no Direct3D: the game is then its largest program.
        // The largest few, biggest first: an installer bundled with the game can be bigger than the game and names no
        // Direct3D (The Witcher 3 ships one for CD Projekt's REDlauncher; Alloy found no DirectX and chose OpenGL).
        for game in programs.filter({ $0.size > 5_000_000 }).sorted(by: { $0.size > $1.size }).prefix(3) {
            let usage = detect(in: game.url)
            if !usage.isEmpty { return usage }
        }
        return []
    }
}

/// What the defaults need to know about a game. Reading it scans the game's binaries, so do it off the main thread.
public struct GameTraits: Equatable, Codable, Sendable {
    public var usage: DirectXUsage
    public var machine: PEMachine
    public var dlss: DLSSUsage
    /// Unreal Engine games pick DirectX 12 themselves when they have it, unless started with `-dx11`.
    public var isUnreal: Bool
    /// The game comes with Microsoft's Visual C++ installer, so it needs that runtime.
    public var shipsVisualCppInstaller: Bool
    /// The game's program imports Microsoft's Visual C++ DLLs and does not ship its own copies.
    public var importsVisualCpp: Bool
    /// A .NET program (it imports mscoree.dll), which needs Wine Mono.
    public var isDotNet: Bool
    /// The game's program links to Vulkan and no Direct3D (`PEImports`), like DOOM Eternal: it draws through MoltenVK
    /// whichever graphics backend is chosen, so Alloy's engine and D3DMetal make no difference to it.
    public var vulkanOnly: Bool
    /// The Unreal game is started by a launcher of its own that isn't Unreal's (Marvel Rivals' Qt launcher), so
    /// arguments Alloy adds reach the launcher, not the game.
    public var unrealBehindLauncher: Bool
    /// A Unity game (UnityPlayer.dll beside the program, or its `_Data` folder). Shown in reports; nothing is
    /// changed for it.
    public var isUnity: Bool

    public init(usage: DirectXUsage, machine: PEMachine, dlss: DLSSUsage = [], isUnreal: Bool = false,
                shipsVisualCppInstaller: Bool = false, importsVisualCpp: Bool = false, isDotNet: Bool = false,
                vulkanOnly: Bool = false, unrealBehindLauncher: Bool = false, isUnity: Bool = false) {
        self.isUnity = isUnity
        self.vulkanOnly = vulkanOnly
        self.unrealBehindLauncher = unrealBehindLauncher
        self.usage = usage
        self.machine = machine
        self.dlss = dlss
        self.isUnreal = isUnreal
        self.shipsVisualCppInstaller = shipsVisualCppInstaller
        self.importsVisualCpp = importsVisualCpp
        self.isDotNet = isDotNet
    }

    public static func inspect(_ game: Game, fileManager: FileManager = .default) -> GameTraits {
        let exeDir = game.executableURL.deletingLastPathComponent()
        // Also when the game's folder is Binaries/Win64 itself (Sherlock Holmes Awakened: SH3RE/Binaries/Win64/SHTA.exe):
        // the program's own path and the folders above it show the layout.
        let ancestors = (0..<4).reduce(into: [exeDir]) { list, _ in list.append(list.last!.deletingLastPathComponent()) }
        // A launcher at the top with the Unreal game one folder down (Marvel Rivals: MarvelRivals_Launcher.exe beside
        // MarvelGame/Engine/Binaries) counts too.
        let children = ((try? fileManager.contentsOfDirectory(at: game.folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                              options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let hasEngine = { (folder: URL) in fileManager.fileExists(atPath: folder.appendingPathComponent("Engine/Binaries").path) }
        let unrealHere = ([game.folder] + ancestors).contains(where: hasEngine)
        let unreal = unrealHere || children.contains(where: hasEngine)
            || game.executableRelativePath.lowercased().contains("binaries/win64")
            || exeDir.path.lowercased().hasSuffix("/binaries/win64")
                && fileManager.fileExists(atPath: exeDir.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Content/Paks").path)
        // The program that really runs: Unreal Engine's launcher stub starts Binaries/Win64/*-Shipping.exe.
        var programs = [game.executableURL]
        if unreal, let walker = fileManager.enumerator(at: game.folder, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let url as URL in walker where url.lastPathComponent.lowercased().hasSuffix("-shipping.exe") {
                programs.append(url); break
            }
        }
        let vcNames = ["vcruntime140.dll", "msvcp140.dll"]
        var importsVC = false, dotNet = false
        for program in programs {
            let found = BinaryScan.find(vcNames + ["mscoree.dll"], in: program)
            let local = vcNames.contains { fileManager.fileExists(atPath: program.deletingLastPathComponent().appendingPathComponent($0).path) }
            importsVC = importsVC || (!found.isDisjoint(with: vcNames) && !local)
            if program == game.executableURL { dotNet = found.contains("mscoree.dll") }
        }
        // Only when the program doesn't name Direct3D 10-12 either: games that offer both load Direct3D at run time
        // without importing it. The DirectX found is kept for the graphics choice either way.
        let vulkanOnly = KnownGames.vulkanOnly.contains(game.executableURL.lastPathComponent.lowercased()) || programs.contains {
            (PEImports.dlls(of: $0).map(PEImports.isVulkanOnly) ?? false)
                && DirectXUsage.detect(in: $0).isDisjoint(with: [.d3d10, .d3d11, .d3d12])
        }
        let stem = game.executableURL.deletingPathExtension().lastPathComponent
        let unity = fileManager.fileExists(atPath: exeDir.appendingPathComponent("UnityPlayer.dll").path)
            || fileManager.fileExists(atPath: exeDir.appendingPathComponent("\(stem)_Data/Managed").path)
            || fileManager.fileExists(atPath: exeDir.appendingPathComponent("\(stem)_Data/il2cpp_data").path)
        // An Unreal Engine game always draws with Direct3D 11 or 12 on Windows (the few Vulkan ones are caught above),
        // also where no file names it: the program can be packed (Returnal, 17 Dec: "DirectX: none found", so it was
        // given OpenGL, where a DirectX 12 game shows "Fatal error!").
        var usage = DirectXUsage.detect(game: game, fileManager: fileManager)
        if unreal, !vulkanOnly, usage.isDisjoint(with: [.d3d9, .d3d10, .d3d11, .d3d12]) { usage.formUnion([.d3d11, .d3d12]) }
        return GameTraits(usage: usage,
                          machine: (try? PEInspector.inspect(game.executableURL).machine) ?? .x64,
                          dlss: DLSSUsage.detect(in: game.folder, fileManager: fileManager), isUnreal: unreal,
                          shipsVisualCppInstaller: VisualCppRuntime.gameShipsInstaller(game, fileManager: fileManager),
                          importsVisualCpp: importsVC, isDotNet: dotNet, vulkanOnly: vulkanOnly,
                          unrealBehindLauncher: unreal && !unrealHere && !game.executableURL.lastPathComponent.lowercased().hasSuffix("-shipping.exe"),
                          isUnity: unity)
    }
}

extension GameTraits {
    /// Saved traits from before a field existed read as that field's default (Alloy keeps scans between launches).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(usage: try c.decode(DirectXUsage.self, forKey: .usage),
                  machine: try c.decode(PEMachine.self, forKey: .machine),
                  dlss: try c.decodeIfPresent(DLSSUsage.self, forKey: .dlss) ?? [],
                  isUnreal: try c.decodeIfPresent(Bool.self, forKey: .isUnreal) ?? false,
                  shipsVisualCppInstaller: try c.decodeIfPresent(Bool.self, forKey: .shipsVisualCppInstaller) ?? false,
                  importsVisualCpp: try c.decodeIfPresent(Bool.self, forKey: .importsVisualCpp) ?? false,
                  isDotNet: try c.decodeIfPresent(Bool.self, forKey: .isDotNet) ?? false,
                  vulkanOnly: try c.decodeIfPresent(Bool.self, forKey: .vulkanOnly) ?? false,
                  unrealBehindLauncher: try c.decodeIfPresent(Bool.self, forKey: .unrealBehindLauncher) ?? false,
                  isUnity: try c.decodeIfPresent(Bool.self, forKey: .isUnity) ?? false)
    }
}

/// The few games Alloy knows by their program's name, where the files alone mislead. Kept short on purpose:
/// only what was tested or reported.
public enum KnownGames {
    /// Vulkan games whose files also name Direct3D (through DLSS and similar libraries).
    static let vulkanOnly: Set<String> = ["enshrouded.exe"]
    /// Games measured on Alloy's DirectX 12 (Hogwarts Legacy: 14–17 Dec, with and without frame generation; Cyberpunk
    /// 2077: 10–17 Dec). They keep DirectX 12 where other Unreal games that also have DirectX 11 start on that.
    static let directX12Tested: Set<String> = ["hogwartslegacy.exe", "cyberpunk2077.exe"]

    static func isDirectX12Tested(_ program: String?) -> Bool {
        program.map { directX12Tested.contains(($0 as NSString).lastPathComponent.lowercased()) } ?? false
    }
}

/// Picks the runtime and graphics path for a newly added game, based on measured results
/// (docs/COMPATIBILITY.md, 2026-10-31): DXMT was fastest for DX11; D3DMetal 4.0 is the only path here with DX12.
public enum GraphicsDefaults {
    public struct Choice: Equatable, Sendable {
        public var runtime: WineRuntime?
        public var backend: GraphicsBackendKind
        public var reason: String
        /// An Unreal Engine game that also has DirectX 12 must be told to use DX11 on DXMT.
        public var forceDX11 = false
        /// MetalFX scaling (DLSS → MetalFX): on wherever the chosen path has it, as in the Balanced and Battery Saver modes.
        public var dlss = false
        /// The game ships DLSS Frame Generation and the chosen path runs it as MetalFX frame generation.
        public var frameGeneration = false
    }

    /// The engines a new game's environment may go on. Settings › Engine for new games left on Best (nil), or naming
    /// an engine that isn't installed any more: all of them, and the fastest graphics path picks. Naming an installed
    /// engine: only that one, with the best graphics path it has. Before, the choice only applied when no engine had
    /// a Metal path for the game, so a custom Wine picked there was passed over for Alloy's engine (HoMM 3 ERA, 21 Dec).
    public static func enginesForNewGames(_ runtimes: [WineRuntime], defaultRuntimeID: String?) -> [WineRuntime] {
        guard let id = defaultRuntimeID, let chosen = runtimes.first(where: { $0.id == id }) else { return runtimes }
        return [chosen]
    }

    /// A game that renders only with Direct3D 12. On this Mac only D3DMetal runs it, which people add themselves.
    public static func needsD3DMetal(_ usage: DirectXUsage) -> Bool {
        usage.contains(.d3d12) && usage.isDisjoint(with: [.d3d10, .d3d11])
    }

    public static func choose(traits: GameTraits, runtimes: [WineRuntime], preferredRuntime: WineRuntime?,
                              backend: WineBackend, program: String? = nil) -> Choice {
        // DLSS Frame Generation only works on the game's DirectX 12 path, which D3DMetal 4 runs with MetalFX frame
        // generation fed by the game's own depth and motion vectors. Not through Streamline, which won't load it.
        if traits.dlss.contains(.frameGeneration), !traits.dlss.contains(.streamline), traits.usage.contains(.d3d12), traits.machine != .x86,
           let r = runtimes.filter({ backend.capabilities(of: $0).metalFXFrameGeneration.contains(.d3dMetal) })
               .max(by: { ($0.version ?? "") < ($1.version ?? "") }) {
            return Choice(runtime: r, backend: .d3dMetal,
                          reason: "Ships DLSS Frame Generation: D3DMetal 4 runs it as MetalFX frame generation, using the game's own motion data.",
                          forceDX11: false, dlss: true, frameGeneration: true)
        }
        var choice = choose(usage: traits.usage, machine: traits.machine, runtimes: runtimes,
                            preferredRuntime: preferredRuntime, backend: backend,
                            directX12Tested: KnownGames.isDirectX12Tested(program))
        // A Vulkan game draws through MoltenVK whatever is chosen here. The DirectX its other files name (DLSS and
        // such) says nothing about it: Enshrouded read as "DirectX 12" and was sent from engine to engine (16 Dec).
        if traits.vulkanOnly {
            choice.reason = "Draws with Vulkan: it runs through MoltenVK, whichever graphics path is set."
            choice.forceDX11 = false
            choice.dlss = false
            return choice
        }
        choice.forceDX11 = forcesDX11(traits, on: choice.backend, program: program)
        // A Streamline game won't load the DLSS → MetalFX core, so it would only be told it has an NVIDIA GPU.
        if let runtime = choice.runtime, backend.capabilities(of: runtime).metalFXUpscaling.contains(choice.backend),
           !traits.dlss.contains(.streamline) {
            choice.dlss = true
            if traits.dlss.contains(.upscaling) { choice.reason += " DLSS → MetalFX on: the game ships DLSS." }
        }
        return choice
    }

    /// Unreal games that offer DirectX 12 start on Alloy's DirectX 11, its tested part (Jusant closed after 7 s on 12).
    /// Only games that have DirectX 11 at all: started with -dx11, one without it shows an error and quits (Gothic 1
    /// Remake: "RHI DX11 lack of", 16 Dec). And not games measured on Alloy's DirectX 12 (`KnownGames`), where -dx11
    /// would take away what was measured: ray tracing options and the game's own frame generation (Hogwarts Legacy).
    public static func forcesDX11(_ traits: GameTraits, on backend: GraphicsBackendKind, program: String? = nil) -> Bool {
        // Unity games too (-force-d3d11): Unity's DirectX 12 player shares textures between a Direct3D 11 and a 12
        // device, which the engine can't yet, so the picture stays black (Timberborn: "Got null handle from
        // IDXGIResource::GetSharedHandle" every frame, music playing).
        backend == .dxmt && (traits.isUnreal && !traits.unrealBehindLauncher || traits.isUnity)
            && traits.usage.contains(.d3d12) && traits.usage.contains(.d3d11)
            && !KnownGames.isDirectX12Tested(program)
    }

    public static func choose(usage: DirectXUsage, machine: PEMachine, runtimes: [WineRuntime],
                              preferredRuntime: WineRuntime?, backend: WineBackend, directX12Tested: Bool = false,
                              directX12OnEngine: Bool = DirectX12OnAlloy.systemAllows()) -> Choice {
        func usable(_ kind: GraphicsBackendKind) -> [WineRuntime] {
            runtimes.filter { backend.capabilities(of: $0).status(of: kind).isUsable }
        }
        func major(_ r: WineRuntime) -> Int { r.version.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0 }
        // With Settings › Engine for new games on Best, a program without DirectX 10–12 (DirectX 9, a launcher, a .NET
        // tool) goes on Alloy's own engine, which has WineD3D too: it went on the first Wine found, which is any Wine
        // app in /Applications (a 2022 Wine Devel, 21 Dec) before Alloy's engine.
        let fallback = preferredRuntime ?? usable(.dxmt).max(by: { major($0) < major($1) }) ?? runtimes.first
        let is64 = machine != .x86

        let dx11 = !usage.isDisjoint(with: [.d3d10, .d3d11])
        if dx11, let r = usable(.dxmt).max(by: { major($0) < major($1) }) {
            return Choice(runtime: r, backend: .dxmt,
                          reason: "Uses Direct3D 10/11: Alloy's engine measured fastest for DirectX 11 on this Mac.")
        }
        // A DirectX 12 game starts on Alloy's own engine, also when D3DMetal is on the Mac (the user, 17 Dec: "I want
        // it to start with Alloy game engine. Ask them to change if its not good."). For one day of 3.0.2's
        // preparation a DirectX 12-only game went to D3DMetal first; that never shipped. Where the engine has no
        // DirectX 12 (macOS 14), the D3DMetal choice below still applies.
        if is64, usage.contains(.d3d12), directX12OnEngine, let r = usable(.dxmt).first(where: { $0.hasDXMTD3D12 }) {
            let canSwitch = !usable(.d3dMetal).isEmpty
            return Choice(runtime: r, backend: .dxmt,
                          reason: "Uses Direct3D 12: Alloy's engine, where DirectX 12 is experimental. If the game doesn't run well, "
                              + (canSwitch ? "switch it to D3DMetal under Graphics." : "add Apple's D3DMetal and switch to it under Graphics."))
        }
        // D3DMetal is 64-bit only; prefer the newest Wine underneath (D3DMetal 4 needs CrossOver-based Wine 11).
        if is64, dx11 || usage.contains(.d3d12), let r = usable(.d3dMetal).max(by: { major($0) < major($1) }) {
            return Choice(runtime: r, backend: .d3dMetal,
                          reason: usage.contains(.d3d12) && !dx11
                              ? "Uses Direct3D 12: D3DMetal is the only DX12 path here."
                              : "Uses Direct3D 10/11: Alloy's engine isn't installed, so D3DMetal.")
        }
        // No D3DMetal (an Intel Mac, or it wasn't added): Wine's vkd3d runs DirectX 12 on Metal through MoltenVK.
        // Less complete than D3DMetal, but OpenGL can't run DirectX 12 at all.
        if usage.contains(.d3d12), !dx11, let r = usable(.vkd3d).first(where: { $0 == fallback }) ?? usable(.vkd3d).first {
            return Choice(runtime: r, backend: .vkd3d,
                          reason: "Uses Direct3D 12 and no D3DMetal is available here: Wine's vkd3d on Metal (through MoltenVK). Experimental.")
        }
        return Choice(runtime: fallback, backend: .wined3dOpenGL,
                      reason: usage.isEmpty ? "No Direct3D 10–12 usage detected: WineD3D (OpenGL)."
                                            : "Neither Alloy's engine nor D3DMetal suits this program: WineD3D (OpenGL).")
    }
}
