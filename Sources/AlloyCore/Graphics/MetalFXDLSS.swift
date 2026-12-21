import Foundation

/// NVIDIA DLSS libraries a game ships. Found by file name; nothing is loaded or run.
public struct DLSSUsage: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// `nvngx_dlss.dll`: DLSS Super Resolution (upscaling).
    public static let upscaling = DLSSUsage(rawValue: 1 << 0)
    /// `nvngx_dlssg.dll`: DLSS Frame Generation.
    public static let frameGeneration = DLSSUsage(rawValue: 1 << 1)
    /// AMD FidelityFX (FSR 3 and later) libraries, which can include FSR Frame Generation. Unlike DLSS it runs in the
    /// game's own shaders, so it needs nothing from the Mac's graphics layer.
    public static let amdFidelityFX = DLSSUsage(rawValue: 1 << 2)
    /// `sl.interposer.dll`: the game reaches DLSS through NVIDIA Streamline. Streamline loads the DLSS core
    /// (`nvngx.dll`) only when the file carries NVIDIA's own code signature ("does not have the secondary NVIDIA
    /// signature - Streamline will not load unsecured modules", in `sl.common.dll`). The DLSS → MetalFX core in Apple's
    /// Game Porting Toolkit is signed by Apple Inc., so such a game never offers DLSS or DLSS Frame Generation on a Mac.
    /// Found in Cyberpunk 2077 2.3 (Game Porting Toolkit 3.0): DLSS missing from its menu while D3DMetal reported an
    /// NVIDIA GPU, and Streamline's loader skipping any core without that signature.
    public static let streamline = DLSSUsage(rawValue: 1 << 3)

    static let all: DLSSUsage = [.upscaling, .frameGeneration, .amdFidelityFX, .streamline]

    /// Said wherever Alloy would otherwise tell people to turn DLSS on in a Streamline game.
    public static let streamlineNote = "This game loads DLSS through NVIDIA Streamline, which only accepts DLSS files signed by NVIDIA. The Mac's DLSS → MetalFX file is Apple's, so the game won't offer DLSS or DLSS Frame Generation; use its FSR or XeSS settings instead."

    /// The same game on Alloy's own engine, where the engine's stand-in for Streamline is what loads: the game's
    /// menu offers DLSS Frame Generation with Alloy's DLSS switch on or off (Cyberpunk 2077, 17 December: a player
    /// asked why the game offered DLSS with the switch off, while this row said it wouldn't).
    public static let streamlineNoteOnAlloyEngine = "DLSS Frame Generation works in this game on Alloy's engine, with this switch on or off: turn it on in the game's graphics settings, and Alloy makes the frames in between from the game's own motion data. This switch is only for DLSS upscaling, which this game doesn't offer on a Mac (it loads it through NVIDIA Streamline); use its FSR or XeSS upscaling instead."

    static func kind(of fileName: String) -> DLSSUsage? {
        switch fileName {
        case "nvngx_dlss.dll": return .upscaling
        case "nvngx_dlssg.dll": return .frameGeneration
        case "sl.interposer.dll": return .streamline
        default:
            return fileName.hasSuffix(".dll") && ["amd_fidelityfx_", "ffx_fsr3", "ffx_frameinterpolation"].contains(where: fileName.hasPrefix)
                ? .amdFidelityFX : nil
        }
    }

    /// Unreal Engine keeps these under `Engine/Plugins/.../Binaries/ThirdParty/Win64`, so the whole folder is walked.
    public static func detect(in folder: URL, fileManager: FileManager = .default, maxEntries: Int = 100_000) -> DLSSUsage {
        guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: DLSSUsage = []
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > maxEntries { break }
            guard let kind = kind(of: url.lastPathComponent.lowercased()) else { continue }
            found.insert(kind)
            if found == all { break }
        }
        return found
    }
}

/// Lets games that support NVIDIA DLSS use Apple MetalFX instead, the way CrossOver's game bottles do:
/// the graphics layer reports an NVIDIA GPU, the game finds an NGX "core" (`nvngx.dll`) through the registry,
/// and that shim runs MetalFX upscaling (and, in D3DMetal 4, MetalFX frame interpolation for DLSS Frame Generation).
public enum MetalFXDLSS {
    /// The game ships NVIDIA's DLSS (upscaling or frame generation), so telling it the Mac has an NVIDIA GPU helps.
    public static func shipsDLSS(_ usage: DLSSUsage) -> Bool {
        usage.contains(.upscaling) || usage.contains(.frameGeneration)
    }
    /// Where games look for the NGX core. The value is the folder that holds `nvngx.dll`.
    public static let registryKey = #"HKLM\Software\NVIDIA Corporation\Global\NGXCore"#
    public static let registryPath = #"C:\windows\system32"#

    /// Environment variable that turns the translation on in each layer.
    /// Whether a launch really switched DLSS → MetalFX on: the game's DLSS setting alone doesn't say, since Compatibility
    /// mode, a game known to ship no DLSS and an engine without MetalFX all start it without (WineBackend).
    public static func isOn(in environment: [String: String], backend: GraphicsBackendKind) -> Bool {
        environmentKey(for: backend).map { environment[$0] == "1" } ?? false
    }

    public static func environmentKey(for backend: GraphicsBackendKind) -> String? {
        switch backend {
        case .d3dMetal: return "D3DM_ENABLE_METALFX"
        case .dxmt: return "DXMT_ENABLE_NVEXT"
        default: return nil
        }
    }

    /// What D3DMetal's DXGI reports as the graphics card while its MetalFX switch is on. The switch alone changes only
    /// the vendor: measured with GPTK 3.0 on an M4, DXGI then said vendor 0x10DE (NVIDIA) but device 0x66AF and
    /// "AMD Compatibility Mode", while D3DMetal's NVAPI said "RTX 4090". Cyberpunk 2077 then offered AMD FSR but not
    /// DLSS. These make DXGI agree with NVAPI (vendor 0x10DE, device 0x2684, "NVIDIA GeForce RTX 4090", checked the
    /// same way). A game's own variables still win.
    public static let d3dMetalAdapter = ["D3DM_DEVICE_ID": "0x2684", "D3DM_DEVICE_DESCRIPTION": "NVIDIA GeForce RTX 4090"]

    static func windowsLib(_ runtime: WineRuntime) -> URL { runtime.root.appendingPathComponent("lib/wine/x86_64-windows") }
    static func unixLib(_ runtime: WineRuntime) -> URL { runtime.root.appendingPathComponent("lib/wine/x86_64-unix") }

    /// Apple ships D3DMetal's shim as `nvngx-on-metalfx`; Wine looks it up as `nvngx`. Apple's Read Me says to
    /// rename both halves, so they are copied under the expected name (the originals stay).
    public static func provideD3DMetalShim(wineRoot: URL, fileManager: FileManager = .default) throws {
        let lib = wineRoot.appendingPathComponent("lib/wine")
        for (dir, ext) in [("x86_64-windows", "dll"), ("x86_64-unix", "so")] {
            let source = lib.appendingPathComponent("\(dir)/nvngx-on-metalfx.\(ext)")
            let target = lib.appendingPathComponent("\(dir)/nvngx.\(ext)")
            guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: target.path) else { continue }
            try fileManager.copyItem(at: source, to: target)
        }
    }

    /// Copies the runtime's `nvngx.dll` and `nvapi64.dll` into the environment's system32, keeping whatever was
    /// there in `alloy-backup/nvngx`. Only Alloy-managed environments and runtimes are changed.
    public static func installShims(from runtime: WineRuntime, into prefix: WinePrefix, runtimeIsManaged: Bool,
                                    fileManager: FileManager = .default) throws {
        guard prefix.isInitialized() else { throw AlloyError.prefixNotInitialized(name: prefix.name) }
        let win = windowsLib(runtime)
        if !fileManager.fileExists(atPath: win.appendingPathComponent("nvngx.dll").path) {
            guard runtimeIsManaged else {
                throw AlloyError.graphicsBackendUnavailable(backend: "DLSS → MetalFX",
                    reason: "\(runtime.displayName) has no nvngx.dll, and Alloy only changes runtimes it manages.")
            }
            try provideD3DMetalShim(wineRoot: runtime.root, fileManager: fileManager)
        }
        let backup = prefix.path.appendingPathComponent("alloy-backup/nvngx")
        do {
            try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
            for name in ["nvngx.dll", "nvapi64.dll"] {
                let source = win.appendingPathComponent(name)
                guard fileManager.fileExists(atPath: source.path) else {
                    throw AlloyError.graphicsBackendUnavailable(backend: "DLSS → MetalFX", reason: "\(runtime.displayName) has no \(name).")
                }
                let target = prefix.system32.appendingPathComponent(name)
                if fileManager.contentsEqual(atPath: source.path, andPath: target.path) { continue }
                if fileManager.fileExists(atPath: target.path) {
                    let saved = backup.appendingPathComponent(name)
                    if !fileManager.fileExists(atPath: saved.path) { try fileManager.copyItem(at: target, to: saved) }
                    try fileManager.removeItem(at: target)
                }
                try fileManager.copyItem(at: source, to: target)
            }
        } catch let error as AlloyError {
            throw error
        } catch {
            throw AlloyError.persistenceFailed("Could not install the DLSS → MetalFX files: \(error.localizedDescription)")
        }
    }

    /// True when the environment's registry already tells games where the NGX core is.
    public static func hasRegistryPath(_ prefix: WinePrefix) -> Bool {
        guard let text = try? String(contentsOf: prefix.path.appendingPathComponent("system.reg"), encoding: .utf8) else { return false }
        var inKey = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                inKey = line.lowercased().hasPrefix(#"[software\\nvidia corporation\\global\\ngxcore]"#)
            } else if inKey && line.lowercased().hasPrefix(#""fullpath"="#) {
                return true
            }
        }
        return false
    }

    /// Wine's own `reg.exe`, run with the game's environment (same prefix and sync mode) so it shares the
    /// game's wineserver. No program from the game is run.
    public static func registryCommand(like launch: LaunchCommand) -> LaunchCommand {
        LaunchCommand(executable: launch.executable,
                      arguments: ["reg", "add", registryKey, "/v", "FullPath", "/t", "REG_SZ", "/d", registryPath, "/f"],
                      environment: launch.environment)
    }
}

/// Whether a game can show generated frames between the ones it renders, and why not. Frame generation needs the
/// game's own depth and motion vectors; without them in-between frames smear moving edges and the HUD, so Alloy
/// offers it only where the game provides that data.
public enum FrameGeneration: Equatable, Sendable {
    /// DLSS Frame Generation runs as MetalFX frame generation on this game's current path.
    case available
    /// The game ships DLSS Frame Generation; an installed D3DMetal 4 runtime can run it (the game page offers the switch).
    case switchAvailable
    /// The game ships DLSS Frame Generation, but no installed runtime has D3DMetal 4.
    case needsD3DMetal4
    /// The game ships DLSS Frame Generation through NVIDIA Streamline, which won't load the Mac's DLSS → MetalFX core.
    case nvidiaSignedOnly
    /// The game ships AMD FidelityFX, which may include FSR Frame Generation, run by the game itself.
    case gameRuns
    /// The game provides no motion data for it.
    case unsupported

    public static func status(traits: GameTraits, graphics: GraphicsConfiguration, capabilities: BackendCapabilities?,
                              d3dMetal4Installed: Bool) -> FrameGeneration {
        if traits.dlss.contains(.frameGeneration) && traits.dlss.contains(.streamline) {
            return traits.dlss.contains(.amdFidelityFX) ? .gameRuns : .nvidiaSignedOnly
        }
        if traits.dlss.contains(.frameGeneration) {
            if capabilities?.metalFXFrameGeneration.contains(graphics.backend) == true && !graphics.forceDX11Applies && graphics.dlss {
                return .available
            }
            return d3dMetal4Installed ? .switchAvailable : .needsD3DMetal4
        }
        return traits.dlss.contains(.amdFidelityFX) ? .gameRuns : .unsupported
    }

    public var summary: String {
        switch self {
        case .available:
            return "On: turn on DLSS Frame Generation in the game's graphics settings. Apple MetalFX makes the extra frames from the game's own motion data. Best when the game already runs at 40 FPS or more; it adds a little input delay."
        case .switchAvailable:
            return "This game ships DLSS Frame Generation, which runs on its DirectX 12 path with D3DMetal 4: switch the game to D3DMetal to use it."
        case .needsD3DMetal4:
            return "This game ships DLSS Frame Generation. To use it, add D3DMetal 4 from Apple's Game Porting Toolkit."
        case .nvidiaSignedOnly:
            return DLSSUsage.streamlineNote
        case .gameRuns:
            return "This game includes AMD FidelityFX. If its settings offer FSR Frame Generation, you can turn it on there: the game makes the extra frames itself. Not yet tested in Alloy."
        case .unsupported:
            return "Not available: this game doesn't provide the motion data DLSS Frame Generation needs. Alloy frame generation, further down, can add frames from the motion in the picture instead."
        }
    }
}
