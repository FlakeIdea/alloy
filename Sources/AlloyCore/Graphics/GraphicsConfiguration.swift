import Foundation

/// DirectX translation paths Alloy knows how to configure. They are not interchangeable:
/// each has its own requirements, which `GraphicsCapabilityMatrix` checks.
public enum GraphicsBackendKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case wined3dOpenGL
    case wined3dVulkan
    case vkd3d
    case dxvk
    case d3dMetal
    case dxmt

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wined3dOpenGL: return "WineD3D (OpenGL)"
        case .wined3dVulkan: return "WineD3D (Vulkan via MoltenVK)"
        case .vkd3d: return "Wine vkd3d (D3D12 via MoltenVK)"
        case .dxvk: return "DXVK-macOS (D3D10/11 via MoltenVK)"
        case .d3dMetal: return "D3DMetal (Apple GPTK)"
        case .dxmt: return "Alloy Engine"
        }
    }

    /// A short, even name for lists of what an engine can do.
    public var shortName: String {
        switch self {
        case .wined3dOpenGL: return "WineD3D OpenGL"
        case .wined3dVulkan: return "WineD3D Vulkan"
        case .vkd3d: return "vkd3d"
        case .dxvk: return "DXVK"
        case .d3dMetal: return "D3DMetal"
        case .dxmt: return "Alloy Engine"
        }
    }

    public var directXVersions: String {
        switch self {
        case .wined3dOpenGL, .wined3dVulkan: return "DirectX 1–11"
        case .vkd3d: return "DirectX 12"
        case .dxvk, .dxmt: return "DirectX 10–11"
        case .d3dMetal: return "DirectX 11–12"
        }
    }

    public var licence: String {
        switch self {
        case .wined3dOpenGL, .wined3dVulkan, .vkd3d: return "LGPL-2.1+ (Wine)"
        case .dxvk: return "zlib (DXVK) + Apache-2.0 (MoltenVK)"
        case .d3dMetal: return "Proprietary Apple licence, supplied by the user and never bundled"
        case .dxmt: return "zlib (DXMT, 3Shain/dxmt)"
        }
    }
}

/// Sync primitives some Wine builds support. Upstream Wine has none of these as opt-in flags.
public enum SyncMode: String, Codable, CaseIterable, Sendable {
    /// MSync when the runtime has it, otherwise Wine's own synchronisation.
    case `default`
    /// Wine's own synchronisation, even where a faster mode exists.
    case off
    case esync
    case msync

    public var displayName: String {
        switch self {
        case .default: return "Automatic (MSync when available)"
        case .off: return "Off (Wine default)"
        case .esync: return "ESync"
        case .msync: return "MSync"
        }
    }
}

public enum QualityPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case highQuality
    case balanced
    case highFPS
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .highQuality: return "High Quality"
        case .balanced: return "Quality + Performance"
        case .highFPS: return "High FPS"
        case .custom: return "Custom"
        }
    }

    public var summary: String {
        switch self {
        case .highQuality: return "Prioritise visual fidelity. Accept lower frame rates as long as gameplay stays playable."
        case .balanced: return "Keep high graphics and hit the frame-rate target with consistent frame pacing. Default."
        case .highFPS: return "Prioritise responsiveness and 1% lows. Lowers expensive effects first, textures last."
        case .custom: return "Configure individual settings yourself."
        }
    }
}

/// Highest frame rate a game may render at. Games that render faster than the display can show present their frames
/// unevenly, which looks like stutter on ProMotion displays even at well over 120 FPS.
public enum FrameRateCap: Codable, Hashable, Sendable {
    /// The display's refresh rate (120 on ProMotion MacBook Pros), read when the game starts.
    case displayMaximum
    case off
    case fixed(Int)

    /// Frames per second to limit to, or nil for no limit.
    public func limit(displayRefreshRate: Int) -> Int? {
        switch self {
        case .displayMaximum: return displayRefreshRate > 0 ? displayRefreshRate : nil
        case .off: return nil
        case .fixed(let fps): return fps > 0 ? fps : nil
        }
    }

    /// Graphics paths with a frame limiter: DXMT, DXVK and D3DMetal.
    public static func isSupported(by backend: GraphicsBackendKind) -> Bool {
        [.dxmt, .dxvk, .d3dMetal].contains(backend)
    }
}

/// MetalFX spatial upscaling for games without DLSS: DXMT upscales each finished frame by a factor before the display
/// shows it. The game still renders at its own resolution, so the frame rate only rises when the in-game resolution is
/// lowered; at the same resolution the picture is sharper on a Retina display.
public enum MetalFXSpatialUpscaling {
    /// Factors offered in the app: whole numbers only. A game that renders at the window's size reaches the Retina
    /// pixel size at 2×.
    ///
    /// Wine's Mac driver enlarges a game's Metal layer to the display's pixels with a nearest-pixel filter. A whole
    /// factor lands on those pixels one for one. A factor such as 1.5× does not: on a 2× Retina display one pixel in
    /// every three is doubled, which makes text, edges and foliage look rough and grainy over the whole picture
    /// (seen in BeamNG.drive at 1800×1169 → 2700×1753, and in a Direct3D 11 test picture at 1.5× against 2×).
    public static let factors: [Double] = [2, 3]

    /// The factor a saved setting is read as: a fractional one becomes the next whole number (1.5× → 2×).
    public static func wholePixels(_ factor: Double) -> Double { validFactors.contains(factor) ? factor.rounded(.up) : factor }
    /// DXMT treats factors below 1 as 1. MetalFX on Apple silicon creates spatial scalers up to 4×.
    public static let validFactors: ClosedRange<Double> = 1...4

    /// The factor as DXMT's config parser reads it: digits with an optional decimal point.
    public static func configValue(_ factor: Double) -> String { String(format: "%g", factor) }

    public static func displayName(_ factor: Double) -> String { configValue(factor) + "×" }

    /// True when the setting would do nothing: Alloy's engine enlarges the finished picture in its DirectX 9–11
    /// swapchain only, and a game that renders with DirectX 12 alone presents through the DirectX 12 engine, which
    /// leaves the picture as it is. Such a game was offered Upscaling and the Sharp mode anyway, and Sharp also turned
    /// DLSS → MetalFX off (Cyberpunk 2077, a player's report: 2× on, no effect). `usage` nil (not scanned yet): offered.
    public static func hasNoEffect(usage: DirectXUsage?, backend: GraphicsBackendKind) -> Bool {
        guard backend == .dxmt, let usage else { return false }
        return usage.contains(.d3d12) && usage.isDisjoint(with: [.d3d9, .d3d10, .d3d11])
    }
}

/// Per-game graphics/launch configuration. Only options the selected runtime supports are applied.
public struct GraphicsConfiguration: Codable, Hashable, Sendable {
    public var backend: GraphicsBackendKind
    public var preset: QualityPreset
    public var targetFPS: Int
    /// Show the Metal performance HUD from the start. Without it the HUD starts hidden (see `MetricsHUD`).
    public var metalHUD: Bool
    public var syncMode: SyncMode
    public var advertiseAVX: Bool
    /// Frame limit for DXMT, DXVK and D3DMetal.
    public var frameRateCap: FrameRateCap
    /// DXVK only: where the DXVK state cache is written.
    public var shaderCachePath: String?
    /// Prefer the Unreal Engine `-dx11` path for games whose DX12 path fails.
    public var forceDX11: Bool
    /// Force DirectX 11 is for Alloy's engine (and OpenGL). On D3DMetal, which is chosen to run DirectX 12, it would
    /// only take DirectX 12 away: it stayed on after Expedition 33 and Phantom Blade Zero players switched to D3DMetal,
    /// so their games still started with -dx11. A player who wants it there types -dx11 under Launch arguments.
    public var forceDX11Applies: Bool { forceDX11 && backend != .d3dMetal }
    /// DLSS → MetalFX: games that support DLSS (and DLSS Frame Generation) use Apple MetalFX instead.
    public var dlss: Bool
    /// MetalFX spatial upscaling factor (DXMT), or nil for off.
    public var metalFXSpatialFactor: Double?
    /// How many frames the game may prepare ahead of the GPU (DXMT, see `FrameQueue`). Two unless changed.
    public var frameQueue: FrameQueue
    /// Alloy's own frame generation (`AlloyFrameGeneration`), for any game on a Metal graphics path. Off unless chosen.
    public var generatedFrames: Bool
    /// Frame generation by Apple MetalFX from the game's own motion data, done in the engine for games with AMD FSR 3.1
    /// (`FrameGenerationChoice.usesGameData`, Alloy Game Engine DirectX 1–12). Off unless chosen.
    public var metalFXFrameGeneration: Bool
    /// How added frames are shown (`FrameGenerationChoice.lowDelay`): each game frame as early as it can be, instead
    /// of every picture evenly spaced. For Alloy's own generator and for the engine's.
    public var generatedFramesLowDelay: Bool
    /// The video memory the game is told the Mac has, in megabytes (`VideoMemory`). Nil: Alloy picks it from the
    /// Mac's memory.
    public var videoMemoryMB: Int?
    /// What makes the engine's added frames (`FrameGenerator`). Nil: Alloy's pick (its own).
    public var frameGenerator: FrameGenerator?
    /// Megabytes of the game's memory the engine keeps in RAM (`MemoryKeeper`): nil = Alloy's pick, 0 = off.
    public var keepMemoryMB: Int?
    /// The shader model DirectX 12 games are told on Alloy's engine (`ShaderModel`). Automatic unless chosen.
    public var shaderModel: ShaderModel.Setting
    /// The graphics card games are told on Alloy's engine (`ReportedGraphicsCard`). Automatic unless chosen.
    public var graphicsCard: ReportedGraphicsCard.Setting = .automatic
    /// Games see the display's pixels instead of the size it looks like (`FullResolution`). Off unless chosen.
    public var fullResolution: Bool

    public init(backend: GraphicsBackendKind = .wined3dOpenGL,
                preset: QualityPreset = .balanced,
                targetFPS: Int = 60,
                metalHUD: Bool = false,
                syncMode: SyncMode = .default,
                advertiseAVX: Bool = true,
                frameRateCap: FrameRateCap = .displayMaximum,
                shaderCachePath: String? = nil,
                forceDX11: Bool = false,
                dlss: Bool = false,
                metalFXSpatialFactor: Double? = nil,
                frameQueue: FrameQueue = .standard,
                generatedFrames: Bool = false,
                metalFXFrameGeneration: Bool = false,
                generatedFramesLowDelay: Bool = false,
                videoMemoryMB: Int? = nil, keepMemoryMB: Int? = nil,
                frameGenerator: FrameGenerator? = nil, shaderModel: ShaderModel.Setting = .automatic,
                fullResolution: Bool = false, graphicsCard: ReportedGraphicsCard.Setting = .automatic) {
        self.backend = backend
        self.preset = preset
        self.targetFPS = targetFPS
        self.metalHUD = metalHUD
        self.syncMode = syncMode
        self.advertiseAVX = advertiseAVX
        self.frameRateCap = frameRateCap
        self.shaderCachePath = shaderCachePath
        self.forceDX11 = forceDX11
        self.dlss = dlss
        self.metalFXSpatialFactor = metalFXSpatialFactor
        self.frameQueue = frameQueue
        self.generatedFrames = generatedFrames
        self.metalFXFrameGeneration = metalFXFrameGeneration
        self.generatedFramesLowDelay = generatedFramesLowDelay
        self.videoMemoryMB = videoMemoryMB
        self.frameGenerator = frameGenerator
        self.keepMemoryMB = keepMemoryMB
        self.shaderModel = shaderModel
        self.fullResolution = fullResolution
        self.graphicsCard = graphicsCard
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GraphicsConfiguration()
        backend = try c.decodeIfPresent(GraphicsBackendKind.self, forKey: .backend) ?? d.backend
        preset = try c.decodeIfPresent(QualityPreset.self, forKey: .preset) ?? d.preset
        targetFPS = try c.decodeIfPresent(Int.self, forKey: .targetFPS) ?? d.targetFPS
        metalHUD = try c.decodeIfPresent(Bool.self, forKey: .metalHUD) ?? d.metalHUD
        syncMode = try c.decodeIfPresent(SyncMode.self, forKey: .syncMode) ?? d.syncMode
        advertiseAVX = try c.decodeIfPresent(Bool.self, forKey: .advertiseAVX) ?? d.advertiseAVX
        // Older settings had only a DXVK limit, 0 meaning off; games without one get the display maximum.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if let cap = try c.decodeIfPresent(FrameRateCap.self, forKey: .frameRateCap) {
            frameRateCap = cap
        } else if let dxvk = try legacy.decodeIfPresent(Int.self, forKey: .dxvkFrameRateLimit), dxvk > 0 {
            frameRateCap = .fixed(dxvk)
        } else {
            frameRateCap = d.frameRateCap
        }
        shaderCachePath = try c.decodeIfPresent(String.self, forKey: .shaderCachePath)
        forceDX11 = try c.decodeIfPresent(Bool.self, forKey: .forceDX11) ?? false
        dlss = try c.decodeIfPresent(Bool.self, forKey: .dlss) ?? false
        generatedFrames = try c.decodeIfPresent(Bool.self, forKey: .generatedFrames) ?? false
        metalFXFrameGeneration = try c.decodeIfPresent(Bool.self, forKey: .metalFXFrameGeneration) ?? false
        generatedFramesLowDelay = try c.decodeIfPresent(Bool.self, forKey: .generatedFramesLowDelay) ?? false
        videoMemoryMB = try c.decodeIfPresent(Int.self, forKey: .videoMemoryMB)
        frameGenerator = try c.decodeIfPresent(FrameGenerator.self, forKey: .frameGenerator)
        keepMemoryMB = try c.decodeIfPresent(Int.self, forKey: .keepMemoryMB)
        shaderModel = try c.decodeIfPresent(ShaderModel.Setting.self, forKey: .shaderModel) ?? .automatic
        graphicsCard = try c.decodeIfPresent(ReportedGraphicsCard.Setting.self, forKey: .graphicsCard) ?? .automatic
        fullResolution = try c.decodeIfPresent(Bool.self, forKey: .fullResolution) ?? false
        // 1.5× was offered until build 78; it reads as 2× now (see MetalFXSpatialUpscaling.factors).
        metalFXSpatialFactor = try c.decodeIfPresent(Double.self, forKey: .metalFXSpatialFactor).map(MetalFXSpatialUpscaling.wholePixels)
        // Up to Alloy 1.0 this was "lowInputDelay", on (one frame) by default. On was nearly always the default rather
        // than a choice, so it becomes the new default of two frames; turned off, the game kept its own choice.
        if let queue = try? c.decodeIfPresent(FrameQueue.self, forKey: .frameQueue) {
            frameQueue = queue
        } else if let low = try legacy.decodeIfPresent(Bool.self, forKey: .lowInputDelay), !low {
            frameQueue = .game
        } else {
            frameQueue = d.frameQueue
        }
    }

    private enum LegacyKeys: String, CodingKey { case dxvkFrameRateLimit, lowInputDelay }

    /// Frame-time budget for the target, e.g. 16.67 ms at 60 FPS.
    public var frameBudgetMilliseconds: Double { 1000.0 / Double(max(targetFPS, 1)) }
}

public enum CapabilityStatus: Equatable, Sendable {
    case available
    case experimental(String)
    case unavailable(String)

    public var isUsable: Bool {
        if case .unavailable = self { return false }
        return true
    }
}

/// What a given runtime can actually do. The UI only shows options whose status is usable.
public struct BackendCapabilities: Equatable, Sendable {
    public var graphics: [GraphicsBackendKind: CapabilityStatus]
    public var syncModes: [SyncMode]
    public var supportsMetalHUD: Bool
    public var supportsAVXAdvertisement: Bool
    public var notes: [String]
    /// Graphics paths on which DLSS is translated to MetalFX upscaling.
    public var metalFXUpscaling: Set<GraphicsBackendKind> = []
    /// Graphics paths on which DLSS Frame Generation is translated to MetalFX frame interpolation.
    public var metalFXFrameGeneration: Set<GraphicsBackendKind> = []
    /// Graphics paths on which a game's own AMD FSR 3.1 upscaling and frame generation are done by MetalFX (Alloy
    /// the experimental engine's stand-in for the game's FSR library), and the engine can generate frames from the same data itself.
    public var fsrOnMetalFX: Set<GraphicsBackendKind> = []
    /// Graphics paths on which a game's own DLSS Frame Generation works whatever Alloy's DLSS switch says: the engine
    /// loads its stand-in for NVIDIA's Streamline library (`StreamlineStandIn`) for every DirectX 12 game, and makes
    /// the frames in between from the depth and motion vectors the game hands over.
    public var dlssFrameGenerationByEngine: Set<GraphicsBackendKind> = []
    /// Graphics paths that can upscale any game's frames with MetalFX (DXMT's MetalFX swapchain).
    public var metalFXSpatialUpscaling: Set<GraphicsBackendKind> = []
    /// Graphics paths on which Alloy sets how many frames the game may queue (`FrameQueue`).
    public var frameQueue: Set<GraphicsBackendKind> = []
    /// The engine takes a per-game scroll speed (`ScrollSpeed`).
    public var scrollSpeed = false
    /// 32-bit games can be given 4 GB of address space (`LargeAddressSpace`).
    public var largeAddressSpace = false
    /// Graphics paths that give DirectX 12 games hardware ray tracing on this Mac (`RayTracing`).
    public var rayTracing: Set<GraphicsBackendKind> = []

    public func status(of backend: GraphicsBackendKind) -> CapabilityStatus {
        graphics[backend] ?? .unavailable("Not supported by this runtime.")
    }
}
