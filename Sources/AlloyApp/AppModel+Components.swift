import Foundation
import AlloyCore

/// Answers about what's installed in an environment, kept until its registry or system folder changes.
/// Pages ask on every redraw, and the real checks read the environment's registry file (several megabytes).
final class ComponentCache {
    private struct Entry { let stamp: [Date?]; let value: String? }
    private var entries: [String: Entry] = [:]

    func value(_ key: String, in prefix: WinePrefix, compute: () -> String?) -> String? {
        let fm = FileManager.default
        let stamp = ["system.reg", "drive_c/windows/system32", "drive_c/windows/syswow64", "drive_c/windows/mono"].map {
            (try? fm.attributesOfItem(atPath: prefix.path.appendingPathComponent($0).path))?[.modificationDate] as? Date
        }
        let id = "\(prefix.id.uuidString):\(key)"
        if let entry = entries[id], entry.stamp == stamp { return entry.value }
        let value = compute()
        entries[id] = Entry(stamp: stamp, value: value)
        return value
    }
}

/// Engine comparisons, cleared whenever the list of engines changes.
final class EngineCache {
    var newer: [String: WineRuntime?] = [:]
    var replaced: [WineRuntime]?
    func clear() { newer = [:]; replaced = nil }
}

extension AppModel {
    func isInstalled(_ component: WindowsComponent, in prefix: WinePrefix) -> Bool {
        componentCache.value(component.rawValue, in: prefix) { component.isInstalled(in: prefix) ? "yes" : nil } != nil
    }

    /// Installed version of the 64-bit Visual C++ runtime in this environment, or nil.
    func visualCppVersion(in prefix: WinePrefix) -> String? {
        visualCppInstalled[prefix.id] ?? componentCache.value("vcpp-version", in: prefix) { VisualCppRuntime.installedVersion(.x64, in: prefix) }
    }

    func canInstallVisualCpp(in prefix: WinePrefix) -> Bool {
        componentCache.value("vcpp-can-install", in: prefix) { VisualCppRuntime.canInstall(in: prefix) ? "yes" : nil } != nil
    }
}
