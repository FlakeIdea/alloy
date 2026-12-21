import AlloyCore
import AppKit
import SwiftUI

/// Settings › Locations › Game engine, and the same choice in first-time setup: Alloy's engines on another drive
/// (`EngineStorage`), after a look at the drive (`DriveCheck`) so a slow one is named before anything moves.
struct EngineMoveState: Equatable {
    enum Phase: Equatable { case checking, confirm, moving }
    var phase: Phase
    /// The folder the engines go to; Alloy's own engines folder when they go back to the Mac.
    var destination: URL
    var goingHome: Bool
    var needed: Int64 = 0
    var copied: Int64 = 0
    var report: DriveCheck.Report?

    var diskName: String { goingHome ? "this Mac" : report?.facts.volumeName ?? destination.deletingLastPathComponent().lastPathComponent }
}

extension AppModel {
    /// "On this Mac." or "On “Drive”, in “Folder”.", and that the drive is away when it is.
    var engineLocationSummary: String {
        guard let target = EngineStorage.movedTo(runtimesDirectory) else { return "On this Mac." }
        if let missing = EngineStorage.missingDisk(runtimesDirectory) { return "On “\(missing)”, which isn't connected." }
        let disk = AppModel.diskSummary(of: target)
        return disk == "on this Mac" ? "On this Mac, in “\(target.deletingLastPathComponent().lastPathComponent)”."
                                     : "\(disk.prefix(1).uppercased() + disk.dropFirst()), in “\(target.deletingLastPathComponent().lastPathComponent)”."
    }

    var engineIsMoved: Bool { EngineStorage.movedTo(runtimesDirectory) != nil }

    /// Says so and answers true when the engines are on a drive that isn't connected: nothing can be installed or
    /// started then, and installing into the link would only fail.
    @discardableResult
    func engineDriveIsMissing() -> Bool {
        guard let disk = EngineStorage.missingDisk(runtimesDirectory) else { return false }
        alert = AlertItem(title: "Connect “\(disk)”",
                          message: "Alloy's game engine is kept on “\(disk)”, which isn't connected, so games can't start. Connect the drive and try again. Nothing is lost; Alloy finds the engine as soon as the drive is back.")
        return true
    }

    func chooseEngineFolder() {
        guard engineMove == nil else { return }
        if let dir = AppModel.chooseFolder(prompt: "Keep Game Engine Here") { planEngineMove(to: dir) }
    }

    /// Looks at the drive and what would move, then asks (or says why not). `chosen` nil: back to this Mac.
    func planEngineMove(to chosen: URL?) {
        guard engineMove == nil, !engineDriveIsMissing() else { return }
        if let busy = prefixes.first(where: { isRunning(in: $0) }) {
            alert = AlertItem(title: "Close what's running first",
                              message: "Something is still running in “\(busy.name)”. Quit the game, Steam or launcher, then move the game engine.")
            return
        }
        let runtimes = runtimesDirectory
        let destination = chosen.map(EngineStorage.destination(for:)) ?? runtimes
        engineMove = EngineMoveState(phase: .checking, destination: destination, goingHome: chosen == nil)
        Task {
            let (needed, problem, report) = await Task.detached { () -> (Int64, EngineStorage.Problem?, DriveCheck.Report?) in
                let needed = EngineStorage.size(runtimes)
                if chosen == nil { return (needed, nil, nil) }
                if let problem = EngineStorage.problem(moving: runtimes, to: destination, needed: needed) { return (needed, problem, nil) }
                return (needed, nil, chosen.flatMap { DriveCheck.inspect($0) })
            }.value
            if let problem {
                engineMove = nil
                alert = AlertItem(title: "Alloy's game engine can't go there", message: problem.localizedDescription)
                return
            }
            if let report, report.verdict.refuses {
                engineMove = nil
                alert = AlertItem(title: DriveCheck.label(report.verdict),
                                  message: DriveCheck.explanation(report.verdict, name: report.facts.volumeName, what: "Alloy's game engine"))
                return
            }
            engineMove?.needed = needed
            engineMove?.report = report
            engineMove?.phase = .confirm
        }
    }

    /// The question's title and text, from what the drive check found.
    var engineMoveQuestion: (title: String, message: String, button: String) {
        guard let move = engineMove else { return ("", "", "Move") }
        let size = move.needed > 0 ? " (\(ByteCountFormatter.string(fromByteCount: move.needed, countStyle: .file)))" : ""
        if move.goingHome {
            return ("Move Alloy's game engine back to this Mac?\(size)", "Alloy copies the engine to this Mac, checks the copy, then removes it from the other drive.", "Move")
        }
        let keep = " Keep “\(move.diskName)” connected whenever you play: without it no game can start, even one stored on this Mac."
        if let report = move.report, report.verdict.warns {
            return ("\(DriveCheck.label(report.verdict)): “\(move.diskName)”",
                    DriveCheck.explanation(report.verdict, name: move.diskName, what: "Alloy's game engine") + keep, "Move Anyway")
        }
        return ("Move Alloy's game engine to “\(move.diskName)”?\(size)",
                (move.report.map { DriveCheck.explanation($0.verdict, name: move.diskName, what: "Alloy's game engine") } ?? "") + keep, "Move")
    }

    func moveEngine() {
        guard var move = engineMove, move.phase == .confirm else { return }
        move.phase = .moving
        engineMove = move
        let runtimes = runtimesDirectory
        Task {
            let outcome = await Task.detached { () -> Result<Void, Error> in
                var last = Date.distantPast
                return Result {
                    try EngineStorage.move(runtimes, to: move.destination) { copied in
                        guard Date().timeIntervalSince(last) > 0.25 else { return }
                        last = Date()
                        Task { @MainActor [weak self] in self?.engineMove?.copied = copied }
                    }
                }
            }.value
            engineMove = nil
            refreshRuntimes()
            switch outcome {
            case .failure(let error):
                alert = AlertItem(title: "The game engine wasn't moved",
                                  message: "It is still where it was. \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            case .success:
                alert = AlertItem(title: move.goingHome ? "The game engine is back on this Mac" : "The game engine is now on “\(move.diskName)”",
                                  message: move.goingHome ? "Games start without the other drive again." : "Keep that drive connected whenever you play.")
            }
        }
    }
}

/// The question before the engine moves, wherever the move was asked for (Settings, first-time setup).
struct EngineMoveQuestion: ViewModifier {
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        let question = model.engineMoveQuestion
        content.confirmationDialog(question.title,
                                   isPresented: Binding(get: { model.engineMove?.phase == .confirm },
                                                        set: { if !$0, model.engineMove?.phase == .confirm { model.engineMove = nil } }),
                                   titleVisibility: .visible) {
            Button(question.button) { model.moveEngine() }
            Button("Cancel", role: .cancel) { model.engineMove = nil }
        } message: {
            Text(question.message)
        }
    }
}

/// What the engine move is doing right now, under its row: checking the drive, or copying with a bar.
struct EngineMoveProgress: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let move = model.engineMove {
            switch move.phase {
            case .checking:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking the drive…").font(.callout).foregroundStyle(.secondary) }
            case .moving:
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(min(move.copied, move.needed)), total: Double(max(move.needed, 1)))
                    Text("Moving the game engine to \(move.diskName): \(ByteCountFormatter.string(fromByteCount: move.copied, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: move.needed, countStyle: .file)). Don't start a game until it is done.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            case .confirm:
                EmptyView()
            }
        }
    }
}
