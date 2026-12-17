import Foundation

/// Unreal Engine games show their fatal errors in a message box and write them to their own crash folder
/// (%LOCALAPPDATA%\<Game>\Saved\Crashes\<id>\CrashContext.runtime-xml), not to the output Alloy logs. Little
/// Nightmares Enhanced Edition (16 Dec 2026) closed with "fatal error" and a report that couldn't say which. Alloy
/// reads the crash written during the run, so the finding and the report carry the game's own words.
public enum UnrealCrash {
    public struct Details: Equatable, Sendable {
        public var type: String
        public var message: String
        /// The first frames of the call stack: module names and functions, which say whether it was graphics.
        public var stack: [String]
    }

    /// The newest crash any game in the prefix wrote at or after `since`.
    public static func latest(in prefix: WinePrefix, since: Date, fileManager: FileManager = .default) -> Details? {
        let users = prefix.path.appendingPathComponent("drive_c/users")
        var newest: (Date, URL)?
        for user in (try? fileManager.contentsOfDirectory(atPath: users.path)) ?? [] {
            let local = users.appendingPathComponent(user).appendingPathComponent("AppData/Local")
            for game in (try? fileManager.contentsOfDirectory(atPath: local.path)) ?? [] {
                let crashes = local.appendingPathComponent(game).appendingPathComponent("Saved/Crashes")
                for id in (try? fileManager.contentsOfDirectory(atPath: crashes.path)) ?? [] {
                    let file = crashes.appendingPathComponent(id).appendingPathComponent("CrashContext.runtime-xml")
                    guard let date = (try? fileManager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
                          date >= since, date > (newest?.0 ?? .distantPast) else { continue }
                    newest = (date, file)
                }
            }
        }
        guard let file = newest?.1, let data = try? Data(contentsOf: file) else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }

    static func parse(_ xml: String) -> Details? {
        func tag(_ name: String) -> String? {
            guard let open = xml.range(of: "<\(name)>"), let close = xml.range(of: "</\(name)>", range: open.upperBound..<xml.endIndex) else { return nil }
            return unescape(String(xml[open.upperBound..<close.lowerBound])).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let message = tag("ErrorMessage"), !message.isEmpty else { return nil }
        let stack = (tag("CallStack") ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(8)
        return Details(type: tag("CrashType") ?? "Crash", message: String(message.prefix(1500)), stack: Array(stack))
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// The finding for a crash. On Alloy's DirectX 12, Unreal games can nearly always run DirectX 11 instead.
    public static func finding(_ crash: Details, ranDX12OnAlloy: Bool) -> DiagnosticFinding {
        let graphics = (crash.message + crash.stack.joined()).range(of: #"D3D12|RHI|GPU|DXGI|d3d12\.dll|dxgi\.dll"#, options: .regularExpression) != nil
        var detail = "The game's own crash file says: “\(LogRedactor.redact(crash.message))”."
        if !crash.stack.isEmpty { detail += " Where: " + crash.stack.prefix(4).map { LogRedactor.redact($0) }.joined(separator: " ← ") + "." }
        var finding = DiagnosticFinding(kind: .crash, severity: .error,
            title: graphics ? "Unreal Engine stopped the game with a graphics error" : "Unreal Engine stopped the game (\(crash.type))",
            detail: detail,
            suggestion: ranDX12OnAlloy
                ? "Click Use DirectX 11: Unreal Engine games run DirectX 11 too, and that part of Alloy's engine is more mature. If it still fails, send a report."
                : "Send a report so the cause can be looked into.",
            subject: "unrealcrash", evidence: nil)
        if ranDX12OnAlloy { finding.fixes = [.forceDX11] }
        return finding
    }
}
