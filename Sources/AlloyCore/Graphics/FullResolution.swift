import Foundation

/// Games see every pixel of a Retina display instead of the size it "looks like".
///
/// Wine's Mac driver tells Windows programs the display's size in points. A 14-inch MacBook Pro set to look like
/// 1512×982 has 3024×1964 pixels, and games offered nothing above about 1500×980 ("the max resolution I see in all
/// games is 1500x900", a player's report; Ghost of Tsushima, a player's report). With the driver's `RetinaMode` on, programs see
/// pixels: the desktop, the list of screen modes and window sizes all double.
///
/// It is one setting for the whole environment: Wine reads it once per program, and the screen's modes are shared by
/// every program of a running environment, so a game started with it on beside Steam started with it off would get
/// Steam's sizes in points while drawing in pixels. Alloy therefore changes it only while the environment is closed.
///
/// Measured 19 Dec 2026 on Alloy's engine (Wine 11.0, DXMT) with a display set to look like 1800×1169 (3600×2338
/// behind it): off, the desktop is 1800×1169 with 25 sizes; on, 3600×2338 with 44 sizes, in DXGI and in
/// EnumDisplaySettings alike. Hello Neighbor (DirectX 11) then started full screen at its saved 3024×1964, which the
/// usual list doesn't have, and its picture filled the screen.
public enum FullResolution {
    static let key = #"HKCU\Software\Wine\Mac Driver"#
    static let value = "RetinaMode"

    /// True when the environment already has the setting the way `on` asks (absent counts as off, Wine's default).
    public static func isSet(_ on: Bool, in prefix: WinePrefix) -> Bool {
        guard let text = try? String(contentsOf: prefix.path.appendingPathComponent("user.reg"), encoding: .utf8) else { return !on }
        return isSet(on, userRegistry: text)
    }

    /// Wine counts a value starting with y, t or 1 as on (`IS_OPTION_TRUE`).
    static func isSet(_ on: Bool, userRegistry text: String) -> Bool {
        var inKey = false, found = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                inKey = line.lowercased().hasPrefix(#"[software\\wine\\mac driver]"#)
            } else if inKey && line.lowercased().hasPrefix(#""retinamode"=""#) {
                let start = line.index(line.startIndex, offsetBy: #""retinamode"=""#.count)
                found = start < line.endIndex && "yYtT1".contains(line[start])
            }
        }
        return found == on
    }

    /// `wine reg add` in the game's environment, with the game's own environment variables.
    public static func command(on: Bool, like launch: LaunchCommand) -> LaunchCommand {
        LaunchCommand(executable: launch.executable,
                      arguments: ["reg", "add", key, "/v", value, "/t", "REG_SZ", "/d", on ? "y" : "n", "/f"],
                      environment: launch.environment)
    }

    /// What games are told the main display's size is without and with the setting, or nil on a display without
    /// Retina pixels, where it changes nothing.
    public static func sizes() -> (usual: String, full: String)? {
        guard let display = DisplayInfo.pointSizeAndScale(), display.scale > 1 else { return nil }
        return ("\(display.width)×\(display.height)", "\(display.width * display.scale)×\(display.height * display.scale)")
    }

    public static let title = "Full resolution"

    public static func summary(usual: String, full: String) -> String {
        "Games can use every pixel of your display: up to \(full) instead of \(usual)."
    }

    public static let help = "Without it, games see the size your display “looks like” in System Settings › Displays, about half its pixels each way. Higher resolutions take much more from your Mac: if the game slows down, lower its resolution or turn on its upscaling. The setting is shared by everything in the game's environment, so in a Steam or Epic environment the store's window gets smaller too. It changes when the environment next starts: close Steam or Epic first if they're open."
}
