import Foundation

/// High-DPI Retina rendering and Windows UI scale for Wine's Mac driver (`RetinaMode` + `LogPixels`).
///
/// By default Wine renders at 1× logical points (`RetinaMode=n`, `LogPixels=96`) and macOS scales the window up to
/// the Retina display, making Steam, launchers and games look soft or pixelated. Turning `RetinaMode` on lets Wine
/// expose native Retina pixels; pairing it with `LogPixels=192` (200% Windows DPI) keeps Steam and Windows UI sharp at
/// normal size, while `LogPixels=96` exposes full Retina pixels at unscaled 100% UI size.
public enum RetinaDisplayMode: String, Codable, CaseIterable, Hashable, Sendable {
    /// Wine default: 1× logical resolution (`RetinaMode=n`, `LogPixels=96`).
    case off
    /// Native Retina pixels with 200% Windows UI scaling (`RetinaMode=y`, `LogPixels=192`).
    case retina200
    /// Native Retina pixels with 100% Windows UI scaling (`RetinaMode=y`, `LogPixels=96`).
    case retina100

    public var label: String {
        switch self {
        case .off: "Off (Wine default)"
        case .retina200: "Retina (200% UI scale)"
        case .retina100: "Retina (100% UI scale)"
        }
    }

    public var retinaModeValue: String {
        self == .off ? "n" : "y"
    }

    public var logPixels: Int {
        self == .retina200 ? 192 : 96
    }
}

/// Reads and writes Wine's Mac driver Retina flag (`RetinaMode`) and Windows DPI (`LogPixels`) in an environment's
/// `user.reg`.
public enum RetinaDisplay {
    public static let macDriverKey = #"HKCU\Software\Wine\Mac Driver"#
    public static let desktopKey = #"HKCU\Control Panel\Desktop"#
    public static let fontsKey = #"HKCU\Software\Wine\Fonts"#

    /// True when the environment already matches `mode` (absent values count as Wine's defaults: `RetinaMode=n`,
    /// `LogPixels=96`).
    public static func isSet(_ mode: RetinaDisplayMode, in prefix: WinePrefix) -> Bool {
        guard let text = try? String(contentsOf: prefix.path.appendingPathComponent("user.reg"), encoding: .utf8) else {
            return mode == .off
        }
        return isSet(mode, userRegistry: text)
    }

    static func isSet(_ mode: RetinaDisplayMode, userRegistry text: String) -> Bool {
        var section: Section?
        var retina = false
        var desktopDPI = 96
        var fontsDPI: Int?

        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                let lower = trimmed.lowercased()
                if lower.hasPrefix(#"[software\\wine\\mac driver]"#) {
                    section = .macDriver
                } else if lower.hasPrefix(#"[control panel\\desktop]"#) {
                    section = .desktop
                } else if lower.hasPrefix(#"[software\\wine\\fonts]"#) {
                    section = .fonts
                } else {
                    section = nil
                }
                continue
            }
            guard let section else { continue }
            let lower = trimmed.lowercased()
            switch section {
            case .macDriver:
                if lower.hasPrefix(#""retinamode"="#) {
                    retina = lower.hasPrefix(#""retinamode"="y""#)
                }
            case .desktop:
                if let value = parseLogPixels(lower) { desktopDPI = value }
            case .fonts:
                if let value = parseLogPixels(lower) { fontsDPI = value }
            }
        }

        let wantRetina = mode != .off
        let wantDPI = mode.logPixels
        let effectiveFontsDPI = fontsDPI ?? desktopDPI
        return retina == wantRetina && desktopDPI == wantDPI && effectiveFontsDPI == wantDPI
    }

    private enum Section {
        case macDriver, desktop, fonts
    }

    private static func parseLogPixels(_ lowerLine: String) -> Int? {
        let prefix = #""logpixels"=dword:"#
        guard lowerLine.hasPrefix(prefix) else { return nil }
        return Int(lowerLine.dropFirst(prefix.count), radix: 16)
    }

    /// `wine reg add` commands to apply `mode` in the game's environment.
    public static func commands(mode: RetinaDisplayMode, like launch: LaunchCommand) -> [LaunchCommand] {
        [
            LaunchCommand(executable: launch.executable,
                          arguments: ["reg", "add", macDriverKey, "/v", "RetinaMode", "/t", "REG_SZ", "/d", mode.retinaModeValue, "/f"],
                          environment: launch.environment),
            LaunchCommand(executable: launch.executable,
                          arguments: ["reg", "add", desktopKey, "/v", "LogPixels", "/t", "REG_DWORD", "/d", String(mode.logPixels), "/f"],
                          environment: launch.environment),
            LaunchCommand(executable: launch.executable,
                          arguments: ["reg", "add", fontsKey, "/v", "LogPixels", "/t", "REG_DWORD", "/d", String(mode.logPixels), "/f"],
                          environment: launch.environment),
        ]
    }
}
