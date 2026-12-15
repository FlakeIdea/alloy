import Foundation

/// How much of a game's own memory the engine keeps in the Mac's RAM, so macOS doesn't compress or page it out and
/// the game doesn't stall getting it back. What is kept, other apps give up, so it is capped and the engine always
/// leaves a quarter of the Mac's memory unheld. Applies where `VideoMemory` does (DXMT with its own Direct3D 12).
public enum MemoryKeeper {
    /// DXMT's option (megabytes; 0 = off), sent in DXMT_CONFIG.
    public static let configKey = "d3d12.keepMemoryMB"
    public static let title = "Keep game memory ready"

    /// Alloy's pick, in megabytes: three eighths of the Mac's memory. Only the 16 GB figure (6000) is measured
    /// (Hogwarts Legacy, a 13 minute session: slow frames stayed at 6 to 39 a minute instead of climbing to 100).
    public static func automaticMB(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        let gb = Int((physicalMemoryBytes + (1 << 29)) >> 30)
        return gb == 16 ? 6000 : max(gb * 375, 2000)
    }

    /// What the engine is told: nil = Alloy's pick, 0 = off.
    public static func effectiveMB(_ chosen: Int?, physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        chosen ?? automaticMB(physicalMemoryBytes: physicalMemoryBytes)
    }

    public static let help = "Alloy keeps part of the game's memory in your Mac's RAM so macOS doesn't squeeze it or "
        + "move it to disk while you play; getting it back is what causes many of the short freezes in large games. "
        + "Your other open apps get less memory while the game runs, and Alloy always leaves a quarter of the Mac's "
        + "memory alone. Turn it off if other apps become slow while you play. Takes effect the next time the game starts."
}
