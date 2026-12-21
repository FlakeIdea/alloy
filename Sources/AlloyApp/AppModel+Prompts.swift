import AppKit
import Foundation
import AlloyCore

/// A quiet question along the bottom of the window. Nothing happens unless the person clicks its button.
struct Nudge: Identifiable, Equatable, Codable {
    enum Kind: String, Codable { case oldEngines, removeEnvironment, missingGame, crashing, directX12, tryD3DMetal, videoMemory, alloyEngineFailed, useAlloyEngine, installEngine, libraryDamaged, done }
    /// Stable per question, so a dismissed one isn't asked again this session.
    let id: String
    let kind: Kind
    let title: String
    let message: String
    let action: String
    var gameID: UUID? = nil
    var prefixID: UUID? = nil
    var engineIDs: [String] = []
    /// Accepting also sends the game's diagnostic report with this note (the message says so).
    var reportNote: String? = nil
    /// Accepting tells Flake this, after the report already went with the player's answer (the message says so).
    var followUpNote: String? = nil
    /// Play is waiting for the answer: shown in front of every other question, "Did the game work well?" included.
    /// (New fields are optional, so messages saved by an older Alloy still load.)
    var beforePlay: Bool? = nil
    /// "Raise to X": the size the button names, which accepting applies as it is (`VideoMemory.raiseTarget`).
    var videoMemoryMB: Int? = nil
    /// A DirectX 12 question whose button turns Compatibility mode off instead of switching to D3DMetal.
    var turnsOffCompatibilityMode: Bool? = nil
    /// The file the action shows in the Finder (the copy kept of a damaged library file).
    var filePath: String? = nil
    /// The new game engine, which Alloy 3.0 needs: no Play Anyway, only Install Engine or Not Now.
    var isRequiredEngine: Bool { id.hasPrefix("requireEngine:") }
    /// Said when Alloy opens: this Alloy is newer than the game engine installed (`warnEngineIsBehind`).
    var isEngineBehind: Bool { id.hasPrefix("engineBehind:") }
}

/// Diagnostics sent to Flake from the Diagnostics page.
enum DiagnosticsSendState: Equatable {
    case sending, sent, failed(String)
}

extension AppModel {
    // MARK: Nudges

    // MARK: The new game engine, required

    /// Alloy's new engine (Alloy Game Engine DirectX 1–12), if installed.
    var newEngine: WineRuntime? { EngineRequirement.newEngine(among: runtimes, managedDirectory: runtimesDirectory) }

    /// The engine that came before Alloy 3.0, which nothing starts on any more (`EngineRequirement`).
    func isOldEngine(_ runtime: WineRuntime?) -> Bool {
        runtime.map { EngineRequirement.isOld($0, managedDirectory: runtimesDirectory) } ?? false
    }

    func isOldEngine(id: String?) -> Bool { isOldEngine(runtimes.first { $0.id == id }) }

    /// Someone who updated from Alloy 2.1.4 or older has only the old engine: Alloy 3.0 asks for the new one at once.
    var needsNewEngine: Bool { runtimesScanned && newEngine == nil && runtimes.contains { isOldEngine($0) } }

    /// Asks to install the new engine (no Play Anyway): when Alloy opens with only the old one, and at Play.
    /// Without the website's engine list (offline), says how to get it instead.
    func askForNewEngine(gameID: UUID? = nil, always: Bool = false) {
        guard needsNewEngine else { return }
        guard engineProgress == nil else {
            if always { alert = AlertItem(title: "The new game engine is still installing", message: "Press Play again when it's done. Setup shows its progress.") }
            return
        }
        guard let package = manifest?.runtimes.first else {
            if manifest == nil { loadManifest() }
            if always {
                alert = AlertItem(title: "Alloy 3.0 needs its new game engine",
                                  message: "Your games are on the game engine from older versions of Alloy, which Alloy 3.0 doesn't use. "
                                      + "Connect to the internet, then install the new engine in Setup. Your games, saves and settings stay as they are.")
            }
            return
        }
        let id = "requireEngine:\(package.id)"
        if always {
            answeredNudges.remove(id)
            nudges.removeAll { $0.id == id }
            messages.removeAll { $0.id == id }
        }
        show(Nudge(id: id, kind: .installEngine, title: "Install the new game engine to play",
                   message: "Alloy 3.0 runs games only on \(package.name), with DirectX 12 and frame generation. "
                       + "\(RuntimeInstaller.megabytes(package.downloadBytes)) download; your games move to it with their saves and settings.",
                   action: "Install Engine", gameID: gameID), inFront: always)
    }

    /// Play on the old engine. With the new engine installed, the environment moves to it (saves backed up first)
    /// and the game starts; without it, Alloy asks to install it. True when the game doesn't start now.
    func requireNewEngine(before game: Game, extraArguments: [String]) -> Bool {
        guard isOldEngine(runtime(for: game)), let prefix = prefix(game.prefixID) else { return false }
        guard newEngine != nil else {
            askForNewEngine(gameID: game.id, always: true)
            return true
        }
        guard !isRunning(in: prefix) else {
            alert = AlertItem(title: "Close what's running in \(prefix.name) first",
                              message: "Alloy 3.0 moves this environment to its new game engine before \(game.name) starts. "
                                  + "Quit the games and store apps running in it, then press Play again.")
            return true
        }
        moveOffOldEngine(prefix) { [weak self] in
            guard let self, !self.isOldEngine(self.runtime(for: self.game(game.id) ?? game)) else { return }
            self.requestLaunch(self.game(game.id) ?? game, extraArguments: extraArguments)
        }
        return true
    }

    /// Moves an environment, and its games set to an old engine, onto the new engine, after backing up its saves.
    /// Only which engine runs it changes; Wine refreshes the environment when something next starts in it.
    func moveOffOldEngine(_ prefix: WinePrefix, then: (@MainActor () -> Void)? = nil) {
        guard let target = newEngine else { return }
        let onOld = isOldEngine(id: prefix.runtimeID)
            || games.contains { $0.prefixID == prefix.id && isOldEngine(id: $0.runtimeID) }
        guard onOld else { then?(); return }
        withSaveBackup(of: prefix, reason: "Before moving to the new game engine") { [weak self] in
            guard let self, var p = self.prefix(prefix.id) else { return }
            if self.isOldEngine(id: p.runtimeID) {
                p.runtimeID = target.id
                do { try self.prefixManager.update(p) } catch { self.report(error, title: "Could not update \(p.name)"); return }
                self.refreshPrefixes()
            }
            for game in self.games where game.prefixID == p.id && self.isOldEngine(id: game.runtimeID) {
                var g = game
                g.runtimeID = nil
                self.save(g)
            }
            then?()
        }
    }

    /// Once the new engine is installed, every environment on the old one moves to it (running ones when next played).
    func moveEveryEnvironmentOffOldEngine() {
        guard let target = newEngine else { return }
        if isOldEngine(id: settings.defaultRuntimeID) { settings.defaultRuntimeID = target.id }
        for prefix in ownPrefixes where !isRunning(in: prefix) {
            if isOldEngine(id: prefix.runtimeID) || games.contains(where: { $0.prefixID == prefix.id && isOldEngine(id: $0.runtimeID) }) {
                moveOffOldEngine(prefix)
            }
        }
        nudges.removeAll { $0.isRequiredEngine }
    }

    // MARK: A newer game engine, before playing

    static func installEngineNudgeID(_ package: RuntimePackage) -> String { "installEngine:\(package.id)" }

    /// Play, when the website has a newer game engine than the one installed (someone who updated from Alloy 2.1.4
    /// or older still has the engine that came before Alloy's own DirectX 12 engine): asks to install it first.
    /// Install Engine downloads it; Play Anyway starts the game as it is. Asked once per engine each time Alloy runs.
    func askToInstallNewerEngine(before game: Game) -> Bool {
        guard let package = engineDownloadUpdate, !game.isApp else { return false }
        let id = Self.installEngineNudgeID(package)
        guard !answeredNudges.contains(id) else { return false }
        // The same thing said at launch gives way to this one, which Play is waiting on.
        nudges.removeAll { $0.isEngineBehind }
        show(Nudge(id: id, kind: .installEngine, title: "Install the new game engine first",
                   message: "This Alloy is made for \(package.name), and the engine installed is older (\(installedEngineName)), so fixes in this version are missing. "
                       + "\(RuntimeInstaller.megabytes(package.downloadBytes)) download; your games, saves and settings stay as they are.",
                   action: "Install Engine", gameID: game.id), inFront: true)
        return nudges.contains { $0.id == id }
    }

    /// The engine installed, by name, for the warning that it is older than this Alloy.
    var installedEngineName: String {
        installedPackages.values.map(\.version).max { $0.compare($1, options: .numeric) == .orderedAscending }
            .map { "game engine \($0)" } ?? "an older game engine"
    }

    /// When Alloy opens and the website lists a newer game engine than the one installed: someone updated Alloy and
    /// the engine stayed behind (reports of 18 December came from Alloy 3.0.2 on the 3.0.1 engine, whose fixes they
    /// never got). Said each time Alloy opens until the engine is installed; Not Now keeps it under Messages, and the
    /// toolbar says "Update Engine" in orange meanwhile. Play still asks (`askToInstallNewerEngine`).
    func warnEngineIsBehind() {
        // Asked when the website's list arrives and again when the installed engines have been read, whichever is
        // last; once per launch, so Later holds until Alloy is opened again.
        guard !warnedEngineBehindThisRun, runtimesScanned, let package = engineDownloadUpdate else { return }
        let id = "engineBehind:\(package.id)"
        guard !nudges.contains(where: { $0.id == id }) else { return }
        warnedEngineBehindThisRun = true
        // Later keeps it under Messages; it still comes back to the bottom of the window each time Alloy opens.
        if messages.contains(where: { $0.id == id }) { messages.removeAll { $0.id == id }; saveMessages() }
        show(Nudge(id: id, kind: .installEngine, title: Self.engineBehindTitle,
                   message: Self.engineBehindMessage(engineName: "\(package.name) \(package.version)", installed: installedEngineName,
                                                     megabytes: RuntimeInstaller.megabytes(package.downloadBytes)),
                   action: Self.engineBehindAction))
    }

    static let engineBehindTitle = "Install the new game engine"
    static let engineBehindAction = "Install Engine Now"
    static func engineBehindMessage(engineName: String, installed: String, megabytes: String) -> String {
        "Alloy \(Flake.displayVersion) is made for \(engineName). Your games still run on \(installed), "
            + "without this update's fixes: until you install the new engine, games can crash, show a black screen or run slower. "
            + "\(megabytes) download; your games, saves and settings stay as they are."
    }

    /// `inFront`: a question Play is waiting on, shown at once instead of behind the one on screen (`PromptQueue`).
    func show(_ nudge: Nudge, inFront: Bool = false) {
        guard !answeredNudges.contains(nudge.id), !messages.contains(where: { $0.id == nudge.id }),
              inFront || !nudges.contains(where: { $0.id == nudge.id }) else { return }
        var nudge = nudge
        if inFront { nudge.beforePlay = true }
        nudges = PromptQueue.adding(nudge, inFront: inFront, to: nudges)
    }

    /// Not Now: the question leaves the bottom of the window and waits under Messages from Alloy.
    func dismiss(_ nudge: Nudge) {
        nudges.removeAll { $0.id == nudge.id }
        guard nudge.kind != .done else { return }
        keepForLater(nudge)
        saveMessages()
    }

    func accept(_ nudge: Nudge) {
        answeredNudges.insert(nudge.id)
        nudges.removeAll { $0.id == nudge.id }
        if messages.contains(where: { $0.id == nudge.id }) {
            messages.removeAll { $0.id == nudge.id }
            saveMessages()
        }
        switch nudge.kind {
        case .oldEngines:
            removeOldEngines(nudge.engineIDs)
        case .removeEnvironment:
            guard let prefix = prefix(nudge.prefixID) else { return }
            // Asked when its game was removed; a store put back into the environment since then uses it again.
            if let user = EnvironmentQuestion.users(of: prefix.id, among: games).first {
                alert = AlertItem(title: "“\(prefix.name)” is in use again",
                                  message: "\(user.name) runs in this environment now, so Alloy left it where it is. To delete it, remove what uses it first, or use the Environments page.")
                return
            }
            trashPrefix(prefix)
        case .missingGame:
            guard let game = game(nudge.gameID) else { return }
            let environment = unsharedEnvironment(of: game)
            removeKeepingEnvironment(game)
            if let environment { trashPrefix(environment) }
        case .crashing:
            guard let game = game(nudge.gameID) else { return }
            let count = failedStarts[game.id] ?? CrashStreak.threshold
            sendDiagnostics(for: game, note: "Sent from Alloy's suggestion after \(game.name) closed with an error soon after starting, or didn't open, \(count) times in a row.",
                            sentBy: .player, emailIfOffline: true)
        case .directX12 where nudge.turnsOffCompatibilityMode == true:
            acceptCompatibilityModeOff(nudge.gameID, directX12: !nudge.id.hasPrefix("leaveCompatibility:"))
        case .directX12, .tryD3DMetal:
            // The report is about the setup that ran badly, so it is made before the switch.
            if let note = nudge.reportNote, let game = game(nudge.gameID) { sendDiagnostics(for: game, note: note, sentBy: .player) }
            if let note = nudge.followUpNote, let game = game(nudge.gameID) { tellFlake(about: game, note) }
            acceptDirectX12(nudge.gameID)
        case .videoMemory:
            raiseVideoMemory(nudge.gameID, to: nudge.videoMemoryMB)
        case .alloyEngineFailed:
            acceptD3DMetalAfterAlloyEngineFailures(nudge.gameID)
        case .useAlloyEngine:
            acceptAlloyEngine(nudge.gameID)
        case .installEngine:
            if let package = engineDownloadUpdate { installEngine(package) }
        case .libraryDamaged:
            if let path = nudge.filePath, FileManager.default.fileExists(atPath: path) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            damagedLibraryWasSeen()
        case .done:
            break
        }
    }

    // MARK: A game that keeps crashing

    func recordRun(of gameID: UUID, ended state: LaunchState, ranFor seconds: TimeInterval, crashInLog: Bool = false) {
        let result = CrashStreak.record(state, ranFor: seconds, count: failedStarts[gameID] ?? 0, crashInLog: crashInLog)
        failedStarts[gameID] = result.count
        guard result.suggest, let game = game(gameID) else { return }
        // Asked again on the next streak, not twice for the same one.
        answeredNudges.remove("crashing:\(gameID.uuidString)")
        messages.removeAll { $0.id == "crashing:\(gameID.uuidString)" }
        show(Nudge(id: "crashing:\(gameID.uuidString)", kind: .crashing, title: "\(game.name) keeps crashing",
                   message: CrashStreak.message, action: "Send Diagnostics Report", gameID: gameID))
    }

    // MARK: A game that ran out of video memory

    static func videoMemoryNudgeID(_ gameID: UUID) -> String { "videoMemory:\(gameID.uuidString)" }

    /// Whether the Video memory setting does anything for this game: DXMT on an engine that reads it.
    func hasVideoMemorySetting(_ game: Game) -> Bool {
        game.graphics.backend == .dxmt && runtime(for: game)?.hasDXMTD3D12 == true
    }

    /// After a session: when the game's log says it stopped for lack of video memory and there is a larger size to
    /// give it, asks whether to raise it. Nothing changes unless the person agrees.
    func offerMoreVideoMemory(for gameID: UUID, log: String) {
        guard let game = game(gameID), hasVideoMemorySetting(game), VideoMemory.ranOutOfVideoMemory(log: log) else { return }
        // The game's size only matters on Automatic, where the game's start has already measured it.
        let large = game.graphics.videoMemoryMB == nil && VideoMemory.isLargeGame(game)
        guard let next = VideoMemory.nextStepMB(after: game.graphics.videoMemoryMB, largeGame: large) else { return }
        let now = VideoMemory.effectiveMB(game.graphics.videoMemoryMB, largeGame: large)
        let id = Self.videoMemoryNudgeID(gameID)
        // Asked again each time it happens, with the next size up.
        answeredNudges.remove(id)
        messages.removeAll { $0.id == id }
        nudges.removeAll { $0.id == id }
        show(Nudge(id: id, kind: .videoMemory, title: "\(game.name) ran out of video memory",
                   message: "It stopped because it wanted more video memory than the \(VideoMemory.displayName(now)) "
                       + "it was given. Alloy can raise that to \(VideoMemory.displayName(next)) for this game. "
                       + (VideoMemory.needsWarning(next) ? VideoMemory.warning(next) + " " : "")
                       + "You can change it any time on the game's page, under More settings.",
                   action: "Raise to \(VideoMemory.displayName(next))", gameID: gameID, videoMemoryMB: next))
    }

    /// Accepting "Raise to X" gives the game X, the size the button named. It used to work the size out again from
    /// the game's setting at that moment, so after a change on the game's page it raised one step further than it said.
    func raiseVideoMemory(_ gameID: UUID?, to promised: Int?) {
        guard let game = game(gameID) else { return }
        // A message saved by an older Alloy carries no size: the next step from what the game has now, as before.
        guard let promised else {
            let large = game.graphics.videoMemoryMB == nil && VideoMemory.isLargeGame(game)
            guard let next = VideoMemory.nextStepMB(after: game.graphics.videoMemoryMB, largeGame: large) else { return }
            setVideoMemory(next, for: game)
            showDone("Video memory raised", "\(game.name) gets \(VideoMemory.displayName(next)) the next time it starts.")
            return
        }
        guard let target = VideoMemory.raiseTarget(promised: promised, chosen: game.graphics.videoMemoryMB) else {
            showDone("Video memory left as it is",
                     "\(game.name) already gets \(VideoMemory.displayName(game.graphics.videoMemoryMB ?? promised)).")
            return
        }
        setVideoMemory(target, for: game)
        showDone("Video memory raised", "\(game.name) gets \(VideoMemory.displayName(target)) the next time it starts.")
    }

    func setVideoMemory(_ megabytes: Int?, for game: Game) {
        guard megabytes != game.graphics.videoMemoryMB else { return }
        var g = game
        g.graphics.videoMemoryMB = megabytes
        save(g)
        // A waiting "Raise to X" is answered once the game has X or more.
        let id = Self.videoMemoryNudgeID(game.id)
        let answered: (Nudge) -> Bool = { nudge in
            guard nudge.id == id, let promised = nudge.videoMemoryMB else { return false }
            return VideoMemory.raiseTarget(promised: promised, chosen: megabytes) == nil
        }
        nudges.removeAll(where: answered)
        if messages.contains(where: answered) {
            messages.removeAll(where: answered)
            saveMessages()
        }
    }

    func setFrameGenerator(_ generator: FrameGenerator, for game: Game) {
        let chosen: FrameGenerator? = generator == FrameGenerator.automatic ? nil : generator
        guard chosen != game.graphics.frameGenerator else { return }
        var g = game
        g.graphics.frameGenerator = chosen
        save(g)
    }

    func setKeepMemory(_ megabytes: Int?, for game: Game) {
        guard megabytes != game.graphics.keepMemoryMB else { return }
        var g = game
        g.graphics.keepMemoryMB = megabytes
        save(g)
    }

    func setFullResolution(_ on: Bool, for game: Game) {
        guard on != game.graphics.fullResolution else { return }
        var g = game
        g.graphics.fullResolution = on
        save(g)
    }

    func setFrameQueue(_ queue: FrameQueue, for game: Game) {
        guard queue != game.graphics.frameQueue else { return }
        var g = game
        g.graphics.frameQueue = queue
        save(g)
    }

    /// A short line that goes away by itself.
    func showDone(_ title: String, _ message: String) {
        let nudge = Nudge(id: "done:\(UUID().uuidString)", kind: .done, title: title, message: message, action: "")
        nudges.insert(nudge, at: 0)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.nudges.removeAll { $0.id == nudge.id }
        }
    }

    // MARK: Old game engines

    /// Runs after every look for engines: applies a graphics path waiting for its engine, and offers to delete
    /// engine builds a newer one replaces.
    func runtimesChanged() {
        fixStoreGameGraphicsPaths()
        // What an engine can do is known now: games whose files were read before that are checked again.
        for id in traits.keys { moveFrameGenerationToItsGenerator(gameID: id) }
        addKeptD3DMetalToNewEngines()
        if let pending = pendingBackendSwitch {
            // The game's own engine first (where D3DMetal was just added), then the newest one that has the path.
            let usable = runtimes.filter { backend.capabilities(of: $0).status(of: pending.kind).isUsable }
            if let game = game(pending.gameID),
               let runtime = usable.first(where: { $0.id == runtime(for: game)?.id })
                   ?? newestRuntime(where: { r in usable.contains { $0.id == r.id } }) {
                pendingBackendSwitch = nil
                // A frame-generation game also gets its DirectX 12 path and DLSS → MetalFX turned on.
                if pending.kind == .d3dMetal, let traits = traits[game.id],
                   let choice = frameGenerationChoice(for: game, traits: traits), choice.runtime?.id == runtime.id {
                    applyUpgrade(choice, to: game)
                } else {
                    switchBackend(pending.kind, runtime: runtime, for: game)
                }
            } else if !importingD3DMetal {
                pendingBackendSwitch = nil
            }
        }
        pruneMessages()
        moveEveryEnvironmentOffOldEngine()
        askForNewEngine()
        warnEngineIsBehind()
        offerToRemoveOldEngines()
    }

    /// Engine builds that the newest one replaces, minus the ones the person chose to keep.
    var supersededEngines: [WineRuntime] {
        replacedEngines.filter { !settings.keptEngines.contains($0.id) }
    }

    func offerToRemoveOldEngines() {
        let old = supersededEngines
        guard !old.isEmpty, engineProgress == nil,
              EngineUpdate.newer(than: old[0], among: runtimes, managedDirectory: runtimesDirectory) != nil else { return }
        let ids = old.map(\.id).sorted()
        // A message about an earlier set of old builds is out of date now.
        if messages.contains(where: { $0.kind == .oldEngines && $0.engineIDs != ids }) {
            messages.removeAll { $0.kind == .oldEngines && $0.engineIDs != ids }
            saveMessages()
        }
        let id = "engines:" + ids.joined(separator: ",")
        // Offered once for this set of old builds, under Messages from Alloy: not as a question over every page.
        guard !answeredNudges.contains(id), !messages.contains(where: { $0.id == id }), measuringOldEngines != id else { return }
        // The old builds' files are counted off the main thread, and only when the question is still to be put.
        // They used to be counted here on every look for engines (a settings save, a rescan, an engine install),
        // before the check above, which held the window still each time until the question was answered.
        measuringOldEngines = id
        let folders = old.map { $0.root.deletingLastPathComponent() }
        Task { @MainActor [weak self] in
            let bytes = await Task.detached { folders.reduce(Int64(0)) { $0 + AppModel.folderSize($1) } }.value
            guard let self else { return }
            if self.measuringOldEngines == id { self.measuringOldEngines = nil }
            self.offerToRemoveOldEngines(ids: ids, bytes: bytes)
        }
    }

    /// Puts the question once the old builds' sizes are known, if they are still the builds to ask about.
    private func offerToRemoveOldEngines(ids: [String], bytes: Int64) {
        let old = supersededEngines
        guard old.map(\.id).sorted() == ids, engineProgress == nil,
              let newest = EngineUpdate.newer(than: old[0], among: runtimes, managedDirectory: runtimesDirectory) else { return }
        let size = bytes > 0 ? " (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))" : ""
        let using = ownPrefixes.filter { p in ids.contains(p.runtimeID ?? "") }.count
        let name = Self.shortEngineName(newest)
        let moves = using == 0 ? "" : using == 1 ? " The environment on an older build moves to \(name) with its games and saves."
            : " The \(using) environments on older builds move to \(name) with their games and saves."
        let id = "engines:" + ids.joined(separator: ",")
        guard !answeredNudges.contains(id), !messages.contains(where: { $0.id == id }) else { return }
        nudges.removeAll { $0.kind == .oldEngines }
        keepForLater(Nudge(id: id, kind: .oldEngines,
                           title: old.count == 1 ? "Delete the older game engine?" : "Delete \(old.count) older game engines?",
                           message: "\(name) of the game engine is installed, so the older \(old.count == 1 ? "build isn't" : "builds aren't") needed\(size).\(moves)",
                           action: "Delete Old", engineIDs: ids))
        saveMessages()
    }

    /// Moves environments and games off the old builds onto the newest, then moves the old builds to the Trash.
    /// Only engines from Alloy's own packages, inside Alloy's Runtimes folder, are ever removed.
    func removeOldEngines(_ ids: [String]) {
        let old = runtimes.filter { ids.contains($0.id) }
        guard let first = old.first, let newest = EngineUpdate.newer(than: first, among: runtimes, managedDirectory: runtimesDirectory) else { return }
        let affected = ownPrefixes.filter { ids.contains($0.runtimeID ?? "") }
        if let busy = affected.first(where: isRunning(in:)) {
            alert = AlertItem(title: "Close what's running in \(busy.name) first",
                              message: "Quit the games and store apps running on the older game engine, then delete it.")
            answeredNudges.remove("engines:" + ids.joined(separator: ","))
            return
        }
        for prefix in affected {
            var p = prefix
            p.runtimeID = newest.id
            // Wine refreshes the environment for the new build when a game next starts in it (`needsWineUpdate`).
            do { try prefixManager.update(p) } catch { report(error, title: "Could not update \(prefix.name)"); return }
        }
        for game in games where ids.contains(game.runtimeID ?? "") {
            var g = game
            g.runtimeID = nil
            save(g)
        }
        if let id = settings.defaultRuntimeID, ids.contains(id) { settings.defaultRuntimeID = newest.id }
        refreshPrefixes()
        let managed = runtimesDirectory.standardizedFileURL.path + "/"
        var failed: [String] = []
        for runtime in old {
            let folder = runtime.root.deletingLastPathComponent().standardizedFileURL
            guard folder.path.hasPrefix(managed), EngineUpdate.marker(of: runtime) != nil else { continue }
            do { try FileManager.default.trashItem(at: folder, resultingItemURL: nil) }
            catch { failed.append(runtime.displayName) }
        }
        settings.keptEngines.removeAll { ids.contains($0) }
        saveSettings()
        if !failed.isEmpty {
            alert = AlertItem(title: "Some engines weren't deleted", message: "\(failed.joined(separator: ", ")) couldn't be moved to the Trash.")
        }
    }

    /// "Build 10" from "Alloy Game Engine (DXMT 0.80) · build 10 · Wine 11.0".
    static func shortEngineName(_ runtime: WineRuntime) -> String {
        if let range = runtime.displayName.range(of: #"build \d+"#, options: .regularExpression) {
            return runtime.displayName[range].capitalized
        }
        return runtime.displayName
    }

    nonisolated static func folderSize(_ url: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Environments left behind

    enum EnvironmentReason { case removed, missing }

    /// The game's own environment: one of Alloy's that no other library entry uses.
    func unsharedEnvironment(of game: Game) -> WinePrefix? {
        guard let prefix = prefix(game.prefixID),
              !games.contains(where: { $0.id != game.id && $0.prefixID == prefix.id }) else { return nil }
        return prefix
    }

    func offerToRemoveEnvironment(of game: Game, because reason: EnvironmentReason) {
        guard let prefix = unsharedEnvironment(of: game) ?? prefix(game.prefixID).flatMap({ p in
            // Already removed from the library: the environment is unused when no game is left in it.
            games.contains { $0.prefixID == p.id } ? nil : p
        }) else { return }
        show(Nudge(id: "env:\(prefix.id.uuidString)", kind: .removeEnvironment,
                   title: "Delete \(game.name)'s environment too?",
                   message: "“\(prefix.name)” is still on this Mac with Windows files and any saves kept in it. Alloy backs up the saves, then moves it to the Trash.",
                   action: "Move to Trash", gameID: game.id, prefixID: prefix.id))
    }

    /// Games whose folder is gone (deleted or moved). A folder on a disk that isn't plugged in doesn't count.
    /// The folders are looked at off the main thread (`GameFolderCheck`): macOS can hold that look behind a question
    /// to the person. At start the first look at the folders does it (`readGameFoldersAtStart`).
    func checkMissingGames() {
        guard gameFoldersRead, !checkingGameFolders else { return }
        checkingGameFolders = true
        let checked = games, storage = settings.prefixStorageLocation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = GameFolderCheck.run(games: checked, environmentStorage: storage)
            Task { @MainActor in
                self?.checkingGameFolders = false
                self?.noteMissingGames(result, checked: checked)
            }
        }
    }

    /// What a look at the games' folders found, for the games whose folder is still the one that was looked at.
    func noteMissingGames(_ result: GameFolderCheck.Result, checked: [Game]) {
        pruneMessages()
        let same = Set(checked.filter { game($0.id)?.folder == $0.folder }.map(\.id))
        // A folder that's back: the message about it goes.
        let before = messages.count
        messages.removeAll { message in
            message.kind == .missingGame && message.gameID.map { same.contains($0) && result.present.contains($0) } == true
        }
        if messages.count != before { saveMessages() }
        // Environments on an external drive that isn't connected: say so instead of offering to remove games.
        if let disk = result.missingDisk {
            alert = AlertItem(title: "Connect “\(disk)” to play",
                              message: "Alloy keeps your games' environments on “\(disk)”. Connect it, then quit and reopen Alloy.")
            return
        }
        for game in games where same.contains(game.id) && result.gone.contains(game.id) {
            let environment = unsharedEnvironment(of: game)
            show(Nudge(id: "missing:\(game.id.uuidString)", kind: .missingGame,
                       title: "\(game.name)'s folder is gone",
                       message: environment == nil ? "Remove it from Alloy?"
                           : "Remove it from Alloy and move its environment “\(environment!.name)” to the Trash? Alloy backs up the saves first.",
                       action: "Remove", gameID: game.id, prefixID: environment?.id))
        }
    }

    // MARK: Artwork

    /// Looks a game's banner and box art up on Steam's store, once, when "Find game artwork online" is on.
    func lookUpArtwork(for game: Game) {
        guard settings.findArtworkOnline, !fetchingArtwork.contains(game.id), !game.isApp,
              GameStore.store(for: game) == nil || StoreLibraryScanner.startsAGame(game),
              !OnlineArtwork.wasLookedUp(game.id, supportDirectory: AppSettings.supportDirectory) else { return }
        fetchingArtwork.insert(game.id)
        let name = game.name, id = game.id, steamID = CoverArt.steamAppID(of: game).flatMap(Int.init)
        Task { [weak self] in
            _ = await OnlineArtwork.fetch(name: name, steamAppID: steamID, gameID: id, supportDirectory: AppSettings.supportDirectory)
            guard let self else { return }
            self.fetchingArtwork.remove(id)
            self.covers[id] = nil
            self.objectWillChange.send()
        }
    }

    // MARK: Graphics path, in one place

    /// Every graphics path a game can be put on: the ones its engine has, the ones another installed engine has, and
    /// D3DMetal when it can still be added from Apple's Game Porting Toolkit.
    enum BackendOption: Equatable { case here, otherEngine(WineRuntime), addD3DMetal }

    func backendOptions(for game: Game) -> [(kind: GraphicsBackendKind, option: BackendOption)] {
        let caps = capabilities(for: game)
        var out: [(GraphicsBackendKind, BackendOption)] = GraphicsBackendKind.allCases
            .filter { caps?.status(of: $0).isUsable == true }.map { ($0, .here) }
        // D3DMetal added beside the game's own engine keeps its environment (and a store game its store's), which
        // beats moving it onto the older Wine that comes with Apple's toolkit.
        let addHere = SystemCheck.isAppleSilicon && !out.contains(where: { $0.0 == .d3dMetal })
            && runtime(for: game).map { D3DMetalCompanion.canHave($0, managedRuntimesDirectory: runtimesDirectory) } == true
        // A store game stays in its store's environment, so other engines' paths aren't offered to it.
        let isStoreGame = StoreGameHome.home(of: game, among: ownPrefixes) != nil
        for other in backendsInOtherRuntimes(for: game) where !isStoreGame && !(addHere && other.kind == .d3dMetal) {
            out.append((other.kind, .otherEngine(other.runtime)))
        }
        if !out.contains(where: { $0.0 == .d3dMetal }), SystemCheck.isAppleSilicon { out.append((.d3dMetal, .addD3DMetal)) }
        return out
    }

    /// Puts the game on a graphics path straight away. One in another engine gets the game its own environment on that
    /// engine (set up when it next starts); D3DMetal not yet on this Mac is added from Apple's toolkit first.
    @discardableResult
    func chooseBackend(_ kind: GraphicsBackendKind, for game: Game) -> Game? {
        guard let option = backendOptions(for: game).first(where: { $0.kind == kind })?.option else { return nil }
        switch option {
        case .here:
            var g = game
            g.graphics.backend = kind
            save(g)
            return g
        case .otherEngine(let runtime):
            return switchBackend(kind, runtime: runtime, for: game)
        case .addD3DMetal:
            pendingBackendSwitch = (game.id, kind)
            // Added before (for an engine since replaced): Alloy's own copy is used, without asking for the toolkit again.
            if let engine = runtime(for: game), D3DMetalCompanion.canHave(engine, managedRuntimesDirectory: runtimesDirectory),
               let kept = D3DMetalImporter.keptCopy(supportDirectory: AppSettings.supportDirectory) {
                addD3DMetal(kept, to: [engine], alreadyKept: true)
            } else {
                importD3DMetal(for: (game.id, kind))
            }
            return nil
        }
    }

    // MARK: Counting Macs

    /// Adds this Mac to today's count, once a day, without anything that identifies it. Settings › Include my Mac.
    func countUseIfDue() {
        guard settings.countActiveUse, let endpoint = UsageCount.endpoint(from: FeedbackClient.builtInEndpoint) else { return }
        let store = JSONFileStore<UsageCount.Memory>(fileURL: AppSettings.supportDirectory.appendingPathComponent("usage-count.json"))
        var memory = store.load(default: UsageCount.Memory())
        guard let ping = UsageCount.due(memory: memory, version: Flake.version) else { return }
        Task.detached {
            guard await UsageCount.send(ping, to: endpoint) else { return }
            UsageCount.record(into: &memory)
            try? store.save(memory)
        }
    }

    // MARK: Sending diagnostics

    /// What "Send to Alloy" sends for a game, shown in full under Preview first.
    func supportReport(for game: Game, note: String) -> SupportReport {
        let runtime = runtime(for: game)
        let prefix = prefix(game.prefixID)
        // The run's log lives in memory. After Alloy was reopened it is gone, and a question about an earlier game
        // answered then sent a report with "Log (last 0 lines)" and no findings (17 Dec): the last run's saved log
        // is read instead, and says so.
        var log = fullLog(for: game.id)
        var found = reportFindings(for: game)
        if log.isEmpty, let saved = AdvancedDiagnostics.recentLogs(in: logsDirectory, gameName: game.name, files: 1, bytesEach: 200_000).first,
           !saved.text.isEmpty {
            // At the end: a report keeps the log's last lines, so a note at the top would be cut off.
            log = saved.text + "\n[Alloy] Alloy was reopened since this game last ran: the lines above are the saved log of that run (\(saved.name))."
            if findings[game.id] == nil {
                let fromLog = DiagnosticService.analyze(log: saved.text, exitState: nil, requestedGraphics: game.graphics.backend)
                for finding in fromLog where !found.contains(where: { $0.id == finding.id }) { found.append(finding) }
            }
        }
        // A game a store starts keeps its log beside its own program, not the store's (Deep Rock Galactic's
        // FSD/Saved/Logs was never attached).
        let ownProgram = GameScanCache.scanned(game, in: prefix)?.executableURL ?? game.executableURL
        let gameLog = GameOwnLog.find(executable: ownProgram, prefix: prefix?.path, since: game.lastPlayed, gameName: game.name)
            ?? (ownProgram == game.executableURL ? nil
                : GameOwnLog.find(executable: game.executableURL, prefix: prefix?.path, since: game.lastPlayed, gameName: game.name))
        if let gameLog, !found.contains(where: { $0.subject == "unrealcrash" || $0.subject == "gamelog-crash" }),
           let crash = DiagnosticReport.crashInGameLog(gameLog.lines, gameName: game.name) {
            found.insert(crash, at: 0)
        }
        if let gameLog, let black = UnityGame.sharedHandleFinding(gameLog.lines, gameName: game.name),
           !found.contains(where: { $0.id == black.id }) {
            found.insert(black, at: 0)
        }
        let report = DiagnosticReport(game: game, runtime: runtime, prefix: prefix, state: states[game.id],
                                      findings: found,
                                      log: log)
        var extra: [String: String] = [:]
        if let stuck = FreezeCapture.stuckThreads(inLog: (logs[game.id] ?? []).map(\.text)) {
            extra["Where the game was stuck (thread backtraces)"] = "```\n\(stuck)\n```"
        }
        if SteamUpdaterLog.belongsInReport(executable: game.executableURL, arguments: game.arguments, log: log),
           let steam = SteamUpdaterLog.tail(steamFolder: game.executableURL.deletingLastPathComponent(), since: game.lastPlayed) {
            extra[SteamUpdaterLog.sectionTitle] = "```\n\(steam.joined(separator: "\n"))\n```"
        }
        if let connection = SteamConnectionLog.tail(steamFolder: game.executableURL.deletingLastPathComponent(), executable: game.executableURL,
                                                    arguments: game.arguments, since: game.lastPlayed) {
            extra[SteamConnectionLog.sectionTitle] = "```\n\(connection.joined(separator: "\n"))\n```"
        }
        let body = SupportReport.compose(report: report, alloyVersion: Flake.versionWithBuild, traits: traits[game.id] ?? scans.saved(for: game),
                                         runtime: runtime, prefix: prefix, graphics: game.graphics, gameLog: gameLog, extra: extra)
        return SupportReport(game: game.name, alloyVersion: Flake.displayVersion, note: note, body: body)
    }

    /// `into`: a conversation the report belongs in (`SupportThread.ref`): Flake asked for it there. It is then noted
    /// in that conversation and starts no new one.
    /// `sentBy`: whether Alloy sent it by itself (after the player said a game ran badly, after a checked test run, after
    /// the run the player agreed to on a card) or the player clicked to send it now. The admin page filters by it.
    func sendDiagnostics(for game: Game, note: String, sentBy: FeedbackSender, emailIfOffline: Bool = false, checkedRun: Bool = false, into: String? = nil,
                         done: ((Bool) -> Void)? = nil) {
        let key = SupportReplies.newKey()
        let conversation = thread(into)
        diagnosticsSent[game.id] = .sending
        let advanced = settings.sendAdvancedDiagnostics
        Task { [weak self] in
            guard let self else { return }
            // With "Send advanced diagnostics" on, everything `AdvancedDiagnostics` adds goes with it.
            var report = advanced ? await self.advancedSupportReport(for: game, note: note, checkedRun: checkedRun)
                                  : self.supportReport(for: game, note: note)
            report.sentBy = sentBy
            if let conversation { report.thread = SupportReport.Into(conversation) } else { report.replyKey = key }
            do {
                let receipt = try await report.send(to: SupportReport.endpoint(from: FeedbackClient.builtInEndpoint))
                if let conversation, let message = receipt.message {
                    self.changeThread(conversation.ref) {
                        $0.messages.append(message)
                        $0.seenThrough = max($0.seenThrough, message.id)
                    }
                } else if let id = receipt.id, receipt.replies == true {
                    self.startConversation(id: id, key: key, game: game)
                }
                self.diagnosticsSent[game.id] = .sent
                done?(true)
                if emailIfOffline { self.showDone("Thank you", "\(game.name)'s diagnostics reached Flake. If Flake replies, you'll find it under Messages.") }
            } catch {
                done?(false)
                if emailIfOffline { self.emailDiagnostics(for: game, note: note) }
                self.diagnosticsSent[game.id] = .failed(error as? SupportReport.SendError == .noAddress
                    ? "This copy of Alloy has no address to send to."
                    : "Alloy couldn't reach flake.co.in. You can send it by email instead.")
            }
        }
    }

    /// The fallback: a new email to support with the report attached, in the person's Mail app.
    func emailDiagnostics(for game: Game, note: String) {
        let report = supportReport(for: game, note: note)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Alloy diagnostics – \(game.name.replacingOccurrences(of: "/", with: "-")).md")
        try? report.body.write(to: file, atomically: true, encoding: .utf8)
        let text = "\(report.note.isEmpty ? "" : report.note + "\n\n")Alloy \(report.alloyVersion), \(game.name). The diagnostic report is attached."
        if let service = NSSharingService(named: .composeEmail) {
            service.recipients = [Flake.supportEmail]
            service.subject = "Alloy diagnostics: \(game.name)"
            service.perform(withItems: [text, file])
        } else {
            NSWorkspace.shared.open(Flake.email(subject: "Alloy diagnostics: \(game.name)", body: text))
        }
    }
}
