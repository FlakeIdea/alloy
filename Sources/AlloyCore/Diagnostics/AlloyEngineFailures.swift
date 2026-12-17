import Foundation

/// Games that don't start or that crash on Alloy Engine (DXMT): after `offerAt` such runs without a good one between,
/// Alloy offers D3DMetal, Apple's graphics path, as a one-click switch (or adds it first from Apple's toolkit).
public enum AlloyEngineFailures {
    public static let offerAt = 2

    /// Kinds of finding in a run's log that mean the game crashed or lost its graphics device, whenever it happened.
    static let crashKinds: Set<DiagnosticFinding.Kind> = [.crash, .illegalInstruction, .graphicsDeviceLost, .outOfMemory]

    /// Whether a run failed: it didn't open (`CrashStreak`), it ended on a crash signal at any point, or its log shows
    /// a crash. A person quitting the game, or Alloy stopping it, is not a failure.
    public static func failed(after state: LaunchState, ranFor seconds: TimeInterval, findings: [DiagnosticFinding]) -> Bool {
        if CrashStreak.didNotOpen(after: state, ranFor: seconds) { return true }
        if case .terminatedBySignal(let signal) = state, [4, 6, 10, 11].contains(signal) { return true }
        return showsCrash(findings)
    }

    /// The run's log shows a crash or a lost graphics device.
    public static func showsCrash(_ findings: [DiagnosticFinding]) -> Bool {
        findings.contains { crashKinds.contains($0.kind) && $0.severity == .error }
    }

    /// The new count after a run on Alloy Engine, and whether to offer D3DMetal now (from `offerAt` on).
    public static func record(failed: Bool, count: Int) -> (count: Int, offer: Bool) {
        guard failed else { return (0, false) }
        let next = count + 1
        return (next, next >= offerAt)
    }
}
