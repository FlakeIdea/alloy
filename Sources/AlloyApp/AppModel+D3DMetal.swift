import AlloyCore
import Foundation

/// D3DMetal on Alloy's own engine (`D3DMetalCompanion`): added once from Apple's Game Porting Toolkit, then given to
/// every Alloy engine, including ones installed later, from the copy of D3DMetal's files Alloy keeps.
extension AppModel {
    /// Alloy's engines that can take D3DMetal beside them.
    func enginesThatCanHaveD3DMetal() -> [WineRuntime] {
        let directory = runtimesDirectory
        var engines: [WineRuntime] = []
        for runtime in runtimes where D3DMetalCompanion.canHave(runtime, managedRuntimesDirectory: directory) {
            engines.append(runtime)
        }
        return engines
    }

    /// Keeps a copy of D3DMetal's files, then gives each engine its D3DMetal copy.
    func addD3DMetal(_ redist: D3DMetalRedistributable, to engines: [WineRuntime], alreadyKept: Bool = false) {
        importingD3DMetal = true
        let support = AppSettings.supportDirectory
        Task.detached {
            do {
                let kept = alreadyKept ? redist : try D3DMetalImporter.keep(redist, supportDirectory: support)
                for engine in engines { try D3DMetalCompanion.build(for: engine, redist: kept) }
                await MainActor.run { self.importingD3DMetal = false; self.refreshRuntimes() }
            } catch {
                await MainActor.run {
                    self.importingD3DMetal = false
                    self.pendingBackendSwitch = nil
                    self.report(error, title: "Couldn't add D3DMetal")
                }
            }
        }
    }

    /// An engine installed or updated after D3DMetal was added gets it too, from Alloy's copy. Each engine is tried
    /// once per session, so a failure doesn't repeat on every refresh.
    func addKeptD3DMetalToNewEngines() {
        let directory = runtimesDirectory
        let missing = runtimes.filter { runtime in
            runtime.d3dMetalCompanion == nil && !d3dMetalCompanionTried.contains(runtime.id)
                && D3DMetalCompanion.canHave(runtime, managedRuntimesDirectory: directory)
        }
        guard !missing.isEmpty, !importingD3DMetal else { return }
        let support = AppSettings.supportDirectory
        d3dMetalCompanionTried.formUnion(missing.map(\.id))
        Task.detached(priority: .utility) {
            guard let kept = D3DMetalImporter.keptCopy(supportDirectory: support) else { return }
            var added = false
            for engine in missing where (try? D3DMetalCompanion.build(for: engine, redist: kept)) != nil { added = true }
            if added { await MainActor.run { self.refreshRuntimes() } }
        }
    }

    /// Whether the game can be put on D3DMetal without leaving its environment's engine family: a store game only on
    /// its store's engine, any other game on any installed engine that has it.
    func canUseD3DMetal(_ game: Game) -> Bool {
        if StoreGameHome.home(of: game, among: ownPrefixes) != nil {
            return capabilities(for: game)?.status(of: .d3dMetal).isUsable == true
        }
        return hasD3DMetal
    }

    /// Whether D3DMetal 4's frame generation is within reach of the game (the same rule as `canUseD3DMetal`).
    func canUseFrameGeneration(_ game: Game) -> Bool {
        if StoreGameHome.home(of: game, among: ownPrefixes) != nil {
            return capabilities(for: game)?.metalFXFrameGeneration.contains(.d3dMetal) == true
        }
        return hasD3DMetalFrameGeneration
    }

    /// The game ships DLSS Frame Generation that D3DMetal 4 could run, but no engine it can use has D3DMetal 4 yet.
    func frameGenerationNeedsD3DMetal4(_ game: Game, traits: GameTraits) -> Bool {
        SystemCheck.isAppleSilicon && !game.isApp && !game.declinedFrameGeneration
            && traits.dlss.contains(.frameGeneration) && !traits.dlss.contains(.streamline)
            && traits.usage.contains(.d3d12) && traits.machine != .x86 && !canUseFrameGeneration(game)
    }

    /// Reads, in the background, what each store game's own program uses (`StoreGameProgram`), so the library knows
    /// which ones need D3DMetal or have frame generation before their pages are opened.
    func readStoreGameTraits() {
        let entries = games.filter { StoreLibraryScanner.startsAGame($0) && traits[$0.id] == nil }
            .map { ($0, prefix($0.prefixID)) }
        guard !entries.isEmpty else { return }
        let scans = self.scans
        Task.detached(priority: .utility) {
            for (game, prefix) in entries {
                guard let found = scans.traits(forEntry: game, in: prefix) else { continue }
                await MainActor.run { if self.traits[game.id] == nil { self.traits[game.id] = found } }
            }
        }
    }

    /// Asks for Apple's toolkit (its D3DMetal 4 runs frame generation), then puts the game on D3DMetal.
    func addD3DMetalForFrameGeneration(_ game: Game) {
        pendingBackendSwitch = (game.id, .d3dMetal)
        importD3DMetal()
    }
}
