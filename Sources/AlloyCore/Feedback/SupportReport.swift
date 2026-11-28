import Foundation

/// A diagnostic report the person chooses to send to Flake from Diagnostics, so the developers can fix the problem.
/// It holds what is needed to reproduce it: the Mac (model, chip, memory, macOS), Alloy's version, the game's
/// settings and files Alloy found, the engine and environment, the findings and the end of the game's log. Home folder
/// paths and anything that looks like a password or token are removed (`LogRedactor`). It goes only to
/// `…/api/feedback/diagnostics`, which forwards it to support@flake.co.in, and only after the person clicks Send.
public struct SupportReport: Codable, Equatable, Sendable {
    public static let maxBytes = 400_000

    public var game: String
    public var alloyVersion: String
    public var note: String
    public var body: String

    public init(game: String, alloyVersion: String, note: String, body: String) {
        self.game = String(game.prefix(200))
        self.alloyVersion = String(alloyVersion.prefix(40))
        self.note = String(LogRedactor.redact(note).prefix(4000))
        var text = body
        // Keeps the start (settings, findings) and the end of the log when a report is very long.
        if text.utf8.count > Self.maxBytes - 10_000 {
            let head = String(text.prefix(60_000))
            let tail = String(text.suffix(Self.maxBytes - 80_000))
            text = head + "\n\n[… middle of the log left out …]\n\n" + tail
        }
        self.body = text
    }

    /// The Mac, beyond `DiagnosticReport.systemInfo()`: model and chip help most with graphics problems.
    public static func macDetails() -> [String: String] {
        func sysctl(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            return String(cString: buffer)
        }
        var out = DiagnosticReport.systemInfo()
        out["Mac model"] = sysctl("hw.model") ?? "unknown"
        out["Chip"] = sysctl("machdep.cpu.brand_string") ?? "unknown"
        out["CPU cores"] = "\(ProcessInfo.processInfo.activeProcessorCount)"
        out["Low Power Mode"] = ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"
        out["Thermal state"] = "\(ProcessInfo.processInfo.thermalState.rawValue)"
        return out
    }

    /// The text that is sent: the usual diagnostic report with the extra sections a developer needs.
    public static func compose(report: DiagnosticReport, alloyVersion: String, traits: GameTraits?, runtime: WineRuntime?,
                               prefix: WinePrefix?, graphics: GraphicsConfiguration?, extra: [String: String] = [:]) -> String {
        var out = report.markdown()
        out += "\n## Alloy\n- Version: \(alloyVersion)\n"
        out += "\n## Mac\n"
        for (k, v) in macDetails().sorted(by: { $0.key < $1.key }) { out += "- \(k): \(v)\n" }
        if let traits {
            out += "\n## Game files\n- DirectX: \(traits.usage)\n- Architecture: \(traits.machine.rawValue)\n"
            out += "- Unreal Engine: \(traits.isUnreal ? "yes" : "no")\n- Upscalers found: \(describe(traits.dlss))\n"
        }
        if let graphics, let data = try? JSONEncoder.sorted.encode(graphics), let json = String(data: data, encoding: .utf8) {
            out += "\n## Graphics settings\n```json\n\(LogRedactor.redact(json))\n```\n"
        }
        if let runtime {
            out += "\n## Engine features\n"
            let flags: [(String, Bool)] = [("DXMT", runtime.hasDXMT), ("D3DMetal", runtime.hasD3DMetal), ("MoltenVK", runtime.hasMoltenVK),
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

    public func send(to endpoint: URL?, session: URLSession = AlloyHTTP.session) async throws {
        guard let endpoint else { throw SendError.noAddress }
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(self)
        guard let (_, response) = try? await session.data(for: request) else { throw SendError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SendError.rejected(status) }
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
