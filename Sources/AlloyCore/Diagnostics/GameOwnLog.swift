import Foundation

/// The log a game engine writes itself, which is where most in-game errors end up: Wine's output only shows what
/// reaches Windows. Unity writes `Player.log` under AppData\LocalLow\<company>\<product>, named in the game's
/// `<exe>_Data/app.info`. Unreal writes `<Project>.log` under `Saved/Logs`, in AppData\Local\<Project> or beside the game.
public enum GameOwnLog {
    public struct Found: Equatable, Sendable {
        public let kind: String
        public let url: URL
        public let modified: Date
        /// The end of the file, redacted.
        public let lines: [String]
    }

    /// The game's own log if there is one, written in the last `within` seconds (a log from months ago would mislead)
    /// and, when `since` is given (the game's last start), not before it.
    ///
    /// A log found only by looking through the whole environment (a game a store started: its program is the store's)
    /// must name `gameName` in its folder or its first 64 KB, so another game's log from the same environment is never
    /// passed off as this one's (17 Dec: The Last of Us Part I's report carried Assetto Corsa Competizione's log, both
    /// played from one Steam environment the same evening).
    public static func find(executable: URL, prefix: URL?, since: Date? = nil, gameName: String? = nil, now: Date = Date(),
                            within: TimeInterval = 7 * 86_400, tailLines: Int = 150) -> Found? {
        let candidates = (unityLogs(executable: executable, prefix: prefix).map { ("Unity Player.log", $0) }
            + unrealLogs(executable: executable, prefix: prefix).map { ("Unreal Engine log", $0) })
            .filter { _, url in
                guard let gameName, let users = prefix?.appendingPathComponent("drive_c/users").standardizedFileURL.path,
                      url.standardizedFileURL.path.hasPrefix(users + "/") else { return true }
                return mentions(gameName, url: url)
            }
        let fm = FileManager.default
        let dated = candidates.compactMap { kind, url -> (String, URL, Date)? in
            guard let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  now.timeIntervalSince(date) < within,
                  since.map({ date >= $0.addingTimeInterval(-60) }) ?? true else { return nil }
            return (kind, url, date)
        }
        // Unreal's crash reporter writes its own log after the game's (Silent Hill 2, Gothic): the game's log says why.
        func ownLog(_ url: URL) -> Bool { !url.lastPathComponent.lowercased().hasPrefix("crashreportclient") }
        guard let (kind, url, date) = dated.max(by: { (ownLog($0.1) ? 1 : 0, $0.2) < (ownLog($1.1) ? 1 : 0, $1.2) })
        else { return nil }
        return Found(kind: kind, url: url, modified: date, lines: tail(of: url, lines: tailLines))
    }

    /// Letters and digits only, lowercased: "The Last of Us™ Part I" → "thelastofuspart1"-like keys that survive
    /// punctuation, trademark signs and spacing differences.
    static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init))
    }

    /// True when the log's folder path or its first 64 KB names the game.
    static func mentions(_ gameName: String, url: URL) -> Bool {
        let name = key(gameName)
        guard name.count >= 3 else { return true }
        if key(url.deletingLastPathComponent().path).contains(name) { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 65_536)) ?? Data()
        return key(String(decoding: head, as: UTF8.self)).contains(name)
    }

    /// Windows user folders in the environment (not Public).
    static func userFolders(_ prefix: URL?) -> [URL] {
        guard let users = prefix?.appendingPathComponent("drive_c/users", isDirectory: true),
              let names = try? FileManager.default.contentsOfDirectory(atPath: users.path) else { return [] }
        return names.filter { $0 != "Public" && !$0.hasPrefix(".") }.map { users.appendingPathComponent($0, isDirectory: true) }
    }

    static func unityLogs(executable: URL, prefix: URL?) -> [URL] {
        let data = executable.deletingLastPathComponent()
            .appendingPathComponent(executable.deletingPathExtension().lastPathComponent + "_Data", isDirectory: true)
        guard let info = try? String(contentsOf: data.appendingPathComponent("app.info"), encoding: .utf8) else {
            // A game started through a store (its program is the store's): any Unity game's log in the environment,
            // two folders down, so `find` picks the one written since this game started.
            return userFolders(prefix).flatMap { user -> [URL] in
                let low = user.appendingPathComponent("AppData/LocalLow", isDirectory: true)
                return subfolders(low).flatMap(subfolders).map { $0.appendingPathComponent("Player.log") }
            }
        }
        let parts = info.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty,
              !parts[0].contains(".."), !parts[1].contains("..") else { return [] }
        return userFolders(prefix).flatMap { user in
            ["Player.log", "output_log.txt"].map {
                user.appendingPathComponent("AppData/LocalLow").appendingPathComponent(parts[0])
                    .appendingPathComponent(parts[1]).appendingPathComponent($0)
            }
        }
    }

    static func subfolders(_ url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.map { url.appendingPathComponent($0, isDirectory: true) }
    }

    static func unrealLogs(executable: URL, prefix: URL?) -> [URL] {
        let fm = FileManager.default
        var folders: [URL] = []
        // Beside the game: <Game>/<Project>/Saved/Logs, with the program in <Project>/Binaries/Win64 or at the top.
        var dir = executable.deletingLastPathComponent()
        for _ in 0..<4 {
            folders.append(dir.appendingPathComponent("Saved/Logs", isDirectory: true))
            dir = dir.deletingLastPathComponent()
        }
        // AppData\Local\<Project>\Saved\Logs: only folders that have Saved/Logs, without walking anything deeper.
        for user in userFolders(prefix) {
            let local = user.appendingPathComponent("AppData/Local", isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: local.path)) ?? [] where !name.hasPrefix(".") {
                folders.append(local.appendingPathComponent(name).appendingPathComponent("Saved/Logs", isDirectory: true))
            }
        }
        return folders.flatMap { folder in
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasSuffix(".log") && !$0.contains("-backup-") }
                .map { folder.appendingPathComponent($0) }
        }
    }

    /// The last `lines` lines, reading at most the last 256 KB.
    static func tail(of url: URL, lines: Int) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > 262_144 ? size - 262_144 : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        var all = text.split(whereSeparator: \.isNewline).map(String.init)
        if start > 0, !all.isEmpty { all.removeFirst() }   // probably cut in the middle
        return all.suffix(lines).map { LogRedactor.redact($0) }
    }
}
