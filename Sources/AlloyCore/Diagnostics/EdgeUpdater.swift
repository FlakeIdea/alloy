import Foundation

/// Microsoft's Edge updater, which the installer of Microsoft Edge WebView2 adds to an environment as two Windows
/// services (Epic's new launcher installs WebView2: `EpicLauncherPreview`). The "edgeupdate" service is set to start by
/// itself after a delay, which in Wine is two minutes into every session, and then it keeps running. Alloy waits for
/// every program a step started, so a step that took longer than that never finished: in an Epic environment Wine
/// Mono's install stayed at "Installing .NET support" until the updater was stopped (19 Dec), and a launcher's session
/// would stay open after the launcher closed. It also downloads WebView2's updates in the background, while WebView2
/// can't show anything in Wine on a Mac yet. Turned off once per environment, before a start; the services stay
/// installed, so turning them on again (Start 2 and 3) is all it takes to undo.
public enum EdgeUpdater {
    static let services = ["edgeupdate", "edgeupdatem"]
    static let program = "drive_c/Program Files (x86)/Microsoft/EdgeUpdate/MicrosoftEdgeUpdate.exe"

    /// The updater's services installed in this environment and not turned off (Wine keeps them in `system.reg`).
    /// The registry is read only when the updater's program is there.
    public static func servicesOn(in prefix: WinePrefix, fileManager: FileManager = .default) -> [String] {
        guard fileManager.fileExists(atPath: prefix.path.appendingPathComponent(program).path),
              let text = try? String(contentsOf: prefix.path.appendingPathComponent("system.reg"), encoding: .utf8) else { return [] }
        return servicesOn(registry: text)
    }

    static func servicesOn(registry text: String) -> [String] {
        var on: [String] = []
        var current: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let lower = line.lowercased()
            if line.hasPrefix("[") {
                current = services.first { name in
                    [#"[system\\controlset001\\services\\"#, #"[system\\currentcontrolset\\services\\"#].contains { lower.hasPrefix($0 + name + "]") }
                }
            } else if let service = current, lower.hasPrefix(#""start"=dword:"#) {
                if !lower.hasPrefix(#""start"=dword:00000004"#), !on.contains(service) { on.append(service) }
                current = nil
            }
        }
        return on
    }

    /// `wine reg add` setting one of the services to Disabled, with the environment variables of `launch`.
    public static func turnOffCommand(_ service: String, like launch: LaunchCommand) -> LaunchCommand {
        LaunchCommand(executable: launch.executable,
                      arguments: ["reg", "add", #"HKLM\System\CurrentControlSet\Services\"# + service,
                                  "/v", "Start", "/t", "REG_DWORD", "/d", "4", "/f"],
                      environment: launch.environment)
    }
}
