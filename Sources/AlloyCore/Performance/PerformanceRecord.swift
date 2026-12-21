import Darwin
import Foundation

/// What happened while a game ran, for a diagnostics report: frame rate, the game's CPU and memory, the Mac's thermal
/// state and Low Power Mode, every few seconds. A problem that builds up during play (fine for 30 seconds, then slow)
/// shows when it started and what changed with it.
///
/// Rows go into the session's log as `[Alloy] Performance …` notes: one every `rowSpacing` seconds, and one at once
/// when something changes sharply. `DiagnosticReport` lists them under "During play". Nothing leaves the Mac unless
/// the person sends a report.
///
/// Frame rate comes from Apple's Metal HUD. With `MTL_HUD_LOG_ENABLED=1` it writes a `metal-HUD:` line to the
/// game's standard error about every 0.8 s while it is shown: the frame number, two totals, then a pair per frame,
/// the time since the previous frame and the GPU time, in milliseconds. While hidden it writes nothing (measured with
/// a Direct3D 11 test program in Alloy's DXMT engine, hidden, shown midway with the HUD's notification, and shown
/// from the start), so FPS is in the record only while the player has metrics showing. The lines are taken out of
/// the log, which would otherwise grow by a few megabytes an hour.
public enum PerformanceRecord {
    public static let marker = "Performance "
    static let hudMarker = "metal-HUD: "
    public static let sampleEvery: TimeInterval = 5
    public static let rowSpacing: TimeInterval = 30
    /// After an hour, a row every 2 minutes, so a long session stays readable.
    static let laterRowSpacing: TimeInterval = 120

    // MARK: Frames from the HUD

    /// Frame times in one `metal-HUD:` line, or nil when it isn't one.
    public static func frames(in text: String) -> [(interval: Double, gpu: Double)]? {
        guard let range = text.range(of: hudMarker) else { return nil }
        let fields = text[range.upperBound...].split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard fields.count >= 5, (fields.count - 3) % 2 == 0, fields.allSatisfy({ $0 != nil }) else { return nil }
        let values = fields.map { $0! }.dropFirst(3)
        return stride(from: values.startIndex, to: values.endIndex, by: 2).compactMap { i in
            let interval = values[i], gpu = values[i + 1]
            // A frame shown after a pause (a load, the game in the background) isn't a frame rate.
            guard interval > 0, interval < 1000 else { return nil }
            return (interval, gpu)
        }
    }

    /// Frames since the last sample.
    final class FrameTally: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var intervals = 0.0
        private var gpu = 0.0
        private var slowest = 0.0

        func add(_ frames: [(interval: Double, gpu: Double)]) {
            lock.withLock {
                for f in frames { count += 1; intervals += f.interval; gpu += f.gpu; slowest = max(slowest, f.interval) }
            }
        }

        /// FPS, average GPU time and the slowest frame (ms) since the last call; nil without frames.
        func take() -> (fps: Double, gpu: Double, slowest: Double)? {
            lock.withLock {
                defer { count = 0; intervals = 0; gpu = 0; slowest = 0 }
                guard count > 0, intervals > 0 else { return nil }
                return (Double(count) * 1000 / intervals, gpu / Double(count), slowest)
            }
        }
    }

    // MARK: Samples

    public struct Sample: Equatable, Sendable {
        public var elapsed: TimeInterval
        public var fps: Double?
        public var gpuMilliseconds: Double?
        public var slowestFrameMilliseconds: Double?
        /// CPU time of the environment's Windows processes per second, in cores (1.5 = one and a half cores busy).
        public var cpuCores: Double?
        public var memoryBytes: UInt64?
        public var thermal: ProcessInfo.ThermalState
        public var lowPowerMode: Bool

        public init(elapsed: TimeInterval, fps: Double? = nil, gpuMilliseconds: Double? = nil, slowestFrameMilliseconds: Double? = nil,
                    cpuCores: Double? = nil, memoryBytes: UInt64? = nil, thermal: ProcessInfo.ThermalState = .nominal,
                    lowPowerMode: Bool = false) {
            self.elapsed = elapsed
            self.fps = fps
            self.gpuMilliseconds = gpuMilliseconds
            self.slowestFrameMilliseconds = slowestFrameMilliseconds
            self.cpuCores = cpuCores
            self.memoryBytes = memoryBytes
            self.thermal = thermal
            self.lowPowerMode = lowPowerMode
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func thermalWord(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "hot, slowed down"
        case .critical: "very hot, slowed down a lot"
        @unknown default: "unknown"
        }
    }

    /// "0:35 · 14 FPS (GPU 6.1 ms, slowest frame 120 ms) · CPU 1.8 cores · memory 3.2 GB · thermal normal · Low Power Mode off"
    public static func row(_ s: Sample, change: String? = nil) -> String {
        var parts = [clock(s.elapsed)]
        if let fps = s.fps {
            var frames = "\(Int(fps.rounded())) FPS"
            if let gpu = s.gpuMilliseconds, let slowest = s.slowestFrameMilliseconds {
                frames += String(format: " (GPU %.1f ms, slowest frame %.0f ms)", gpu, slowest)
            }
            parts.append(frames)
        } else {
            parts.append("FPS not measured (metrics not shown)")
        }
        if let cpu = s.cpuCores { parts.append(String(format: "CPU %.1f cores", cpu)) }
        if let memory = s.memoryBytes { parts.append(String(format: "memory %.1f GB", Double(memory) / 1_073_741_824)) }
        parts.append("thermal \(thermalWord(s.thermal))")
        parts.append("Low Power Mode \(s.lowPowerMode ? "on" : "off")")
        var text = marker + parts.joined(separator: " · ")
        if let change { text += " ← \(change)" }
        return text
    }

    /// What changed sharply since the previous sample, in words, or nil.
    public static func change(from previous: Sample?, to current: Sample) -> String? {
        guard let previous else { return nil }
        var changes: [String] = []
        if let before = previous.fps, let now = current.fps, before >= 20, now < before * 0.7, before - now >= 10 {
            changes.append("FPS fell from \(Int(before.rounded())) to \(Int(now.rounded()))")
        } else if let before = previous.fps, let now = current.fps, now >= 20, before < now * 0.7, now - before >= 10 {
            changes.append("FPS rose from \(Int(before.rounded())) to \(Int(now.rounded()))")
        }
        if previous.thermal != current.thermal {
            changes.append("thermal \(thermalWord(previous.thermal)) → \(thermalWord(current.thermal))")
        }
        if previous.lowPowerMode != current.lowPowerMode {
            changes.append("Low Power Mode turned \(current.lowPowerMode ? "on" : "off")")
        }
        if let before = previous.memoryBytes, let now = current.memoryBytes, now > before + 1_073_741_824 {
            changes.append(String(format: "memory up %.1f GB", Double(now - before) / 1_073_741_824))
        }
        return changes.isEmpty ? nil : changes.joined(separator: ", ")
    }

    /// The rows in a log, without the `[Alloy] ` in front.
    public static func timeline<S: Sequence>(in lines: S) -> [String] where S.Element: StringProtocol {
        let prefix = "[Alloy] " + marker
        return lines.compactMap { line in
            guard let range = line.range(of: prefix) else { return nil }
            return String(line[range.upperBound...])
        }
    }

    // MARK: The game's processes

    /// CPU time and memory of the Windows programs running in one Wine environment (the game, its launcher, and
    /// Wine's own services), found by their `WINEPREFIX`.
    public struct Usage: Equatable, Sendable {
        public var cpuNanoseconds: UInt64
        public var residentBytes: UInt64
    }

    static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(max(info.numer, 1)), UInt64(max(info.denom, 1)))
    }()

    static func usage(of pids: [pid_t]) -> Usage {
        var total = Usage(cpuNanoseconds: 0, residentBytes: 0)
        for pid in pids {
            var info = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size)) == Int32(MemoryLayout<proc_taskinfo>.size) else { continue }
            // Mach time units, which are nanoseconds on Intel and not on Apple silicon.
            total.cpuNanoseconds &+= (info.pti_total_user &+ info.pti_total_system) &* timebase.numer / timebase.denom
            total.residentBytes &+= info.pti_resident_size
        }
        return total
    }

    static func pids(in prefix: URL) -> [pid_t] {
        let wanted = prefix.standardizedFileURL.path
        return WineProcesses.inWineEnvironments().filter { process in
            process.environment["WINEPREFIX"].map { URL(fileURLWithPath: $0).standardizedFileURL.path == wanted } ?? false
        }.map(\.pid)
    }

    // MARK: Recording

    /// Records while `session` runs. `prefix` is the game's Wine environment, for CPU and memory (none without it).
    public static func watch(_ session: LaunchSession, prefix: URL?, every interval: TimeInterval = sampleEvery,
                             rowSpacing spacing: TimeInterval = rowSpacing) {
        let tally = FrameTally()
        let previousDivert = session.divert
        session.divert = { text in
            if previousDivert?(text) == true { return true }
            guard let parsed = frames(in: text) else { return false }
            tally.add(parsed)
            return true
        }
        let recorder = Recorder(prefix: prefix, frames: tally, spacing: spacing)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(500))
        timer.setEventHandler { [weak session] in
            guard let session, session.state.isRunning, !session.isLetGo else { timer.cancel(); return }
            if let row = recorder.tick(conditions: (ProcessInfo.processInfo.thermalState, ProcessInfo.processInfo.isLowPowerModeEnabled)) {
                session.note(row)
            }
        }
        timer.resume()
    }

    final class Recorder: @unchecked Sendable {
        private let prefix: URL?
        private let frames: FrameTally
        private let spacing: TimeInterval
        private let started = Date()
        private var previous: Sample?
        /// The first row comes after `spacing`, once CPU use can be measured; a sharp change writes one sooner.
        private var lastRow: TimeInterval = 0
        private var lastUsage: (usage: Usage, at: Date)?
        private var pids: [pid_t] = []
        private var pidsFound: Date?

        init(prefix: URL?, frames: FrameTally, spacing: TimeInterval) {
            self.prefix = prefix
            self.frames = frames
            self.spacing = spacing
        }

        /// One sample; the row to write, if one is due.
        func tick(conditions: (ProcessInfo.ThermalState, Bool), now: Date = Date()) -> String? {
            var sample = Sample(elapsed: now.timeIntervalSince(started), thermal: conditions.0, lowPowerMode: conditions.1)
            if let f = frames.take() {
                sample.fps = f.fps
                sample.gpuMilliseconds = f.gpu
                sample.slowestFrameMilliseconds = f.slowest
            }
            if let prefix {
                // Listing every process reads each one's environment; the game's set changes rarely.
                if pidsFound.map({ now.timeIntervalSince($0) >= 30 }) ?? true {
                    pids = PerformanceRecord.pids(in: prefix)
                    pidsFound = now
                }
                let usage = PerformanceRecord.usage(of: pids)
                if let last = lastUsage, usage.cpuNanoseconds >= last.usage.cpuNanoseconds, now > last.at {
                    sample.cpuCores = Double(usage.cpuNanoseconds - last.usage.cpuNanoseconds) / 1e9 / now.timeIntervalSince(last.at)
                }
                if usage.residentBytes > 0 { sample.memoryBytes = usage.residentBytes }
                lastUsage = (usage, now)
            }
            return decide(sample)
        }

        func decide(_ sample: Sample) -> String? {
            let change = PerformanceRecord.change(from: previous, to: sample)
            previous = sample
            let gap = sample.elapsed >= 3600 ? laterRowSpacing : spacing
            guard change != nil || sample.elapsed - lastRow >= gap - 0.5 else { return nil }
            lastRow = sample.elapsed
            return row(sample, change: change)
        }
    }
}
