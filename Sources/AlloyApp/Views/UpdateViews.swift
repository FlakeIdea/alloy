import AppKit
import SwiftUI
import AlloyCore

/// Checks flake.co.in for a newer Alloy. With automatic updates on (the default), a newer version found by the daily
/// check is downloaded and verified in the background and put in place when Alloy quits, so the next launch is the new
/// version; Restart Now finishes it at once. With them off, nothing is installed until Install and Restart.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(String)
        case available(AppRelease)
        case needsNewerMacOS(AppRelease)
        case downloading(AppRelease, Double)
        /// Downloaded and verified in the background; put in place when Alloy quits (or on Restart Now).
        case ready(AppRelease)
        case installing(AppRelease)
        case failed(String, AppRelease?)
    }

    @Published private(set) var state: State = .idle
    /// The verified new Alloy.app waiting in a temporary folder, while `state` is `.ready`.
    private var pending: URL?
    private var quitObserver: NSObjectProtocol?

    /// The newer version found by the last check, for the sidebar notice.
    var available: AppRelease? {
        switch state {
        case .available(let r), .downloading(let r, _), .ready(let r), .installing(let r): return r
        case .failed(_, let r): return r
        default: return nil
        }
    }

    var busy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    func check() async {
        guard !busy else { return }
        if case .ready = state { return }
        // A test build would replace itself with the release: it never updates.
        if AppSettings.isTestBuild {
            state = .failed("This is a test build of Alloy, so it doesn't update. Your regular Alloy updates as usual.", nil)
            return
        }
        state = .checking
        do {
            switch try await AppUpdate.check(currentVersion: Flake.version) {
            case .upToDate(let latest): state = .upToDate(latest)
            case .available(let release): state = .available(release)
            case .needsNewerMacOS(let release): state = .needsNewerMacOS(release)
            }
        } catch {
            state = .failed(error.localizedDescription, nil)
        }
    }

    /// At launch and then every hour while Alloy is open: the daily check (`checkIfDue`), so someone who leaves Alloy
    /// open for days still gets new versions.
    func keepChecking(model: AppModel) async {
        while !Task.isCancelled {
            await checkIfDue(model: model)
            try? await Task.sleep(nanoseconds: 3_600_000_000_000)
        }
    }

    /// The once-a-day check. Quiet: it changes nothing on screen unless it finds a newer version, which it then
    /// downloads in the background when automatic updates are on.
    func checkIfDue(model: AppModel) async {
        guard model.settings.checkForUpdates, !AppSettings.isTestBuild,
              ProcessInfo.processInfo.environment["ALLOY_SNAPSHOT_DIR"] == nil else { return }
        let key = "lastUpdateCheck"
        let last = UserDefaults.standard.double(forKey: key)
        if last > 0, Date().timeIntervalSince1970 - last < AppUpdate.interval { return }
        // The game engine list too, so an engine update shows on game pages without opening Setup.
        if model.manifest == nil, model.settings.componentsURL != nil { model.loadManifest() }
        guard case .idle = state, let result = try? await AppUpdate.check(currentVersion: Flake.version) else { return }
        // Only a check that got an answer counts: stamped before, an offline Mac at launch went a day unchecked.
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
        if case .available(let release) = result {
            state = .available(release)
            if model.settings.installUpdatesAutomatically { await downloadInBackground(release) }
        }
    }

    /// Downloads and verifies the release without asking, then waits for Alloy to quit to put it in place. A failed
    /// download leaves the update offered as before (Install and Restart), and is tried again by the next day's check.
    func downloadInBackground(_ release: AppRelease) async {
        guard canInstallInPlace, case .available = state else { return }
        state = .downloading(release, 0)
        do {
            let app = try await AppUpdate.download(release, currentVersion: Flake.version) { fraction in
                Task { @MainActor in
                    if case .downloading(let r, _) = Updater.shared.state { Updater.shared.state = .downloading(r, fraction) }
                }
            }
            pending = app
            state = .ready(release)
            installWhenAlloyQuits(release)
        } catch {
            state = .available(release)
        }
    }

    /// Puts the downloaded version in place as Alloy quits. Running games aren't affected: Wine and the game engine
    /// live outside the app, and the next game started uses the new Alloy.
    private func installWhenAlloyQuits(_ release: AppRelease) {
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { _ = Updater.shared.finishPendingUpdate(release) }
        }
    }

    /// Replaces this Alloy with the downloaded one, if it's still there and this copy is still older. True when done.
    @discardableResult
    func finishPendingUpdate(_ release: AppRelease) -> Bool {
        let current = Bundle.main.bundleURL
        guard let app = pending, AppUpdate.shouldFinish(pending: app, release: release, replacing: current),
              AppUpdate.canReplace(current) else { return false }
        do { try AppUpdate.install(app, replacing: current) } catch { return false }
        pending = nil
        return true
    }

    /// Restart Now: the downloaded version goes in place and Alloy opens again.
    func restartNow(_ release: AppRelease, gamesRunning: Bool) {
        guard !gamesRunning else {
            state = .failed("Quit your games first, or keep playing: Alloy updates itself when you quit it.", release)
            return
        }
        state = .installing(release)
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver); self.quitObserver = nil }
        guard finishPendingUpdate(release) else {
            pending = nil
            state = .available(release)
            Task { await install(release, gamesRunning: gamesRunning) }
            return
        }
        try? AppUpdate.relaunch(Bundle.main.bundleURL)
        NSApplication.shared.terminate(nil)
    }

    var canInstallInPlace: Bool { AppUpdate.canReplace(Bundle.main.bundleURL) }

    func install(_ release: AppRelease, gamesRunning: Bool) async {
        guard !gamesRunning else {
            state = .failed("Quit your games first. Alloy restarts to finish the update.", release)
            return
        }
        state = .downloading(release, 0)
        do {
            let app = try await AppUpdate.download(release, currentVersion: Flake.version) { fraction in
                Task { @MainActor in
                    if case .downloading(let r, _) = Updater.shared.state { Updater.shared.state = .downloading(r, fraction) }
                }
            }
            state = .installing(release)
            let current = Bundle.main.bundleURL
            try AppUpdate.install(app, replacing: current)
            try AppUpdate.relaunch(current)
            NSApplication.shared.terminate(nil)
        } catch {
            state = .failed(error.localizedDescription, release)
        }
    }
}

extension AppModel {
    var anyGameRunning: Bool { states.values.contains { $0.isRunning } }
}

/// Alloy ▸ Check for Updates…
struct CheckForUpdatesMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Check for Updates…") {
            openWindow(id: "updates")
            Task { await Updater.shared.check() }
        }
    }
}

/// The Software Update window.
struct UpdateView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var updater = Updater.shared
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 6) {
                    content
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            Spacer(minLength: 0)
            Divider().opacity(0.4)
            HStack {
                Text(!model.settings.checkForUpdates ? "Daily checks are off in Settings."
                     : model.settings.installUpdatesAutomatically ? "Alloy checks once a day and updates itself when you quit it."
                     : "Alloy also checks once a day.")
                    .font(.callout).foregroundStyle(.tertiary)
                Spacer()
                buttons
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 500, height: 300)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .tint(Theme.steel)
        .task { if case .idle = updater.state { await updater.check() } }
    }

    @ViewBuilder private var content: some View {
        switch updater.state {
        case .idle, .checking:
            Text("Checking for updates…").font(.title3.weight(.semibold))
            ProgressView().controlSize(.small).padding(.top, 4)
        case .upToDate(let latest):
            Text("Alloy is up to date").font(.title3.weight(.semibold))
            Text("Version \(Flake.displayVersion) is the latest\(latest == Flake.version ? "" : " (newest published: \(latest))").")
                .foregroundStyle(.secondary)
        case .available(let release):
            Text("Alloy \(release.version) is available").font(.title3.weight(.semibold))
            Text("You have version \(Flake.displayVersion).").foregroundStyle(.secondary)
            notes(release)
            Text(updater.canInstallInPlace
                 ? "Alloy restarts to finish. Your games, settings and game engine stay as they are."
                 : "Alloy can't replace itself from where it is. Download the new version and drag it into Applications.")
                .font(.callout).foregroundStyle(.tertiary).padding(.top, 4)
        case .needsNewerMacOS(let release):
            Text("Alloy \(release.version) needs a newer macOS").font(.title3.weight(.semibold))
            Text("It needs macOS \(release.minimumSystemVersion ?? "") or later. This version of Alloy keeps working.")
                .foregroundStyle(.secondary)
        case .downloading(let release, let fraction):
            Text("Downloading Alloy \(release.version)…").font(.title3.weight(.semibold))
            ProgressView(value: fraction).frame(width: 300).padding(.top, 4)
        case .ready(let release):
            Text("Alloy \(release.version) is ready").font(.title3.weight(.semibold))
            Text("It's installed when you quit Alloy, so the next time you open it you have the new version. Or restart now.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            notes(release)
        case .installing(let release):
            Text("Installing Alloy \(release.version)…").font(.title3.weight(.semibold))
            Text("Alloy will restart in a moment.").foregroundStyle(.secondary)
        case .failed(let message, _):
            Text("The update didn't finish").font(.title3.weight(.semibold))
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func notes(_ release: AppRelease) -> some View {
        if let notes = release.notes, !notes.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(notes.prefix(5), id: \.self) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.tertiary)
                        Text(note).font(.callout)
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch updater.state {
        case .available(let release):
            Button("Later") { dismissWindow(id: "updates") }
            if updater.canInstallInPlace {
                Button("Install and Restart") { Task { await updater.install(release, gamesRunning: model.anyGameRunning) } }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Download") { NSWorkspace.shared.open(release.url) }.keyboardShortcut(.defaultAction)
            }
        case .failed(_, let release):
            Button("Open flake.co.in") { NSWorkspace.shared.open(Flake.alloyPage) }
            if let release, updater.canInstallInPlace {
                Button("Try Again") { Task { await updater.install(release, gamesRunning: model.anyGameRunning) } }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Try Again") { Task { await updater.check() } }.keyboardShortcut(.defaultAction)
            }
        case .ready(let release):
            Button("Later") { dismissWindow(id: "updates") }
            Button("Restart Now") { updater.restartNow(release, gamesRunning: model.anyGameRunning) }
                .keyboardShortcut(.defaultAction)
        case .downloading:
            // A background download carries on with the window closed.
            Button("Close") { dismissWindow(id: "updates") }
        case .installing, .checking, .idle:
            Button("Close") { dismissWindow(id: "updates") }.disabled(true)
        default:
            Button("Done") { dismissWindow(id: "updates") }.keyboardShortcut(.defaultAction)
        }
    }
}
