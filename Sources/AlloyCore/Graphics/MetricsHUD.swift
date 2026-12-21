import Foundation
import notify

/// Apple's Metal performance HUD (FPS, frame time, memory), shown or hidden while a game runs.
///
/// The HUD exists only in processes started with `MTL_HUD_ENABLED=1`. With `MTL_HUD_HIDDEN=1` as well it loads hidden,
/// so a game that starts with metrics hidden has them hidden in every one of its processes (a launcher and the game,
/// say). The HUD hides and shows when the system notification below is posted, the same thing its own menu item does.
/// The notification reaches every process with the HUD loaded, and they all started hidden, so they stay in step: one
/// press shows the metrics everywhere, the next hides them. A game in another app with its HUD on toggles too.
public enum MetricsHUD {
    public static let toggleNotification = "com.apple.metal.hud.notify.ToggleEnabled"

    public static func toggle() { notify_post(toggleNotification) }

    /// What the HUD's lines mean, for the app's text. The HUD always shows the size of the picture macOS gets (the
    /// second line); `layerscale` adds its Retina scale. While MetalFX scales the game, its "MetalFX" section shows
    /// Scaling Input Res (what the game renders) and Scaling Target Res (what it is scaled to).
    public static let resolutionHelp = "Resolution: the second line is the size of the picture on screen, the line below it its Retina scale. While MetalFX scaling runs, a MetalFX section adds Scaling Input Res (what the game renders) and Scaling Target Res (what it's scaled to). Rendering at a lower input resolution is faster; a lower in-game resolution lowers it."

    /// Shown at the top left of the HUD, with the GPU's name moved to the line below (see `engineNameVariable`).
    public static let engineName = "Alloy Game Engine"
    /// Read by Alloy's library in the game's processes (helpers/frame-gen, `AlloyFG_HUDLabel`), which puts the name in
    /// the HUD: Apple's HUD has no setting for it.
    public static let engineNameVariable = "ALLOY_HUD_LABEL"

    /// Environment for a game's processes: Apple's default HUD, and hidden until the shortcut shows it unless `shown`.
    /// `layerscale` adds the Retina scale under the HUD's resolution line (the MetalFX section shows when MetalFX runs).
    /// `MTL_HUD_LOG_ENABLED` writes frame times to the game's output while the HUD is shown, for `PerformanceRecord`.
    public static func environment(shown: Bool) -> [String: String] {
        var env = ["MTL_HUD_ENABLED": "1", "MTL_HUD_EXTRA_ELEMENTS": "layerscale", "MTL_HUD_LOG_ENABLED": "1"]
        if !shown { env["MTL_HUD_HIDDEN"] = "1" }
        return env
    }

    /// The name at the top of the HUD: the graphics path the game was started with, so a game on D3DMetal never shows
    /// "Alloy Game Engine" (a 16 Dec report found that confusing).
    public static func label(for backend: GraphicsBackendKind) -> String {
        switch backend {
        case .dxmt: return engineName
        case .d3dMetal: return "D3DMetal"
        case .wined3dOpenGL: return "WineD3D (OpenGL)"
        case .wined3dVulkan: return "WineD3D (Vulkan)"
        case .dxvk: return "DXVK"
        case .vkd3d: return "vkd3d"
        }
    }

    /// Loads Alloy's library (the one frame generation uses) to name the graphics path in the HUD. Windows programs
    /// only: with a library inserted, Wine can't reserve the DOS area that 16-bit programs need (see MetalGuard).
    static func insertEngineName(_ library: URL, into env: inout [String: String], machine: PEMachine,
                                 backend: GraphicsBackendKind = .dxmt) {
        guard [.x86, .x64, .arm64, .arm64ec].contains(machine) else { return }
        MetalGuard.insert(library, into: &env)
        env[engineNameVariable] = label(for: backend)
    }
}
