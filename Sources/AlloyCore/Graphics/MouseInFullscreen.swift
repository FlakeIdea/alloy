import Foundation

/// Keeps the pointer on the game's display while a fullscreen game is in front.
///
/// With one display Wine does this by itself. With two or more it doesn't: a fullscreen window's pointer is only
/// held when the window covers every display, unless `GrabFullscreen` is on (win32u `clip_fullscreen_window`, read
/// from the `X11 Driver` key on every platform, the Mac included). A game that doesn't hold the pointer itself then
/// lets it slide onto the second display, and the next click there takes the game out of focus (Fallout 4 with a
/// second monitor beside it, 17 Dec). Switching apps (Command-Tab) still releases the pointer. Older Wine builds
/// (the Game Porting Toolkit's 7.7) ignore the switch.
///
/// Read in the engine's source (Wine 11.0). Not tested with two displays: the Mac this was written on has one.
public enum MouseInFullscreen {
    static let value = "GrabFullscreen"

    /// True when the environment already has the switch the way `on` asks (absent counts as off, Wine's default).
    public static func isSet(_ on: Bool, in prefix: WinePrefix) -> Bool {
        guard let text = try? String(contentsOf: prefix.path.appendingPathComponent("user.reg"), encoding: .utf8) else { return !on }
        return isSet(on, userRegistry: text)
    }

    static func isSet(_ on: Bool, userRegistry text: String) -> Bool {
        var inKey = false, found = false
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                inKey = line.lowercased().hasPrefix(#"[software\\wine\\x11 driver]"#)
            } else if inKey && line.lowercased().hasPrefix(#""grabfullscreen"="#) {
                found = line.lowercased().hasPrefix(#""grabfullscreen"="y""#)
            }
        }
        return found == on
    }

    /// `wine reg add` in the game's environment, with the game's own environment variables.
    public static func command(on: Bool, like launch: LaunchCommand) -> LaunchCommand {
        LaunchCommand(executable: launch.executable,
                      arguments: ["reg", "add", ScaledFullscreen.key, "/v", value, "/t", "REG_SZ", "/d", on ? "Y" : "N", "/f"],
                      environment: launch.environment)
    }
}
