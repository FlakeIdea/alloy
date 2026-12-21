import Foundation
import Testing
@testable import AlloyCore

/// A custom Wine picked in Settings › Engine for new games, and a game's environment moved to another engine
/// (HoMM 3 ERA on a custom Wine 8 build, 21 Dec).
@Suite struct CustomEngineChoiceTests {
    private let backend = WineBackend(applicationDirectories: [], installRoots: [], versionProbe: { _ in nil })

    /// Alloy's own engine (DXMT with DirectX 12) and a custom Wine with only WineD3D (OpenGL).
    private func engines(in dir: TempDir) -> (alloy: WineRuntime, custom: WineRuntime) {
        var custom = makeFakeRuntime(in: dir, kind: .custom)
        custom.version = nil
        custom.customName = "Custom Wine 8.0.1 (WineskinCX 23.7.1-2)"
        var alloy = custom
        alloy.wineBinary = URL(fileURLWithPath: "/home/someone/Library/Application Support/Alloy/Runtimes/alloy-dxmt/wine/bin/wine")
        alloy.customName = "Alloy Game Engine DirectX 1–12"
        alloy.hasDXMT = true
        alloy.hasDXMTD3D12 = true
        return (alloy, custom)
    }

    @Test func anEnginePickedInSettingsIsUsedWithItsBestGraphicsPath() {
        let dir = TempDir()
        let (alloy, custom) = engines(in: dir)
        let all = [alloy, custom]
        let candidates = GraphicsDefaults.enginesForNewGames(all, defaultRuntimeID: custom.id)
        #expect(candidates == [custom])
        // A DirectX 11 game (and the DirectX 11 guess for a setup program) stays on the picked engine, with a graphics
        // path that engine has: never DXMT or D3DMetal on an engine without them.
        for usage: DirectXUsage in [[.d3d11], [.d3d9], [], [.d3d12]] {
            let choice = GraphicsDefaults.choose(usage: usage, machine: .x86, runtimes: candidates, preferredRuntime: custom, backend: backend)
            #expect(choice.runtime == custom)
            #expect(choice.backend == .wined3dOpenGL)
            #expect(backend.capabilities(of: custom).status(of: choice.backend).isUsable)
        }
        let traits = GameTraits(usage: [.d3d11], machine: .x64)
        #expect(GraphicsDefaults.choose(traits: traits, runtimes: candidates, preferredRuntime: custom, backend: backend).runtime == custom)
        // Picking Alloy's engine there gives it its fast path, as before.
        let onAlloy = GraphicsDefaults.choose(usage: [.d3d11], machine: .x64,
                                              runtimes: GraphicsDefaults.enginesForNewGames(all, defaultRuntimeID: alloy.id),
                                              preferredRuntime: alloy, backend: backend)
        #expect(onAlloy.runtime == alloy && onAlloy.backend == .dxmt)
    }

    @Test func bestStillPicksTheFastestEngine() {
        let dir = TempDir()
        let (alloy, custom) = engines(in: dir)
        let all = [custom, alloy]
        #expect(GraphicsDefaults.enginesForNewGames(all, defaultRuntimeID: nil) == all)
        // An engine picked in Settings that was removed since: as Best.
        #expect(GraphicsDefaults.enginesForNewGames(all, defaultRuntimeID: "/gone/bin/wine") == all)
        let choice = GraphicsDefaults.choose(usage: [.d3d11], machine: .x64, runtimes: all, preferredRuntime: nil, backend: backend)
        #expect(choice.runtime == alloy && choice.backend == .dxmt)
    }

    @Test func runAnywayMovesTheEnvironmentToTheGamesEngine() {
        let dir = TempDir()
        let (alloy, custom) = engines(in: dir)
        var prefix = makeInitializedPrefix(in: dir)
        prefix.runtimeID = alloy.id
        #expect(EngineChange.isNeeded(prefix: prefix, runtime: custom))
        #expect(!EngineChange.isNeeded(prefix: prefix, runtime: alloy))
        // Environments from before Alloy kept an engine aren't a change.
        var unknown = prefix; unknown.runtimeID = nil
        #expect(!EngineChange.isNeeded(prefix: unknown, runtime: custom))

        var picked = Game(name: "HoMM 3 ERA", folder: dir.url, executableRelativePath: "h3era.exe", prefixID: prefix.id)
        picked.runtimeID = custom.id
        picked.graphics.backend = .dxmt
        var namedOld = Game(name: "Other", folder: dir.url, executableRelativePath: "other.exe", prefixID: prefix.id)
        namedOld.runtimeID = alloy.id
        namedOld.graphics.backend = .wined3dOpenGL
        var elsewhere = Game(name: "Elsewhere", folder: dir.url, executableRelativePath: "x.exe", prefixID: UUID())
        elsewhere.graphics.backend = .dxmt

        let moved = EngineChange.move(prefix: prefix, to: custom, games: [picked, namedOld, elsewhere],
                                      capabilities: backend.capabilities(of: custom)) { game in
            GraphicsDefaults.choose(usage: [.d3d9], machine: .x86, runtimes: [custom], preferredRuntime: custom, backend: backend).backend
        }
        // The environment belongs to the new engine: no question on the next start, and the backend's check agrees.
        #expect(moved.prefix.runtimeID == custom.id)
        #expect(!EngineChange.isNeeded(prefix: moved.prefix, runtime: custom))
        let game = moved.games.first { $0.id == picked.id }
        // The player's pick stays (Alloy doesn't offer another engine for it), on a path the engine has.
        #expect(game?.runtimeID == custom.id)
        #expect(game?.graphics.backend == .wined3dOpenGL)
        // A game that named the old engine follows the environment; its path already works there.
        #expect(moved.games.first { $0.id == namedOld.id }?.runtimeID == nil)
        #expect(!moved.games.contains { $0.id == elsewhere.id })
    }

    @Test func theQuestionAndTheErrorNameEnginesNotFolders() throws {
        let dir = TempDir()
        let (alloy, custom) = engines(in: dir)
        let from = EngineChange.engineName(id: alloy.id, among: [alloy, custom])
        #expect(from == "Alloy Game Engine DirectX 1–12")
        // An engine no longer installed: no folder either.
        #expect(EngineChange.engineName(id: "/home/someone/Library/Application Support/Alloy/Runtimes/old/wine/bin/wine",
                                        among: [custom]) == "another game engine")
        let message = EngineChange.message(game: "HoMM 3 ERA", environment: "HoMM 3 ERA", from: from, to: custom.displayName,
                                           otherGames: ["Other"], savesBackedUp: true)
        #expect(!message.contains("/"))
        #expect(message.contains("Custom Wine 8.0.1") && message.contains("Alloy Game Engine DirectX 1–12"))
        #expect(message.contains("older one can break"))
        #expect(!EngineChange.title(game: "HoMM 3 ERA", engine: custom.displayName).contains("/"))

        // The check behind Play: the engine's folder (with the home folder in it) isn't in its text.
        var prefix = makeInitializedPrefix(in: dir)
        prefix.runtimeID = alloy.id
        do {
            _ = try backend.wineToolCommand(["reg"], prefix: prefix, runtime: custom)
            Issue.record("expected the mismatch error")
        } catch let error as AlloyError {
            guard case .prefixRuntimeMismatch = error else { Issue.record("unexpected \(error)"); return }
            let text = error.errorDescription ?? ""
            #expect(!text.contains("/"))
            #expect(text.contains(custom.displayName))
        }
    }
}
