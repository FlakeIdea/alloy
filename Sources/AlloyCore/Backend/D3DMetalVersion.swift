import Foundation

/// A D3DMetal version as Apple writes it in D3DMetal.framework's Info.plist ("3.0", "4.0b4"), ordered so that a release
/// comes after its betas: 3.0 < 4.0b3 < 4.0b4 < 4.0 < 4.1b1. (A plain numeric string comparison put "4.0" before
/// "4.0b4", so the final 4.0 would have lost to its own beta.)
public struct D3DMetalVersion: Comparable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int
    /// The beta's number; nil for a release.
    public var beta: Int?

    public init(major: Int, minor: Int = 0, patch: Int = 0, beta: Int? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.beta = beta
    }

    /// Reads "4.0b4", "4.0 beta 4", "3.0" or "2.1.1"; nil for anything else.
    public init?(_ text: String?) {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty,
              let match = text.wholeMatch(of: #/(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:\s*(?:b|beta)\s*(\d+))?/#),
              let major = Int(match.1) else { return nil }
        self.init(major: major, minor: match.2.flatMap { Int($0) } ?? 0, patch: match.3.flatMap { Int($0) } ?? 0,
                  beta: match.4.flatMap { Int($0) })
    }

    public static func < (a: D3DMetalVersion, b: D3DMetalVersion) -> Bool {
        if (a.major, a.minor, a.patch) != (b.major, b.minor, b.patch) {
            return (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
        }
        return (a.beta ?? Int.max) < (b.beta ?? Int.max)
    }

    /// "4.0 beta 4", "3.0", "2.1.1".
    public var description: String {
        let number = patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
        return beta.map { "\(number) beta \($0)" } ?? number
    }

    /// Whether version `a` is older than `b`, as Apple numbers them; a version that can't be read counts as oldest.
    public static func isOlder(_ a: String?, than b: String?) -> Bool {
        switch (D3DMetalVersion(a), D3DMetalVersion(b)) {
        case let (x?, y?): return x < y
        case (nil, _?): return true
        default: return false
        }
    }

    /// The version for people to read ("4.0 beta 4"), or the text as Apple wrote it when it can't be read.
    public static func display(_ text: String?) -> String? {
        D3DMetalVersion(text)?.description ?? text
    }

    // MARK: What Alloy points people to

    /// The newest toolkit release Alloy is tested with (17 Dec 2026: Cyberpunk 2077 on D3DMetal 4.0b4 in Alloy).
    public static let recommended = D3DMetalVersion(major: 4, minor: 0, beta: 4)
    /// Its name on Apple's download page.
    public static let recommendedDownloadName = "Evaluation environment for Windows games 4.0 beta 4"
    /// Apple's download page for the evaluation environment (free; Apple asks people to sign in with their Apple
    /// Account). Alloy never downloads or ships D3DMetal itself: Apple's licence doesn't allow it.
    public static let downloadPage = URL(string: "https://developer.apple.com/download/all/?q=Evaluation%20environment%20for%20Windows%20games")!
    /// Apple's Read Me for 4.0 beta 4: "only runs on Apple Silicon Macs running macOS 15 Sequoia or higher".
    public static let minimumMacOSForVersion4 = 15

    /// The macOS major version a D3DMetal version needs, as far as Apple says.
    public static func minimumMacOS(for version: D3DMetalVersion) -> Int? {
        version.major >= 4 ? minimumMacOSForVersion4 : nil
    }

    /// Whether to offer the recommended D3DMetal to someone who has `installed` (nil: none added yet) on a Mac running
    /// macOS `macOSMajor`: when it is newer than theirs and runs on their macOS.
    public static func offersRecommended(over installed: String?, macOSMajor: Int) -> Bool {
        if let need = minimumMacOS(for: recommended), macOSMajor < need { return false }
        guard let installed else { return true }
        guard let version = D3DMetalVersion(installed) else { return false }
        return version < recommended
    }
}
