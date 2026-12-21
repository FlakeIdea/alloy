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
        /// An "ensure": Unreal noted something unexpected, wrote this file and carried on. Not what stopped a game.
        public var isHandledEnsure: Bool {
            type.caseInsensitiveCompare("Ensure") == .orderedSame || message.range(of: "Ensure condition failed", options: .caseInsensitive) != nil
        }
        /// Unreal was told to draw with DirectX 11 (-dx11) and the game was made without it.
        public var refusesDirectX11: Bool {
            message.range(of: #"Unable to launch with RHI '?D3D11'?|RHI '?D3D11'? .{0,40}not (?:configured|supported)"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// The newest crash any game in the prefix wrote at or after `since`.
    public static func latest(in prefix: WinePrefix, since: Date, fileManager: FileManager = .default) -> Details? {
        let users = prefix.path.appendingPathComponent("drive_c/users")
        var files: [(Date, URL)] = []
        for user in (try? fileManager.contentsOfDirectory(atPath: users.path)) ?? [] {
            let local = users.appendingPathComponent(user).appendingPathComponent("AppData/Local")
            for game in (try? fileManager.contentsOfDirectory(atPath: local.path)) ?? [] {
                let crashes = local.appendingPathComponent(game).appendingPathComponent("Saved/Crashes")
                for id in (try? fileManager.contentsOfDirectory(atPath: crashes.path)) ?? [] {
                    let file = crashes.appendingPathComponent(id).appendingPathComponent("CrashContext.runtime-xml")
                    guard let date = (try? fileManager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
                          date >= since else { continue }
                    files.append((date, file))
                }
            }
        }
        // Newest first, and the first that really stopped the program: Unreal writes the same kind of file for an
        // "ensure" it handled and carried on from (the Epic Games Launcher writes one at every start).
        for (_, file) in files.sorted(by: { $0.0 > $1.0 }) {
            guard let data = try? Data(contentsOf: file), let crash = parse(String(decoding: data, as: UTF8.self)),
                  !crash.isHandledEnsure else { continue }
            return crash
        }
        return nil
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
        s.replacingOccurrences(of: "&#xD;&#xA;", with: "\n").replacingOccurrences(of: "&#xA;", with: "\n").replacingOccurrences(of: "&#xD;", with: "\n")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    public static let directX12OnlyTitle = "This game only runs with DirectX 12"

    /// The finding for a crash. On Alloy's DirectX 12, Unreal games can nearly always run DirectX 11 instead.
    public static func finding(_ crash: Details, ranDX12OnAlloy: Bool) -> DiagnosticFinding {
        // One line: the file keeps the message's line breaks, and a finding is read as a sentence.
        let message = crash.message.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        // A Microsoft GDK build stopping because Microsoft's Gaming Runtime isn't there (Minecraft Dungeons II).
        if crash.message.range(of: GamingRuntime.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            var finding = GamingRuntime.finding
            finding.evidence = LogRedactor.redact(message)
            return finding
        }
        if crash.refusesDirectX11 {
            var finding = DiagnosticFinding(kind: .crash, severity: .error,
                title: directX12OnlyTitle,
                detail: "Use DirectX 11 is on for this game, so Alloy started it with -dx11, and the game stopped with: “\(LogRedactor.redact(message))”.",
                suggestion: "Click Let the Game Choose DirectX and start it again: it then runs with DirectX 12 on Alloy's engine. If that doesn't work well, D3DMetal is the other way to run DirectX 12.",
                subject: "unrealcrash", evidence: nil)
            finding.fixes = [.letGameChooseDirectX, .addD3DMetal]
            return finding
        }
        let graphics = (crash.message + crash.stack.joined()).range(of: #"D3D12|RHI|GPU|DXGI|d3d12\.dll|dxgi\.dll"#, options: .regularExpression) != nil
        var detail = "The game's own crash file says: “\(LogRedactor.redact(message))”."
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

/// Microsoft GDK builds of a game, made for the Xbox app and the Microsoft Store on PC, start through Microsoft's
/// Gaming Runtime (XGameRuntime), a part of Windows' Xbox services that Wine doesn't provide. Such a build stops at
/// start, with Unreal's "Game Runtime is not installed" (Minecraft Dungeons II, players' reports, whose program is
/// "…-WinGDK-Shipping.exe") or GDK's own "GameRuntimeDllNotFound" (Forever.Ago). No setting in Alloy changes this.
public enum GamingRuntime {
    public static let pattern = #"GameRuntimeDllNotFound|Failed to initialize the XGame Runtime|0x89240101|Game Runtime is not installed|GDKRuntimeInitialize"#

    public static var finding: DiagnosticFinding {
        DiagnosticFinding(kind: .runtimeLimitation, severity: .error,
            title: "This is a Microsoft Store / Xbox build of the game",
            detail: "This copy of the game is made with Microsoft's GDK, for the Xbox app and the Microsoft Store on PC. It needs Microsoft's Gaming Runtime, a part of Windows' Xbox services that Wine doesn't provide, so it stopped at start. No graphics setting changes that.",
            suggestion: "If the game is also sold on Steam, Epic or GOG, that version may be built differently, and is the one to try.",
            subject: "xbox-gaming-runtime", evidence: nil)
    }
}
