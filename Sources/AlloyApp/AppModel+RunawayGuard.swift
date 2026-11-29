import AlloyCore
import Foundation

/// Watches Alloy's environments for a Wine runaway (`WineRunawayGuard`): Wine starting its desktop program again and
/// again, or an environment piling up hundreds of processes. Left alone, that fills the Mac's process table within
/// minutes, everything slows down and no app can start until a restart. Alloy stops the environment as soon as it sees
/// it and says what happened. Checked every two seconds, by reading the process list (no program is started for it).
extension AppModel {
    func startRunawayGuard() {
        guard runawayGuardTask == nil else { return }
        runawayGuardTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let watched = await self?.watchedEnvironmentPaths(), !watched.isEmpty else { continue }
                let found = WineRunawayGuard.runaways(in: WineProcesses.inWineEnvironments(), watched: watched)
                guard !found.isEmpty else { continue }
                for runaway in found { WineRunawayGuard.stop(runaway) }
                await self?.reportRunaways(found)
            }
        }
    }

    /// Alloy's own environments (never a CrossOver bottle).
    func watchedEnvironmentPaths() -> Set<String> {
        Set(ownPrefixes.map { $0.path.standardizedFileURL.path })
    }

    func reportRunaways(_ runaways: [WineRunawayGuard.Runaway]) {
        for runaway in runaways {
            guard let prefix = ownPrefixes.first(where: { $0.path.standardizedFileURL.path == runaway.prefix }) else { continue }
            // Wine's own server too, so nothing in the environment is left half-running.
            stopAll(in: prefix)
            let now = Date()
            if let last = lastRunawayReport[prefix.id], now.timeIntervalSince(last) < 60 { continue }
            lastRunawayReport[prefix.id] = now
            alert = AlertItem(
                title: "Alloy stopped “\(prefix.name)” to protect your Mac",
                message: "\(runaway.reason) Left running, this keeps going until your Mac can't open any app and everything slows down, so Alloy ended every Windows program in this environment (\(runaway.processes) processes). Nothing in the environment was deleted. Try starting the game again; if this happens again, use Report a Bug so it can be fixed.")
        }
    }
}
