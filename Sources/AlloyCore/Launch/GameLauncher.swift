import Foundation

public struct LogLine: Identifiable, Equatable, Sendable {
    public enum Stream: String, Sendable { case stdout, stderr, alloy }
    public let id: Int
    public let date: Date
    public let stream: Stream
    public let text: String

    public init(id: Int, date: Date, stream: Stream, text: String) {
        self.id = id
        self.date = date
        self.stream = stream
        self.text = text
    }
}

public enum LaunchState: Equatable, Sendable {
    case idle
    case running(pid: Int32)
    case exited(code: Int32)
    case terminatedBySignal(Int32)
    case failed(String)
    /// The game closed after its starter had already exited with code 0. Wine doesn't pass on the exit code of a
    /// program started that way, so how the game itself ended isn't known from the code: the log says (a crash shows
    /// there). Before, the starter's "code 0" was shown as the game's: "Exited normally" for a game that crashed.
    case closed

    public var isRunning: Bool { if case .running = self { return true }; return false }

    public var summary: String {
        switch self {
        case .idle: return "Not running"
        case .running(let pid): return pid > 0 ? "Running (pid \(pid))" : "Starting"
        case .exited(let code): return code == 0 ? "Exited normally (code 0)" : "Exited with code \(code)"
        case .terminatedBySignal(let s): return "Stopped (signal \(s))"
        case .failed(let message): return "Failed to start: \(message)"
        case .closed: return "Closed"
        }
    }
}

/// One run of one command. Captures stdout/stderr line by line, redacted, into memory and a log file.
public final class LaunchSession: @unchecked Sendable {
    public let command: LaunchCommand
    public let logFile: URL?
    /// (Set after the program has started, by the watchers, while the reader threads call them: kept under the lock.)
    public var onLine: (@Sendable (LogLine) -> Void)? {
        get { lock.withLock { _onLine } }
        set { lock.withLock { _onLine = newValue } }
    }
    public var onStateChange: (@Sendable (LaunchState) -> Void)?
    /// Takes a line of the program's output for itself, before it is logged: true keeps it out of the log
    /// (`PerformanceRecord` reads the Metal HUD's frame lines this way).
    public var divert: (@Sendable (String) -> Bool)? {
        get { lock.withLock { _divert } }
        set { lock.withLock { _divert = newValue } }
    }

    private let lock = NSLock()
    private var _onLine: (@Sendable (LogLine) -> Void)?
    private var _divert: (@Sendable (String) -> Bool)?
    private var _lines: [LogLine] = []
    private var _state: LaunchState = .idle
    private var nextID = 0
    private var _launcherExited = false
    private var _letGo = false
    private var partial: [LogLine.Stream: String] = [:]
    private let process = Process()
    /// Guarded by `logLock`. Wine's helper processes inherit the pipes and can keep writing after the launcher
    /// exits, so the file stays open until both pipes reach EOF, and every write checks it is still open.
    private var logHandle: FileHandle?
    private let logLock = NSLock()
    private let exitGroup = DispatchGroup()
    private let readers = DispatchGroup()
    /// The two readers and the exit handler; the log file closes when all three are done.
    private let logWriters = DispatchGroup()
    private let maxLines = 20_000
    /// When the session started. Log file lines carry the seconds since then, so a slow start shows where the time went.
    private let started = Date()

    /// "4 s", "2 min 5 s", "1 h 3 min".
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min \(s % 60) s" }
        return "\(s / 3600) h \(s % 3600 / 60) min"
    }

    public init(command: LaunchCommand, logFile: URL?) {
        self.command = command
        self.logFile = logFile
    }

    public var lines: [LogLine] { lock.withLock { _lines } }
    public var state: LaunchState { lock.withLock { _state } }
    public var fullLog: String { lines.map(\.text).joined(separator: "\n") }

    /// Starts the process directly via `Process`, with no shell, so arguments cannot be reinterpreted.
    public func start() throws {
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.workingDirectory
        var env = ProcessInfo.processInfo.environment.filter { key, _ in
            !EnvironmentValidator.blockedPrefixes.contains { key.hasPrefix($0) }
        }
        env.merge(command.environment) { _, new in new }
        process.environment = env

        if let logFile {
            try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: logFile.path, contents: nil)
            logHandle = try? FileHandle(forWritingTo: logFile)
        }
        // The parent's copies of the ends the process writes to: closed once it runs, so only it holds them.
        let closeChildEnds: () -> Void
        let files = command.outputToFiles ? try? OutputFiles() : nil
        if let files {
            process.standardOutput = files.outWriter
            process.standardError = files.errWriter
            process.standardInput = files.lifeReader
            tail(files.outReader, stream: .stdout, files: files)
            tail(files.errReader, stream: .stderr, files: files)
            files.removeWhenRead()
            closeChildEnds = files.closeChildEnds
        } else {
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            attach(out.fileHandleForReading, stream: .stdout)
            attach(err.fileHandleForReading, stream: .stderr)
            closeChildEnds = {
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
            }
        }

        exitGroup.enter()
        logWriters.enter()
        logWriters.notify(queue: .global()) { [weak self] in self?.closeLog() }
        process.terminationHandler = { [weak self] p in
            guard let self else { return }
            let state: LaunchState = p.terminationReason == .uncaughtSignal
                ? .terminatedBySignal(p.terminationStatus) : .exited(code: p.terminationStatus)
            self.lock.withLock { self._launcherExited = true }
            // Let the readers finish what is buffered. Processes that inherited the pipes keep them open: for a game
            // that is the game itself, so the session runs on until they exit; for anything else, Wine's helpers.
            if self.readers.wait(timeout: .now() + 2) == .timedOut && self.command.waitsForChildProcesses {
                self.append(.alloy, "[Alloy] Launcher exited (\(state.summary.lowercased())); the game is still running")
                // The starter's "code 0" says nothing about the game it started: not reported as the game's. Nor does
                // Steam's code 42: it restarted itself as a new copy (usually after its update), and what closed later
                // was that copy. Reported as Steam's, it showed "Exited with code 42" after a normal first start (490).
                let steamRestarted = state == .exited(code: SteamExit.restartCode)
                    && self.command.arguments.first.flatMap(WindowsProcesses.programName) == "steam.exe"
                let final: LaunchState = state == .exited(code: 0) || steamRestarted ? .closed : state
                self.readers.notify(queue: .global()) {
                    if steamRestarted {
                        self.append(.alloy, "[Alloy] Steam closed. It had restarted itself earlier (code 42, usually to finish an update), and Alloy followed the new copy until it closed.")
                    } else if final == .closed {
                        self.append(.alloy, "[Alloy] The game closed. Its starter had exited earlier, so the game's own exit code isn't known.")
                    }
                    self.finish(final)
                }
            } else {
                self.finish(state)
            }
        }

        append(.alloy, "[Alloy] Starting \(command.executable.lastPathComponent) \(ArgumentParser.join(command.arguments))")
        for text in command.notes { append(.alloy, "[Alloy] \(text)") }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            // Lets the reader threads see EOF instead of blocking forever; the log closes once they have.
            closeChildEnds()
            files?.end()
            exitGroup.leave()
            let state = LaunchState.failed(error.localizedDescription)
            append(.alloy, "[Alloy] \(state.summary)")
            setState(state)
            logWriters.leave()
            throw AlloyError.launchFailed(error.localizedDescription)
        }
        setState(.running(pid: process.processIdentifier))
        if let files {
            closeChildEnds()
            files.watchForEnd()
        }
    }

    /// Adds an Alloy line to the session's log.
    public func note(_ text: String) { append(.alloy, "[Alloy] \(text)") }

    /// The launcher process has exited; Windows processes it started may still be running.
    public var launcherHasExited: Bool { lock.withLock { _launcherExited } }

    /// No longer the game's run, though its process goes on (Steam, opened for a game that has since closed): nothing
    /// is recorded for the game from it any more.
    public var isLetGo: Bool { lock.withLock { _letGo } }
    public func letGo() { lock.withLock { _letGo = true } }

    /// Sends SIGTERM, then SIGKILL after `grace` seconds if the process is still alive. Returns false when the
    /// launcher had already exited: what still runs is in the Wine environment (end it with `wineserver -k`).
    @discardableResult
    public func stop(grace: TimeInterval = 3) -> Bool {
        guard process.isRunning else { return false }
        append(.alloy, "[Alloy] Stop requested")
        let pid = process.processIdentifier
        // Read before the starter is told to stop: once it has gone, what it started no longer hangs under it.
        let family = WineProcesses.gameFamily(of: pid, command: command)
        process.terminate()
        for member in family { kill(member, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [weak self] in
            if self?.process.isRunning == true { kill(pid, SIGKILL) }
            for member in family where kill(member, 0) == 0 { kill(member, SIGKILL) }
        }
        return true
    }

    @discardableResult
    public func waitUntilExit(timeout: TimeInterval? = nil) -> LaunchState {
        if let timeout { _ = exitGroup.wait(timeout: .now() + timeout) } else { exitGroup.wait() }
        return state
    }

    public func waitForExit() async -> LaunchState {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async { cont.resume(returning: self.waitUntilExit()) }
        }
    }

    // MARK: Internals

    /// One reader thread per pipe, using read(2): it returns whatever has arrived. `read(upToCount:)` waits for the
    /// full count or EOF, which held a quiet program's lines (a frozen game's last ones) until it exited, and
    /// `availableData` raises an Objective-C exception (and aborts the process) if the handle is closed underneath it.
    private func attach(_ handle: FileHandle, stream: LogLine.Stream) {
        readers.enter()
        logWriters.enter()
        let group = logWriters
        Thread.detachNewThread { [weak self] in
            defer { self?.readers.leave(); group.leave() }
            let fd = handle.fileDescriptor
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if count > 0 {
                    self?.ingest(Data(buffer[..<count]), stream: stream)
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            withExtendedLifetime(handle) {}
        }
    }

    /// Reads a file the process writes its output to, as it grows, until every process holding the session's input
    /// pipe has exited and what they wrote has been read.
    private func tail(_ handle: FileHandle, stream: LogLine.Stream, files: OutputFiles) {
        readers.enter()
        logWriters.enter()
        files.tails.enter()
        let group = logWriters
        Thread.detachNewThread { [weak self] in
            defer { self?.readers.leave(); group.leave(); files.tails.leave() }
            let fd = handle.fileDescriptor
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            var readAfterEnd = false
            while true {
                let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if count > 0 {
                    self?.ingest(Data(buffer[..<count]), stream: stream)
                    readAfterEnd = false
                } else if count < 0 && errno == EINTR {
                    continue
                } else if count < 0 {
                    break
                } else if files.ended {
                    // One more read after the end was seen, for anything written just before it.
                    if readAfterEnd { break }
                    readAfterEnd = true
                } else {
                    usleep(50_000)
                }
            }
            withExtendedLifetime(handle) {}
        }
    }

    private func finish(_ state: LaunchState) {
        flushPartial(.stdout)
        flushPartial(.stderr)
        append(.alloy, "[Alloy] Ran for \(Self.duration(Date().timeIntervalSince(started)))")
        append(.alloy, "[Alloy] \(state.summary)")
        setState(state)
        exitGroup.leave()
        logWriters.leave()
    }

    private func flushPartial(_ stream: LogLine.Stream) {
        let leftover: String? = lock.withLock { partial.removeValue(forKey: stream) }
        if let leftover, !leftover.isEmpty { append(stream, leftover) }
    }

    private func ingest(_ data: Data, stream: LogLine.Stream) {
        let text = String(decoding: data, as: UTF8.self)
        let complete: [String] = lock.withLock {
            let combined = (partial[stream] ?? "") + text
            var parts = combined.components(separatedBy: "\n")
            partial[stream] = parts.removeLast()
            return parts
        }
        for line in complete { append(stream, line) }
    }

    private func append(_ stream: LogLine.Stream, _ raw: String) {
        if stream != .alloy, let divert, divert(raw) { return }
        let text = LogRedactor.redact(raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
        let line: LogLine = lock.withLock {
            let line = LogLine(id: nextID, date: Date(), stream: stream, text: text)
            nextID += 1
            _lines.append(line)
            if _lines.count > maxLines { _lines.removeFirst(_lines.count - maxLines) }
            return line
        }
        writeLog(String(format: "[%7.2fs] ", line.date.timeIntervalSince(started)) + text + "\n")
        onLine?(line)
    }

    /// The throwing `write(contentsOf:)`: the older `write(_:)` raises an Objective-C exception (and aborts the app)
    /// on a closed handle or a full disk.
    private func writeLog(_ text: String) {
        logLock.withLock { try? logHandle?.write(contentsOf: Data(text.utf8)) }
    }

    private func closeLog() {
        logLock.withLock {
            try? logHandle?.close()
            logHandle = nil
        }
    }

    private func setState(_ state: LaunchState) {
        lock.withLock { _state = state }
        onStateChange?(state)
    }
}

/// Output files and the input pipe of a session with `LaunchCommand.outputToFiles`. Every process of the game
/// inherits the pipe's read end as its standard input; when the last one exits, the write end Alloy keeps reports
/// EOF, which is how the session knows the game has ended without a pipe on its output. The files are deleted once
/// both have been read to the end.
private final class OutputFiles: @unchecked Sendable {
    let folder: URL
    let outWriter: FileHandle, errWriter: FileHandle
    let outReader: FileHandle, errReader: FileHandle
    let lifeReader: FileHandle, lifeWriter: FileHandle
    let tails = DispatchGroup()
    private let lock = NSLock()
    private var _ended = false

    var ended: Bool { lock.withLock { _ended } }

    init() throws {
        let fm = FileManager.default
        folder = fm.temporaryDirectory.appendingPathComponent("alloy-output-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("stdout.log"), err = folder.appendingPathComponent("stderr.log")
        fm.createFile(atPath: out.path, contents: nil)
        fm.createFile(atPath: err.path, contents: nil)
        outWriter = try FileHandle(forWritingTo: out)
        errWriter = try FileHandle(forWritingTo: err)
        outReader = try FileHandle(forReadingFrom: out)
        errReader = try FileHandle(forReadingFrom: err)
        let pipe = Pipe()
        lifeReader = pipe.fileHandleForReading
        lifeWriter = pipe.fileHandleForWriting
    }

    /// Closes the files and deletes them once both readers have finished. Call after they have started.
    func removeWhenRead() {
        let folder = self.folder, readers = [outReader, errReader]
        tails.notify(queue: .global()) {
            for handle in readers { try? handle.close() }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    func closeChildEnds() {
        try? outWriter.close()
        try? errWriter.close()
        try? lifeReader.close()
    }

    /// Waits on its own thread until no process holds the input pipe's read end any more.
    func watchForEnd() {
        let fd = lifeWriter.fileDescriptor
        Thread.detachNewThread { [self] in
            let queue = kqueue()
            if queue >= 0 {
                var change = kevent(ident: UInt(fd), filter: Int16(EVFILT_WRITE), flags: UInt16(EV_ADD | EV_CLEAR),
                                    fflags: 0, data: 0, udata: nil)
                if kevent(queue, &change, 1, nil, 0, nil) == 0 {
                    var event = kevent()
                    while true {
                        let n = kevent(queue, nil, 0, &event, 1, nil)
                        if n < 0 && errno == EINTR { continue }
                        if n <= 0 || event.flags & UInt16(EV_EOF) != 0 { break }
                    }
                }
                close(queue)
            }
            end()
        }
    }

    func end() {
        lock.withLock { _ended = true }
        try? lifeWriter.close()
    }
}

/// Builds sessions with a per-run log file and tracks one running session per game.
public final class GameLauncher: @unchecked Sendable {
    public let logsDirectory: URL
    private let lock = NSLock()
    private var sessions: [UUID: LaunchSession] = [:]

    public init(logsDirectory: URL) {
        self.logsDirectory = logsDirectory
    }

    public func session(for gameID: UUID) -> LaunchSession? { lock.withLock { sessions[gameID] } }

    /// `onLine` is set before the process starts, so it sees every line.
    public func launch(gameID: UUID, gameName: String, command: LaunchCommand,
                       onLine: (@Sendable (LogLine) -> Void)? = nil) throws -> LaunchSession {
        if let existing = session(for: gameID), existing.state.isRunning { throw AlloyError.alreadyRunning }
        let session = LaunchSession(command: command, logFile: logFileURL(name: gameName))
        session.onLine = onLine
        lock.withLock { sessions[gameID] = session }
        // Links Wine left behind for a runtime folder that has since moved would stop it from starting.
        let dead = WineTemporaryFiles.removeDeadLinks()
        if dead > 0 { session.note("Removed \(dead) out-of-date Wine link\(dead == 1 ? "" : "s") from the temporary folder") }
        try session.start()
        return session
    }

    /// Forgets the game's session while its process goes on: Steam, opened for a game that has since closed, stays open
    /// as Steam's own (`GameBehindSteam`), and the game can be started again.
    public func release(gameID: UUID, session: LaunchSession) {
        session.letGo()
        lock.withLock { if sessions[gameID] === session { sessions[gameID] = nil } }
    }

    /// False when the game's launcher had already exited (see `LaunchSession.stop`).
    @discardableResult
    public func stop(gameID: UUID) -> Bool { session(for: gameID)?.stop() ?? false }

    public func logFileURL(name: String, date: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return logsDirectory.appendingPathComponent("\(PrefixManager.slug(name))-\(formatter.string(from: date)).log")
    }
}
