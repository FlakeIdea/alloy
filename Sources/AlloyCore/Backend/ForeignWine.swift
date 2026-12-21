import Foundation

/// A Wine that was already on the Mac and that Alloy only found: Homebrew's, or the Wine project's own apps.
///
/// Alloy lists these so someone who wants one can pick it, but a game started on one gets none of Alloy's engine. Without
/// Alloy's engine installed such a Wine used to be picked for every game without a word.
public enum ForeignWine {
    public static func isOne(_ runtime: WineRuntime) -> Bool {
        [.homebrew, .wineStable, .wineDevel, .wineStaging].contains(runtime.kind)
    }

    /// "Wine (Homebrew) 7.7 (/usr/local/bin/wine64)".
    public static func name(_ runtime: WineRuntime) -> String {
        "\(runtime.kind.displayName)\(runtime.version.map { " \($0)" } ?? "") (\(runtime.wineBinary.path))"
    }

    /// Before Wine 9 a 32-bit program needs a 32-bit Wine, which macOS hasn't run since 10.15.
    public static func isOldFor32Bit(_ runtime: WineRuntime) -> Bool {
        guard let major = runtime.version.flatMap({ Int($0.drop { !$0.isNumber }.prefix { $0.isNumber }) }) else { return false }
        return major < 9
    }

    /// Whether to ask for Alloy's engine before this start: none is installed, the game would run on a Wine Alloy
    /// only found, and the question hasn't been asked since Alloy was opened (a second Play starts the game on it).
    public static func asksForEngineFirst(runtime: WineRuntime, hasAlloyEngine: Bool, alreadyAsked: Bool) -> Bool {
        !hasAlloyEngine && !alreadyAsked && isOne(runtime)
    }
}
