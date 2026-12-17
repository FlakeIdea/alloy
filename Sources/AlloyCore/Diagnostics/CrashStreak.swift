import Foundation

/// A game that keeps failing to open: after `threshold` starts in a row that crashed or quit with an error soon
/// after starting, Alloy suggests sending its diagnostics to Flake. A run that keeps going resets the count.
public enum CrashStreak {
    public static let threshold = 3

    /// Whether a run counts as "didn't open": the same rule that turns DLSS off after a crash. A run that lasted past
    /// `DLSSSafety.window` or quit normally is a good run.
    public static func didNotOpen(after state: LaunchState, ranFor seconds: TimeInterval, crashInLog: Bool = false) -> Bool {
        DLSSSafety.shouldTurnOff(after: state, ranFor: seconds, crashInLog: crashInLog)
    }

    /// The new count after a run, and whether to suggest sending diagnostics now (once per streak, at the threshold).
    public static func record(_ state: LaunchState, ranFor seconds: TimeInterval, count: Int,
                              crashInLog: Bool = false) -> (count: Int, suggest: Bool) {
        guard didNotOpen(after: state, ranFor: seconds, crashInLog: crashInLog) else { return (0, false) }
        let next = count + 1
        return (next, next == threshold)
    }

    public static let message = "We're sorry that this game keeps crashing. Please click the button below to send us the diagnostics report so that we can analyse and fix the issue. Usually problems are fixed within a week or with the next engine update."
}
