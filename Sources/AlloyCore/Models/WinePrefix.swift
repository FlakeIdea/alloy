import Foundation

public enum PrefixOrigin: String, Codable, Sendable {
    /// Created and owned by Alloy.
    case alloy

    /// Environments saved under the app's former names have origin "metalgate" or "wildrun".
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "metalgate" || raw == "wildrun" { self = .alloy; return }
        guard let value = PrefixOrigin(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown origin \(raw)"))
        }
        self = value
    }
}

public struct WinePrefix: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var path: URL
    public var runtimeID: String?
    /// "win64" for Alloy prefixes. Wine ≥ 9 on macOS runs 32-bit programs in a win64 prefix (new WoW64).
    public var architecture: String
    public var createdAt: Date
    public var origin: PrefixOrigin

    public init(id: UUID = UUID(), name: String, path: URL, runtimeID: String? = nil,
                architecture: String = "win64", createdAt: Date = Date(), origin: PrefixOrigin = .alloy) {
        self.id = id
        self.name = name
        self.path = path
        self.runtimeID = runtimeID
        self.architecture = architecture
        self.createdAt = createdAt
        self.origin = origin
    }

    /// `wineboot` writes system.reg when it finishes initialising a prefix.
    public func isInitialized(fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: path.appendingPathComponent("system.reg").path)
    }

    /// Waits for `isInitialized` after `wineboot --init` has exited. Wine writes the environment's registry when its
    /// server closes, a few seconds after the setup program itself is done (measured: exit at 8 s, system.reg at 16 s),
    /// so an environment asked at once looks unfinished and the first program started in it was refused.
    @discardableResult
    public func waitUntilInitialized(timeout: TimeInterval = 40, fileManager: FileManager = .default) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !isInitialized(fileManager: fileManager) {
            if Date() >= end { return false }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return true
    }

    public var system32: URL { path.appendingPathComponent("drive_c/windows/system32") }

    /// How many of the engine's Windows DLLs may be absent from a finished environment: a few are never copied
    /// (measured on eight environments made by engine 3.0.2: 15 to 17 of about 600, in each folder).
    public static let missingSystemFilesAllowed = 60

    /// The environment's Windows folders lack many of the engine's DLLs: its first setup was cut short (Alloy quit,
    /// Stop, the Mac slept). Wine then loads none of the missing ones, so programs stop with "Library bcrypt.dll not
    /// found" or "could not load kernel32.dll, status c0000135" (BeamNG.drive, 16 Dec: the 32-bit folder was partly
    /// filled). `system.reg` is there all the same, so `isInitialized` can't tell, and Wine's own refresh
    /// (`wineboot --update`) doesn't fill the folders in: it starts the 32-bit installer from the very folder that is
    /// empty. Counted against the engine's own DLL folders; nil when the engine isn't laid out that way.
    public func missingSystemFiles(for runtime: WineRuntime, fileManager: FileManager = .default) -> Int? {
        guard isInitialized(fileManager: fileManager) else { return nil }
        let lib = runtime.wineBinary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/wine")
        var pairs = [("x86_64-windows", "system32")]
        if architecture == "win64" { pairs.append(("i386-windows", "syswow64")) } else { pairs = [("i386-windows", "system32")] }
        var worst: Int?
        for (engineFolder, windowsFolder) in pairs {
            guard let shipped = try? fileManager.contentsOfDirectory(atPath: lib.appendingPathComponent(engineFolder).path),
                  shipped.count > 100 else { continue }
            let present = Set(((try? fileManager.contentsOfDirectory(
                atPath: path.appendingPathComponent("drive_c/windows/\(windowsFolder)").path)) ?? []).map { $0.lowercased() })
            let missing = shipped.filter { $0.lowercased().hasSuffix(".dll") && !present.contains($0.lowercased()) }.count
            worst = max(worst ?? 0, missing)
        }
        return worst
    }

    public func isIncomplete(for runtime: WineRuntime, fileManager: FileManager = .default) -> Bool {
        if (missingSystemFiles(for: runtime, fileManager: fileManager) ?? 0) > Self.missingSystemFilesAllowed { return true }
        return setupReachedItsEnd(for: runtime, fileManager: fileManager) == false
            && !repairWasTried(for: runtime, fileManager: fileManager)
    }

    /// The last thing Wine's setup does is add its root devices (wineboot.c, `install_root_pnp_devices`, after the
    /// 64-bit and 32-bit halves of wine.inf), which leaves `Enum\ROOT\WINE\WINEBUS` in the registry. A setup cut
    /// short late has every file and still lacks what comes last. Measured on engine 3.0.2 (a setup takes 49 s):
    /// stopped at 44 s, 15 files missing like a good environment, but no winebus, winehid or winebth service (no
    /// controllers) and 749 registry keys short, among them the 32-bit certificate providers Steam checks its
    /// downloads with. Stopped at 24 s, no `nsiproxy` service either: `GetAdaptersAddresses` fails for every program
    /// (ipconfig exits 1), which is Steam's "Unexpected Transport Error (0x3008)": its web helper can't reach
    /// steam.exe. `.update-timestamp` can't tell: Wine writes it first. nil when the engine's wineboot doesn't add
    /// that device, or the registry can't be read.
    public func setupReachedItsEnd(for runtime: WineRuntime, fileManager: FileManager = .default) -> Bool? {
        guard isInitialized(fileManager: fileManager) else { return nil }
        let lib = runtime.wineBinary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/wine")
        let machine = architecture == "win64" ? "x86_64-windows" : "i386-windows"
        guard let wineboot = try? Data(contentsOf: lib.appendingPathComponent(machine).appendingPathComponent("wineboot.exe"), options: .mappedIfSafe),
              wineboot.range(of: Data(#"root\wine\winebus"#.utf8)) != nil,
              let registry = try? Data(contentsOf: path.appendingPathComponent("system.reg"), options: .mappedIfSafe) else { return nil }
        return String(decoding: registry, as: UTF8.self)
            .range(of: #"\\Enum\\ROOT\\WINE\\WINEBUS]"#, options: .caseInsensitive) != nil
    }

    /// Wine writes the registry when its server closes, a few seconds after a repair's own program is done. Waits
    /// for the last step to show there, so the next check doesn't read the old file.
    @discardableResult
    public func waitUntilSetupIsWritten(for runtime: WineRuntime, timeout: TimeInterval = 40, fileManager: FileManager = .default) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while setupReachedItsEnd(for: runtime, fileManager: fileManager) == false {
            if Date() >= end { return false }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return true
    }

    /// A repair that didn't bring the last step is not tried again at every start: the engine is noted here.
    private var repairNote: URL { path.appendingPathComponent(".alloy-setup-repair") }

    public func repairWasTried(for runtime: WineRuntime, fileManager: FileManager = .default) -> Bool {
        (try? String(contentsOf: repairNote, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == runtime.id
    }

    /// After a repair: keeps the note while the environment still looks unfinished, removes it once it is whole.
    public func noteRepair(for runtime: WineRuntime, fileManager: FileManager = .default) {
        if setupReachedItsEnd(for: runtime, fileManager: fileManager) == false {
            try? Data(runtime.id.utf8).write(to: repairNote, options: .atomic)
        } else {
            try? fileManager.removeItem(at: repairNote)
        }
    }

    /// Wine refreshes a prefix on the next start when `.update-timestamp` doesn't hold the modification time of the
    /// engine's wine.inf, as after moving the prefix to another engine. Started by a game, that refresh asks to
    /// download Wine Mono; Alloy runs it first itself, without that prompt.
    public func needsWineUpdate(for runtime: WineRuntime, fileManager: FileManager = .default) -> Bool {
        guard isInitialized(fileManager: fileManager) else { return false }
        let inf = runtime.wineBinary.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("share/wine/wine.inf")
        guard let modified = (try? fileManager.attributesOfItem(atPath: inf.path))?[.modificationDate] as? Date else { return false }
        let stamp = (try? String(contentsOf: path.appendingPathComponent(".update-timestamp"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if stamp == "disable" { return false }
        return stamp.split(separator: " ").first.map(String.init) != String(Int(modified.timeIntervalSince1970))
    }
}

public enum RuntimeKind: String, Codable, Sendable {
    case wineStable, wineDevel, wineStaging, gamePortingToolkit, homebrew, custom

    public var displayName: String {
        switch self {
        case .wineStable: return "Wine Stable"
        case .wineDevel: return "Wine Devel"
        case .wineStaging: return "Wine Staging"
        case .gamePortingToolkit: return "Game Porting Toolkit"
        case .homebrew: return "Wine (Homebrew)"
        case .custom: return "Custom Wine"
        }
    }
}

/// A Wine installation on disk.
public struct WineRuntime: Codable, Identifiable, Hashable, Sendable {
    public var id: String { wineBinary.path }
    public var kind: RuntimeKind
    public var wineBinary: URL
    /// Installation root (the directory containing `bin/`).
    public var root: URL
    public var version: String?
    public var architectures: [HostArchitecture]
    public var hasMoltenVK: Bool
    public var hasD3DMetal: Bool
    /// DXMT's builtin DLLs (`winemetal.dll` + `winemetal.so`) are installed in this runtime's lib/wine.
    public var hasDXMT: Bool
    /// The engine's `d3d12.dll` is DXMT's own Direct3D 12 (DXMT main, built with `-Denable_d3d12=true`) instead of
    /// Wine's, so DXMT runs DirectX 12 games too. Only Alloy Game Engine DirectX 1–12, the test engine, has it.
    public var hasDXMTD3D12 = false
    /// The engine has Alloy's stand-in for a game's `amd_fidelityfx_dx12.dll`: the game's FSR 3.1 upscaling and frame
    /// generation are then done by MetalFX in DXMT's Direct3D 12. Only Alloy Game Engine DirectX 1–12, the test engine, has it.
    public var hasFidelityFXStandIn = false
    /// The engine has Alloy's own `sl.interposer.dll` (see `StreamlineStandIn`).
    public var hasStreamlineStandIn = false
    /// Wine's ntdll reads WINEMSYNC (CrossOver-derived builds: Mach-semaphore synchronisation).
    public var hasMSync: Bool
    /// Wine's ntdll reads WINEESYNC (Wine Staging and Game Porting Toolkit builds).
    public var hasESync: Bool
    /// An NVIDIA NGX shim that turns DLSS into MetalFX: DXMT's `nvngx.dll`, or D3DMetal's `nvngx-on-metalfx.dll`.
    public var hasNVNGX: Bool
    /// D3DMetal maps DLSS Frame Generation onto MetalFX frame interpolation (present in D3DMetal 4).
    public var hasFrameInterpolation: Bool
    /// kernelbase starts Steam's web helper with its compositor in-process, so Steam's windows draw
    /// (patches/wine, or Proton's equivalent). Without it they stay black.
    public var hasSteamWebHelperFix: Bool
    /// bcrypt and schannel are built with GnuTLS, so Windows programs can check certificates and use HTTPS.
    public var hasGnuTLS: Bool
    /// winegstreamer with GStreamer and its plugins in `lib/gstreamer-1.0`, so games can play videos (MP4/H.264).
    public var hasGStreamer: Bool
    /// ntdll starts each Windows program from a small app bundle in the games category (patches/wine/0003), so macOS
    /// turns on Game Mode for it in fullscreen, whoever starts it: Alloy, Steam or a game's own launcher.
    public var hasGameModeBundles: Bool
    /// DXMT reads `dxgi.maxFrameLatency` (patches/dxmt), so Alloy can limit how many frames are queued ahead of the
    /// GPU, which is most of the input delay players feel.
    public var hasFrameLatencyOption: Bool
    /// Wine's Mac driver reads `ALLOY_SCROLL_SPEED_PERCENT` (patches/wine/0009), so each game can have its own scroll
    /// speed.
    public var hasScrollSpeedOption: Bool
    /// Wine's Mac driver reads `AppDefaults\<exe>\Mac Driver\NativeGameWindow` (patches/wine/0022), so each game can
    /// opt into a native macOS window frame and optional free windowed cursor.
    public var hasNativeGameWindowOption: Bool
    /// ntdll reads `WINE_LARGE_ADDRESS_AWARE`, so 32-bit games can use 4 GB of memory instead of 2 GB.
    public var hasLargeAddressOption: Bool
    /// Name shown for Alloy-managed runtimes (from their manifest).
    public var customName: String?
    /// The engine's D3DMetal copy (`D3DMetalCompanion`), which programs set to D3DMetal start from. The engine is the
    /// same to environments; only its DirectX libraries differ.
    public var d3dMetalCompanion: URL?

    public init(kind: RuntimeKind, wineBinary: URL, root: URL, version: String? = nil,
                architectures: [HostArchitecture] = [], hasMoltenVK: Bool = false, hasD3DMetal: Bool = false,
                hasDXMT: Bool = false, hasMSync: Bool = false, hasESync: Bool = false,
                hasNVNGX: Bool = false, hasFrameInterpolation: Bool = false,
                hasSteamWebHelperFix: Bool = false, hasGnuTLS: Bool = false, hasGStreamer: Bool = false,
                hasGameModeBundles: Bool = false, hasFrameLatencyOption: Bool = false,
                hasScrollSpeedOption: Bool = false, hasNativeGameWindowOption: Bool = false,
                hasLargeAddressOption: Bool = false) {
        self.kind = kind
        self.wineBinary = wineBinary
        self.root = root
        self.version = version
        self.architectures = architectures
        self.hasMoltenVK = hasMoltenVK
        self.hasD3DMetal = hasD3DMetal
        self.hasDXMT = hasDXMT
        self.hasMSync = hasMSync
        self.hasESync = hasESync
        self.hasNVNGX = hasNVNGX
        self.hasFrameInterpolation = hasFrameInterpolation
        self.hasSteamWebHelperFix = hasSteamWebHelperFix
        self.hasGnuTLS = hasGnuTLS
        self.hasGStreamer = hasGStreamer
        self.hasGameModeBundles = hasGameModeBundles
        self.hasFrameLatencyOption = hasFrameLatencyOption
        self.hasScrollSpeedOption = hasScrollSpeedOption
        self.hasNativeGameWindowOption = hasNativeGameWindowOption
        self.hasLargeAddressOption = hasLargeAddressOption
    }

    public var displayName: String {
        // Game Porting Toolkit's Wine says "7.7 (Game Porting Toolkit 1.1)" whatever the toolkit's version; that note is
        // left out (the toolkit's real version is in its name).
        let shown = version?.replacingOccurrences(of: #"\s*\(Game Porting Toolkit[^)]*\)"#, with: "", options: .regularExpression)
        if let customName { return shown.map { "\(customName) · Wine \($0)" } ?? customName }
        return shown.map { "\(kind.displayName) \($0)" } ?? kind.displayName
    }

    public var requiresRosetta: Bool {
        // Intel Macs run x86_64 natively.
        SystemCheck.isAppleSilicon && !architectures.contains(.arm64) && architectures.contains(.x86_64)
    }

    public var wineserver: URL { wineBinary.deletingLastPathComponent().appendingPathComponent("wineserver") }

    /// The engine's files as programs on D3DMetal use them: its D3DMetal copy when it has one. Only for finding files
    /// and the program to start; the engine's identity (`id`) stays the engine's own.
    public var filesForD3DMetal: WineRuntime {
        guard let companion = d3dMetalCompanion else { return self }
        var copy = self
        copy.root = companion
        copy.wineBinary = companion.appendingPathComponent("bin/\(wineBinary.lastPathComponent)")
        copy.d3dMetalCompanion = nil
        return copy
    }
}
