import Foundation

/// "Send advanced diagnostics" (Settings, off unless the person turns it on): a report that carries everything that
/// helps find a fault, where the usual one carries a summary and the end of the last log.
///
/// What it adds to a report (`whatItSends` says the same to the person before they turn it on):
///  - the complete logs of the game's recent runs, as Alloy kept them in its Logs folder;
///  - the names and sizes of the files in the game's own folder (never their contents), and the end of the log and
///    crash files the game wrote there;
///  - every Alloy setting of the game and of Alloy itself, and the Windows settings Wine keeps for the environment;
///  - the Mac's memory and display, beside the model, chip and macOS a usual report already has.
///
/// It also allows a checked test run (`checkedRunEnvironment`): the game is started once with Apple's Metal checks
/// and more of Wine's error logging, and what they report is sent when the game closes.
///
/// Only the game's own folder, its environment and Alloy's Logs folder are read. Home folder paths, the account's
/// name and anything that looks like a password or token are removed, as in every report (`LogRedactor`).
public enum AdvancedDiagnostics {
    /// The most an advanced report holds. The service takes 1,500,000 characters and 1,800,000 bytes.
    public static let maxBytes = 1_400_000

    public static let title = "Send advanced diagnostics"
    public static let summary = "Off unless you turn it on, and Alloy asks you to read what it does first. It is for tracking down a hard problem: reports you send to Flake then carry everything that helps find the fault, and Diagnostics can run a game once with graphics checks. Most people never need it."
    /// Said before the switch goes on, in Settings, and in the terms.
    public static let whatItSends = [
        "The complete logs of the game's recent runs, not just the end of the last one.",
        "The names and sizes of the files in the game's folder (never what is in them), and the end of any log or crash file the game wrote there.",
        "Every Alloy setting for the game and for Alloy, and the Windows settings of the game's environment.",
        "Your Mac's model, chip, memory, macOS version and display.",
        "From Diagnostics, a test run you start yourself: the game runs once with Apple's graphics checks and extra error logging, and what they report is sent when you quit the game.",
    ]
    /// The question behind the switch. It can't be answered by accident: the Turn On button stays disabled until the
    /// box beside `confirmTick` is ticked, it has no keyboard shortcut, and Return and Escape both keep it off.
    public static let confirmTitle = "Turn on advanced diagnostics?"
    /// The warning at the top of that question.
    public static let warning = "Please read this first. Advanced diagnostics sends far more about a game and your Mac than a usual report does. Turn it on only if you want to help track down a specific problem, or Flake asked you to. Most people never need it."
    /// How it works, in the order things happen.
    public static let howItWorks = [
        "Turning it on sends nothing by itself.",
        "From then on, every report you send to Flake is the longer, advanced one. That includes the report Alloy sends by itself when you answer that a game didn't run well, while that setting is on.",
        "Diagnostics gets a button, Run Once With Checks. It starts the game once with Apple's graphics checks on (the game runs a little slower) and sends the report when you quit the game.",
        "Preview in Diagnostics shows what would be sent. Turn the switch off here whenever you like, and reports go back to the usual short ones.",
    ]
    public static let confirmTick = "I have read this, and I want the reports I send to carry all of it."
    public static let whatItLeavesOut = "Your home folder's path, your account name and anything that looks like a password or token are removed first. Nothing outside the game's folder, its environment and Alloy's own Logs folder is read. Reports go to Flake only when you send one, or when you answer that a game didn't run well while “Send diagnostics when a game doesn't run well” is on."

    // MARK: The checked test run

    /// Apple's Metal API checks, reported in the log instead of ending the game, and the engine's detailed log.
    /// A game's own variables still win (they are applied after these). Errors only: with the checks' warnings
    /// written too ("redundant setStencilReferenceValue", "unused vertex binding", thousands for every frame) Hello
    /// Neighbor ran at 5 to 9 frames a second and wrote 26 MB of log in 50 seconds.
    public static let checkedRunEnvironment = [
        "MTL_DEBUG_LAYER": "1",
        "MTL_DEBUG_LAYER_ERROR_MODE": "nslog",
        "MTL_DEBUG_LAYER_WARNING_MODE": "ignore",
        "DXMT_LOG_LEVEL": "debug",
    ]
    /// Wine's exception and library-loading channels, added to what the log level already asks for; and, for
    /// controller reports, the devices Wine finds (`+plugplay`) and its controller warnings (`warn+hid`: not `+hid`,
    /// which writes a line for every input a controller sends).
    public static func wineDebug(adding base: String) -> String {
        var parts = base.split(separator: ",").map(String.init)
        for channel in ["+loaddll", "+seh", "+plugplay", "warn+hid"] where !parts.contains(channel) { parts.append(channel) }
        return parts.joined(separator: ",")
    }
    public static let checkedRunNote = "A checked test run (advanced diagnostics): Apple's graphics checks and extra error logging are on, so the game runs slower than usual. The report is sent when the game closes."
    public static let checkedRunExplanation = "Alloy starts the game once with Apple's graphics checks and extra error logging switched on. It runs slower than usual. Play to where the problem shows, then quit the game: Alloy sends the report to Flake by itself."

    // MARK: The game's folder

    /// File types listed wherever they are in the folder; everything is listed in its top two levels.
    static let alwaysListed: Set<String> = ["exe", "dll", "ini", "cfg", "json", "xml", "toml", "yaml", "yml", "log", "txt",
                                            "dmp", "mdmp", "asi", "bat", "cmd", "vdf", "acf", "manifest", "pak", "bin"]
    static let logTypes: Set<String> = ["log", "txt"]
    static let dumpTypes: Set<String> = ["dmp", "mdmp"]

    /// Names and sizes in the game's folder: every file in its top two levels, and further down the programs,
    /// libraries, settings, logs and crash files. Links are never followed.
    public static func fileList(of folder: URL, limit: Int = 2500, visit: Int = 60_000, fileManager: FileManager = .default) -> String {
        let root = folder.standardizedFileURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else {
            return "The game's folder couldn't be read."
        }
        var lines: [String] = []
        var files = 0, bytes: Int64 = 0, seen = 0, left = 0
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let url as URL in walker {
            seen += 1
            if seen > visit { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            // The walk never goes through a link; the link itself is left out too.
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true { continue }
            // The Finder's own files say nothing about the game.
            if url.lastPathComponent == ".DS_Store" { continue }
            let size = Int64(values.fileSize ?? 0)
            files += 1
            bytes += size
            let path = url.standardizedFileURL.path
            let relative = path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
            let depth = relative.split(separator: "/").count
            guard depth <= 2 || alwaysListed.contains(url.pathExtension.lowercased()) else { continue }
            if lines.count < limit { lines.append("\(relative)\t\(size)") } else { left += 1 }
        }
        lines.sort()
        var out = "\(files) files, \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        if seen > visit { out += " (the folder is larger: the first \(visit) entries were looked at)" }
        out += ". Every file in the top two levels; below that programs, libraries, settings, logs and crash files. Name and size in bytes.\n```\n"
        out += lines.joined(separator: "\n")
        if left > 0 { out += "\n… and \(left) more" }
        return LogRedactor.redact(out + "\n```")
    }

    /// The end of the log and crash-report text files the game wrote in its own folder lately, and the names of its
    /// crash dumps (their contents stay on the Mac).
    public static func ownFiles(in folder: URL, since: Date? = nil, textFiles: Int = 4, lines keep: Int = 200,
                                fileManager: FileManager = .default) -> String? {
        let root = folder.standardizedFileURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return nil }
        var found: [(url: URL, size: Int, modified: Date)] = []
        var seen = 0
        for case let url as URL in walker {
            seen += 1
            if seen > 60_000 { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            // The walk never goes through a link; the link itself is left out too.
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true { continue }
            let type = url.pathExtension.lowercased()
            let name = url.lastPathComponent.lowercased()
            let isLog = type == "log" || (type == "txt" && (name.contains("crash") || name.contains("log") || name.contains("error")))
            guard isLog || dumpTypes.contains(type), let modified = values.contentModificationDate else { continue }
            if let since, modified < since.addingTimeInterval(-3600) { continue }
            found.append((url, values.fileSize ?? 0, modified))
        }
        guard !found.isEmpty else { return nil }
        found.sort { $0.modified > $1.modified }
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        func relative(_ url: URL) -> String {
            let path = url.standardizedFileURL.path
            return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
        }
        let stamp = ISO8601DateFormatter()
        var out = ""
        var texts = 0
        for item in found.prefix(40) {
            let head = "- \(relative(item.url)): \(item.size) bytes, written \(stamp.string(from: item.modified))"
            if dumpTypes.contains(item.url.pathExtension.lowercased()) || texts >= textFiles || item.size > 20_000_000 {
                out += head + "\n"
                continue
            }
            texts += 1
            out += head + ", last \(keep) lines:\n```\n\(tail(of: item.url, lines: keep))\n```\n"
        }
        return LogRedactor.redact(out)
    }

    /// The last lines of a text file, read from its end so a very large log costs little.
    static func tail(of url: URL, lines keep: Int, bytes: Int = 200_000) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "(couldn't be read)" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        let data = (try? handle.readToEnd()) ?? Data()
        // Windows games write UTF-16 logs as well.
        let text: String
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16) ?? String(decoding: data, as: UTF8.self)
        } else {
            text = String(decoding: data, as: UTF8.self)
        }
        return text.split(whereSeparator: \.isNewline).suffix(keep).joined(separator: "\n")
    }

    // MARK: Alloy's own logs of the game

    /// The game's most recent run logs from Alloy's Logs folder, newest first. A log longer than `bytesEach` keeps
    /// its start (how the game was started, the engine's first lines) and its end.
    public static func recentLogs(in logsDirectory: URL, gameName: String, files: Int = 3, bytesEach: Int = 380_000,
                                  fileManager: FileManager = .default) -> [(name: String, text: String)] {
        let prefix = PrefixManager.slug(gameName) + "-"
        let all = (try? fileManager.contentsOfDirectory(at: logsDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let mine = all.filter { $0.pathExtension == "log" && $0.lastPathComponent.hasPrefix(prefix) && isRunLog($0.lastPathComponent, prefix: prefix) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        return mine.prefix(files).map { url in
            let data = (try? Data(contentsOf: url, options: .alwaysMapped)) ?? Data()
            var text = String(decoding: data, as: UTF8.self)
            if data.count > bytesEach {
                let head = min(bytesEach / 8, 40_000)
                text = String(decoding: data.prefix(head), as: UTF8.self)
                    + "\n[… the middle of this log is left out …]\n"
                    + String(decoding: data.suffix(bytesEach - head), as: UTF8.self)
            }
            return (url.lastPathComponent, LogRedactor.redact(text))
        }
    }

    /// `<slug>-20261217-160916.log`: the date and time follow the name directly, so "half-life" doesn't take
    /// "half-life-2"'s logs.
    static func isRunLog(_ file: String, prefix: String) -> Bool {
        let rest = file.dropFirst(prefix.count).dropLast(4)   // ".log"
        let parts = rest.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].count == 8 && parts[1].count == 6 && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    // MARK: The environment's Windows settings

    /// The sections of the environment's registry that Wine and Alloy keep their own settings in
    /// (`Software\Wine\…`: library overrides, the Mac driver, Direct3D, per-program settings).
    public static func wineSettings(inPrefix prefix: URL, limit: Int = 40_000) -> String? {
        guard let data = try? Data(contentsOf: prefix.appendingPathComponent("user.reg"), options: .alwaysMapped) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        var out: [String] = []
        var keeping = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("[") {
                keeping = line.hasPrefix(#"[Software\\Wine\\"#) || line.hasPrefix(#"[Software\\Wine]"#)
            }
            if keeping { out.append(String(line)) }
        }
        let joined = out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }
        return LogRedactor.redact(String(joined.prefix(limit)))
    }

    // MARK: Putting it together

    /// The sections an advanced report adds, by heading. `display` and `appSettings` come from the app.
    public static func sections(game: Game, prefix: WinePrefix?, logsDirectory: URL, appSettings: AppSettings, display: String?,
                                checkedRun: Bool, fileManager: FileManager = .default) -> [(title: String, text: String)] {
        var out: [(String, String)] = []
        out.append(("Advanced diagnostics", "This report was sent with “\(title)” on."
            + (checkedRun ? " It follows a checked test run: Apple's graphics checks and extra error logging were on." : "")))
        var mac = "- Memory: \(ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory))\n"
        if let display { mac += "- Display: \(display)\n" }
        out.append(("Mac, more", mac))
        let encoder = JSONEncoder.sorted
        if let data = try? encoder.encode(game), let json = String(data: data, encoding: .utf8) {
            out.append(("Every setting of the game", "```json\n\(LogRedactor.redact(json))\n```"))
        }
        if let data = try? encoder.encode(appSettings), let json = String(data: data, encoding: .utf8) {
            out.append(("Alloy's settings", "```json\n\(LogRedactor.redact(json))\n```"))
        }
        if let prefix, let wine = wineSettings(inPrefix: prefix.path) {
            out.append(("The environment's Windows settings (Software\\Wine)", "```\n\(wine)\n```"))
        }
        // A store's own entry (Steam itself) has no game folder of its own to list.
        if GameStore.store(for: game) == nil {
            out.append(("Files in the game's folder", fileList(of: game.folder, fileManager: fileManager)))
            if let own = ownFiles(in: game.folder, since: game.lastPlayed, fileManager: fileManager) {
                out.append(("Log and crash files the game wrote in its folder", own))
            }
        }
        for log in recentLogs(in: logsDirectory, gameName: game.name, fileManager: fileManager) {
            out.append(("Complete log: \(log.name)", "```\n\(log.text)\n```"))
        }
        return out
    }
}

/// What people who used Alloy before this update see once, the first time it opens: thanks for staying with Alloy, how
/// to see whether their own report was fixed (the notice board), and an invitation to move games back to Alloy's engine.
public enum TestersThanks {
    /// The update this belongs to; `AppSettings.thankedForVersion` holds it once the person has seen it. A new value
    /// shows it once more to everyone who used Alloy before, including those who saw the 3.0.2 one.
    public static let version = "3.1"
    public static let noticeBoard = URL(string: "https://flake.co.in/#notices")!

    public static let title = "Thank you for staying with Alloy"
    public static let paragraphs = [
        "You stuck with Alloy through a bumpy start, and I'm really grateful. Your reports and diagnostics shaped this whole update: Alloy 3.1 fixes a long list of crashes, black screens, store problems and games that wouldn't start.",
        "If you sent a report or diagnostics from Alloy, look for your game on the Alloy notice board. It lists what each report led to and whether it's fixed now.",
    ]
    public static let signature = "Flake"
    public static let noticeBoardButton = "Check the Notice Board"

    public static let trialTitle = "Will you switch back to Alloy's engine?"
    public static let noTrialTitle = "Your games are on Alloy's engine"
    /// Above the games: the one thing to take away.
    public static let performanceTitle = "For maximum performance, use Alloy's engine"
    public static let performanceText = "It's Alloy's own engine, and every fix lands there first."
    public static let trialText = "Many of the problems that made people move a game to another engine are fixed in 3.1. Tick the games you'd like to switch back, and tell me how it goes. You can change a game back on its page at any time."
    public static let noTrialText = "Many problems are fixed in Alloy's engine in 3.1, and all your games are already on it. Just play, and please tell me how it goes."
    public static let onAlloyEngine = "On Alloy's engine"
    public static let reportText = "After you play, answer “Did the game work well?”. That answer is what reaches me."

    public static func switchButton(_ count: Int) -> String {
        count == 1 ? "Try Alloy's Engine for 1 Game" : "Try Alloy's Engine for \(count) Games"
    }
    public static let keepButton = "Keep My Games as They Are"
    public static let closeButton = "Continue"

    /// Whether to show it: to someone who used Alloy before, once for this update.
    public static func isDue(thankedFor: String?, usedAlloyBefore: Bool) -> Bool {
        usedAlloyBefore && thankedFor != version
    }

    /// On a game's page while a game is on Alloy's engine again at the person's wish.
    public static func trialNote(previous: String) -> String {
        "You're trying Alloy's engine again for this game. Thank you. After you play, tell me how it went with “Did the game work well?”. \(previous) is one click away."
    }
}
