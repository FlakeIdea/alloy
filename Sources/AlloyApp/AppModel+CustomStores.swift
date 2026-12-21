import Foundation
import AlloyCore

extension AppModel {
    /// Stores and launchers the person added themselves.
    var customStores: [Game] { games.filter(\.isCustomStore) }

    /// Installs a store Alloy doesn't list into an environment of its own. Called only after the person confirmed
    /// they trust the installer's source.
    func installCustomStore(name: String, source: CustomStore.Source) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = CustomStore.problem(name: name, source: source) {
            alert = AlertItem(title: "Can't add this store", message: problem); return
        }
        // Stores sign in over HTTPS, which needs an engine with GnuTLS.
        let usable = runtimes.filter(\.hasGnuTLS)
        let candidates = newGameEngines(usable.isEmpty ? runtimes : usable)
        let choice = GraphicsDefaults.choose(usage: [.d3d11], machine: .x64, runtimes: candidates,
                                             preferredRuntime: candidates.first { $0.id == settings.defaultRuntimeID }, backend: backend)
        guard let runtime = choice.runtime else { offerEngine(orExplain: "No game engine"); return }
        guard customStoreStatus == nil, let prefix = createPrefix(name: name, runtime: runtime) else { return }
        customStoreStatus = "Setting up an environment for \(name)…"
        let backend = self.backend, launcher = self.launcher
        let downloads = AppSettings.supportDirectory.appendingPathComponent("Downloads/Custom stores/\(prefix.id.uuidString)")
        var graphics = GraphicsConfiguration(backend: choice.backend)
        graphics.dlss = false
        Task.detached {
            do {
                let boot = try launcher.launch(gameID: prefix.id, gameName: "prefix-\(prefix.name)",
                                               command: try backend.initializePrefixCommand(prefix: prefix, runtime: runtime))
                guard boot.waitUntilExit(timeout: 600) == .exited(code: 0), prefix.waitUntilInitialized() else {
                    throw AlloyError.launchFailed("The environment for \(name) could not be set up.")
                }
                let installer: URL
                switch source {
                case .file(let url):
                    installer = url
                case .link(let url):
                    await MainActor.run { self.customStoreStatus = "Downloading \(name)'s installer from \(url.host ?? "its site")…" }
                    installer = try await CustomStore.download(url, to: downloads)
                }
                let before = GameInstaller.executables(in: prefix)
                await MainActor.run {
                    self.refreshPrefixes()
                    self.customStoreStatus = "Running \(installer.lastPathComponent). Follow its steps and keep the suggested install folder."
                }
                let session = try launcher.launch(gameID: UUID(), gameName: "setup-\(name)",
                                                  command: try GameInstaller.setupCommand(installer: installer, prefix: prefix,
                                                                                          runtime: runtime, backend: backend))
                // Many store installers start the store when they finish and keep running; the store's program is
                // there once its folder stops changing.
                var added: Set<String> = []
                var settled = 0
                while session.state.isRunning || added.isEmpty {
                    try? await Task.sleep(for: .seconds(3))
                    let now = GameInstaller.executables(in: prefix).subtracting(before)
                    settled = (now == added && !now.isEmpty) ? settled + 1 : 0
                    added = now
                    if settled >= 3 || (!session.state.isRunning) { break }
                }
                guard var entry = GameInstaller.installedGame(name: name, newExecutables: added, prefix: prefix) else {
                    throw AlloyError.launchFailed("The installer ended (\(session.state.summary.lowercased())) without installing a program Alloy can start. If it installed somewhere unusual, add it with Add App and choose its folder inside the “\(prefix.name)” environment.")
                }
                entry.isApp = true
                entry.isCustomStore = true
                entry.graphics = graphics
                entry.notes = "Added by you from \(installer.lastPathComponent). Games you install in it run in the “\(prefix.name)” environment."
                let store = entry
                await MainActor.run {
                    self.customStoreStatus = nil
                    self.add(store)
                }
            } catch {
                await MainActor.run {
                    self.customStoreStatus = nil
                    self.report(error, title: "\(name) was not added")
                }
            }
        }
    }
}
