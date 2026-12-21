import Foundation

/// A one-click fix offered with a problem. A finding lists candidates in the order worth trying; the game page shows
/// the first one that would change something for this game, and the rest under More Fixes.
public enum DiagnosticFix: String, Hashable, CaseIterable, Sendable {
    case installVisualCpp, installDotNet, installDotNetFramework, addD3DMetal, forceDX11, advertiseAVX, turnOffDLSS, turnOffMetalFXUpscaling,
         syncOff, compatibilityMode, stopEnvironment, openSetup, addDLL, startGameProgram, inProcessGPU, repairEnvironment,
         letGameChooseDirectX, installDotNetDesktop, useAlloyEngine, leaveCompatibilityMode, startThroughSteam,
         olderShaderModel, newerShaderModel, highestShaderModel, turnOffSteamOverlay

    public var title: String {
        switch self {
        case .installVisualCpp: return "Install Visual C++"
        case .installDotNet: return "Install .NET"
        case .installDotNetFramework: return "Install Microsoft .NET…"
        case .addD3DMetal: return "Add D3DMetal…"
        case .forceDX11: return "Use DirectX 11"
        case .advertiseAVX: return "Turn On AVX"
        case .turnOffDLSS: return "Turn Off DLSS → MetalFX"
        case .turnOffMetalFXUpscaling: return "Turn Off MetalFX Upscaling"
        case .syncOff: return "Turn Off MSync"
        case .compatibilityMode: return "Try Compatibility Mode"
        case .stopEnvironment: return "Stop Everything in This Environment"
        case .openSetup: return "Install the Game Engine…"
        case .addDLL: return "Add DLL…"
        case .startGameProgram: return "Start the Game's Own Program"
        case .startThroughSteam: return "Start It Through Steam"
        case .inProcessGPU: return "Start It with --in-process-gpu"
        case .repairEnvironment: return "Repair This Environment"
        case .letGameChooseDirectX: return "Let the Game Choose DirectX"
        case .installDotNetDesktop: return "Install Microsoft .NET Desktop Runtime…"
        case .useAlloyEngine: return "Switch Back to Alloy’s Engine"
        case .leaveCompatibilityMode: return "Use Alloy’s Engine"
        case .olderShaderModel: return "Use Shader Model 6.0"
        case .newerShaderModel: return "Use Shader Model 6.6"
        case .highestShaderModel: return "Use Shader Model 6.7"
        case .turnOffSteamOverlay: return "Turn Off Steam Overlay"
        }
    }

    /// What the fix changed, said after it is applied.
    public var done: String {
        switch self {
        case .forceDX11: return "The game now starts with DirectX 11."
        case .advertiseAVX: return "Rosetta now tells the game the CPU has AVX."
        case .turnOffDLSS: return "DLSS → MetalFX is off."
        case .turnOffMetalFXUpscaling: return "MetalFX upscaling is off."
        case .syncOff: return "MSync is off; Wine's own synchronisation is used."
        case .compatibilityMode: return "Compatibility mode is on: the game runs with the engine's plain settings. Turn it off on the game page once the game works."
        case .stopEnvironment: return "Every program in this environment was stopped."
        case .startGameProgram: return "Alloy now starts the game's own program."
        case .startThroughSteam: return "Alloy now opens Steam and has it start the game, the way Steam's own Play button does."
        case .inProcessGPU: return "The game now starts with --in-process-gpu, so its window shows the picture."
        case .letGameChooseDirectX: return "Use DirectX 11 is off: the game starts with the DirectX it chooses itself."
        case .repairEnvironment: return "Alloy is completing this environment's Windows files. It takes about a minute."
        case .useAlloyEngine: return "The game is back on Alloy’s engine."
        case .leaveCompatibilityMode: return "Compatibility mode is off: the game runs on Alloy’s engine."
        case .olderShaderModel: return "The game is now told the Mac has Shader Model 6.0."
        case .newerShaderModel: return "The game is now told the Mac has Shader Model 6.6."
        case .highestShaderModel: return "The game is now told the Mac has Shader Model 6.7."
        case .turnOffSteamOverlay: return "Steam's overlay is off for every game (Settings › Steam overlay in games)."
        default: return ""
        }
    }

    /// Changes the game's own settings. Fixes the app carries out (installs, stopping, Setup) return false.
    @discardableResult
    public func apply(to game: inout Game) -> Bool {
        switch self {
        case .forceDX11: game.graphics.forceDX11 = true
        case .letGameChooseDirectX: game.graphics.forceDX11 = false
        case .advertiseAVX: game.graphics.advertiseAVX = true
        case .turnOffDLSS: game.graphics.dlss = false
        case .turnOffMetalFXUpscaling: game.graphics.metalFXSpatialFactor = nil
        case .syncOff: game.graphics.syncMode = .off
        case .compatibilityMode: game.graphics.backend = .wined3dOpenGL; game.graphics.metalFXSpatialFactor = nil
        case .useAlloyEngine: game.graphics.backend = .dxmt
        case .leaveCompatibilityMode: game.graphics.backend = .dxmt
        case .olderShaderModel: game.graphics.shaderModel = .older
        case .newerShaderModel: game.graphics.shaderModel = .newest
        case .highestShaderModel: game.graphics.shaderModel = .highest
        case .startGameProgram:
            guard let program = GameLauncherStub.realProgram(for: game) else { return false }
            if program.hasPrefix("../") {
                // The program is beside the folder the game was added from (bin/x64 next to bin/x64_dx12): the game
                // moves to its real folder, and takes its name if it was only named after the old one.
                let home = GameNaming.gameFolder(forProgram: game.folder.appendingPathComponent(program).standardizedFileURL)
                if GameNaming.isProgramFolder(game.name) || game.name == game.folder.lastPathComponent {
                    game.name = GameNaming.suggestedName(folder: home.folder, executable: home.relativePath)
                }
                game.folder = home.folder
                game.executableRelativePath = home.relativePath
            } else {
                game.executableRelativePath = program
            }
        case .startThroughSteam:
            guard GameStore.store(for: game) == nil, let entry = SteamLibrary.steamEntry(forProgram: game.executableURL) else { return false }
            game.folder = entry.steam.deletingLastPathComponent()
            game.executableRelativePath = entry.steam.lastPathComponent
            game.arguments = ["steam://rungameid/\(entry.appID)"]
        case .inProcessGPU:
            let edited = StoreLibraryScanner.editableArguments(of: game)
            guard !ChromiumGame.setsGPUProcess(edited) else { return false }
            game.arguments = StoreLibraryScanner.arguments(edited + [ChromiumGame.inProcessGPU], keepingAddressOf: game)
        default: return false
        }
        return true
    }

    /// Whether the fix would change anything for this game as it is set up now.
    public func applies(to game: Game, capabilities: BackendCapabilities?, traits: GameTraits?,
                        visualCppInstalled: Bool, dotNetInstalled: Bool, hasD3DMetal: Bool) -> Bool {
        let g = game.graphics
        switch self {
        case .installVisualCpp: return !visualCppInstalled
        case .installDotNet: return !dotNetInstalled
        case .addD3DMetal: return !hasD3DMetal
        // Only where the game has DirectX 11: with -dx11 a DirectX 12-only Unreal game shows an error and quits.
        case .forceDX11: return !g.forceDX11 && g.backend == .dxmt
            && ((traits?.isUnreal ?? false) && traits?.unrealBehindLauncher != true || (traits?.isUnity ?? false))
            && traits?.usage.contains(.d3d11) != false
        case .advertiseAVX: return !g.advertiseAVX && capabilities?.supportsAVXAdvertisement == true
        case .turnOffDLSS: return g.dlss
        case .turnOffMetalFXUpscaling: return g.metalFXSpatialFactor != nil
        case .syncOff: return g.syncMode != .off
        // Not for a game that only has DirectX 12: Compatibility mode (OpenGL) has none, so the game can't start there.
        case .compatibilityMode: return !g.backend.isCompatibilityMode && !(traits.map { DirectXUsage.onlyDirectX12($0.usage) } ?? false)
        case .leaveCompatibilityMode: return g.backend.isCompatibilityMode && capabilities?.status(of: .dxmt).isUsable != false
        case .installDotNetFramework, .installDotNetDesktop, .stopEnvironment, .openSetup, .addDLL, .repairEnvironment: return true
        // A setting of Alloy's, not the game's: offered only while it is on (`SteamOverlay.stuckFinding`).
        case .turnOffSteamOverlay: return true
        case .useAlloyEngine: return g.backend == .d3dMetal && capabilities?.status(of: .dxmt).isUsable == true
        case .letGameChooseDirectX: return g.forceDX11
        case .olderShaderModel: return g.backend == .dxmt && g.shaderModel != .older
        case .newerShaderModel: return g.backend == .dxmt && g.shaderModel != .newest
        case .highestShaderModel: return g.backend == .dxmt && g.shaderModel != .highest
        case .startGameProgram: return GameLauncherStub.realProgram(for: game) != nil
        case .startThroughSteam: return GameStore.store(for: game) == nil && SteamLibrary.steamEntry(forProgram: game.executableURL) != nil
        case .inProcessGPU: return !ChromiumGame.setsGPUProcess(StoreLibraryScanner.editableArguments(of: game))
        }
    }
}
