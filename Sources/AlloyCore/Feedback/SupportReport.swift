import Foundation

/// A diagnostic report the person chooses to send to Flake from Diagnostics, so the developers can fix the problem.
/// It holds what is needed to reproduce it: the Mac (model, chip, memory, macOS), Alloy's version, the game's
/// settings and files Alloy found, the engine and environment, the findings, how it ran (`PerformanceRecord`) and the end of the game's log. Home folder
/// paths and anything that looks like a password or token are removed (`LogRedactor`). It goes only to
/// `…/api/feedback/diagnostics`, which forwards it to support@flake.co.in, and only after the person clicks Send.
/// It carries a random reply key so Flake can answer in this Alloy (`SupportThread`); the key identifies nobody.
public struct SupportReport: Codable, Equatable, Sendable {
    public static let maxBytes = 400_000

    public var game: String
    public var alloyVersion: String
    public var note: String
    public var body: String
    /// Lets Flake reply under Messages; only this Mac keeps it (`SupportReplies.newKey()`).
    public var replyKey: String?
    /// True for a report sent with "Send advanced diagnostics" on (`AdvancedDiagnostics`): the service takes a longer
    /// one. Left out of the usual report, which is sent exactly as before.
    public var advanced: Bool?
    /// Sent from inside a conversation (Flake asked for it there, or it follows a change Flake suggested): the
    /// conversation's number and key, so the server notes the report in it.
    public var thread: Into?
    /// Alloy 3.1 and later: whether Alloy sent it by itself or the player clicked to send it.
    public var sentBy: FeedbackSender?

    public struct Into: Codable, Equatable, Sendable {
        public let id: Int
        public let key: String
        public let kind: String?
        public init(_ thread: SupportThread) {
            id = thread.id
            key = thread.key
            kind = thread.isChat ? "chat" : nil
        }
    }

    public init(game: String, alloyVersion: String, note: String, body: String, replyKey: String? = nil, advanced: Bool = false) {
        self.replyKey = replyKey
        self.advanced = advanced ? true : nil
        self.game = String(game.prefix(200))
        self.alloyVersion = String(alloyVersion.prefix(40))
        self.note = String(LogRedactor.redact(note).prefix(4000))
        var text = body
        // Keeps the start (settings, findings) and the end of the log when a report is very long.
        let limit = advanced ? AdvancedDiagnostics.maxBytes : Self.maxBytes
        if text.utf8.count > limit - 10_000 {
            // Cut by bytes, as the limit is: by characters a log with other alphabets came out up to three times over.
            // An advanced report keeps more of its start: the settings and the file list come before the logs.
            let bytes = Array(text.utf8)
            let start = advanced ? 400_000 : 60_000
            let head = String(decoding: bytes.prefix(start), as: UTF8.self)
            let tail = String(decoding: bytes.suffix(limit - start - 20_000), as: UTF8.self)
            text = head + "\n\n[… middle of the log left out …]\n\n" + tail
        }
        self.body = text
    }

    /// The Mac, beyond `DiagnosticReport.systemInfo()` (already under System): model and chip help most with graphics
    /// problems.
    public static func macDetails() -> [String: String] {
        func sysctl(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            return String(cString: buffer)
        }
        var out: [String: String] = [:]
        out["Mac model"] = sysctl("hw.model") ?? "unknown"
        out["Chip"] = sysctl("machdep.cpu.brand_string") ?? "unknown"
        out["CPU cores"] = "\(ProcessInfo.processInfo.activeProcessorCount)"
        out["Low Power Mode"] = ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"
        out["Thermal state"] = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "hot (macOS is slowing it down)"
        case .critical: "very hot (macOS is slowing it down a lot)"
        @unknown default: "unknown"
        }
        return out
    }

    /// The text that is sent: the usual diagnostic report with the extra sections a developer needs.
    public static func compose(report: DiagnosticReport, alloyVersion: String, traits: GameTraits?, runtime: WineRuntime?,
                               prefix: WinePrefix?, graphics: GraphicsConfiguration?, gameLog: GameOwnLog.Found? = nil,
                               extra: [String: String] = [:]) -> String {
        var out = report.markdown()
        out += "\n## Alloy\n- Version: \(alloyVersion)\n"
        out += "\n## Mac\n"
        for (k, v) in macDetails().sorted(by: { $0.key < $1.key }) { out += "- \(k): \(v)\n" }
        if let traits {
            out += "\n## Game files\n- DirectX: \(traits.vulkanOnly ? "not used (a Vulkan game: runs through MoltenVK)" : "\(traits.usage)")\n- Architecture: \(traits.machine.rawValue)\n"
            out += "- Unreal Engine: \(traits.isUnreal ? "yes" : "no")\n- Unity: \(traits.isUnity ? "yes" : "no")\n- Upscalers found: \(describe(traits.dlss))\n"
        }
        if let graphics, let data = try? JSONEncoder.sorted.encode(graphics), let json = String(data: data, encoding: .utf8) {
            out += "\n## Graphics settings\n```json\n\(LogRedactor.redact(json))\n```\n"
        }
        if let runtime {
            out += "\n## Engine features\n"
            let flags: [(String, Bool)] = [("Alloy Engine", runtime.hasDXMT), ("D3DMetal", runtime.hasD3DMetal), ("MoltenVK", runtime.hasMoltenVK),
                                           ("DLSS → MetalFX", runtime.hasNVNGX), ("MetalFX frame generation", runtime.hasFrameInterpolation),
                                           ("msync", runtime.hasMSync), ("esync", runtime.hasESync), ("GStreamer video", runtime.hasGStreamer),
                                           ("GnuTLS", runtime.hasGnuTLS), ("Game Mode bundles", runtime.hasGameModeBundles)]
            out += flags.map { "- \($0.0): \($0.1 ? "yes" : "no")" }.joined(separator: "\n") + "\n"
            out += "- Wine: \(runtime.version ?? "unknown")\n"
        }
        if let prefix {
            out += "\n## Environment\n- Windows version: \(WindowsVersion.current(in: prefix)?.title ?? "unknown")\n"
            out += "- Initialised: \(prefix.isInitialized() ? "yes" : "no")\n"
        }
        if let gameLog {
            out += "\n## The game's own log: \(gameLog.kind) (last \(gameLog.lines.count) lines, redacted)\n"
            out += "- File: \(LogRedactor.redact(gameLog.url.path))\n- Last written: \(ISO8601DateFormatter().string(from: gameLog.modified))\n"
            out += "```\n\(gameLog.lines.joined(separator: "\n"))\n```\n"
        }
        for (k, v) in extra.sorted(by: { $0.key < $1.key }) { out += "\n## \(k)\n\(LogRedactor.redact(v))\n" }
        return out
    }

    static func describe(_ usage: DLSSUsage) -> String {
        var parts: [String] = []
        if usage.contains(.upscaling) { parts.append("DLSS") }
        if usage.contains(.frameGeneration) { parts.append("DLSS Frame Generation") }
        if usage.contains(.streamline) { parts.append("NVIDIA Streamline") }
        if usage.contains(.amdFidelityFX) { parts.append("AMD FidelityFX") }
        return parts.isEmpty ? "none" : parts.joined(separator: ", ")
    }

    /// `…/api/feedback` → `…/api/feedback/diagnostics`.
    public static func endpoint(from feedback: URL?) -> URL? {
        feedback?.appendingPathComponent("diagnostics")
    }

    public enum SendError: Error, Equatable { case noAddress, rejected(Int), offline }

    /// What the server answered: the report's number, and whether it kept the reply key.
    public struct Receipt: Decodable, Equatable, Sendable {
        public let id: Int?
        public let replies: Bool?
        /// The line the server added to the conversation the report was sent into.
        public let message: SupportMessage?

        public init(id: Int?, replies: Bool?, message: SupportMessage? = nil) {
            self.id = id
            self.replies = replies
            self.message = message
        }
    }

    @discardableResult
    public func send(to endpoint: URL?, session: URLSession = AlloyHTTP.session) async throws -> Receipt {
        guard let endpoint else { throw SendError.noAddress }
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(self)
        guard let (data, response) = try? await session.data(for: request) else { throw SendError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SendError.rejected(status) }
        return (try? JSONDecoder().decode(Receipt.self, from: data)) ?? Receipt(id: nil, replies: nil)
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
