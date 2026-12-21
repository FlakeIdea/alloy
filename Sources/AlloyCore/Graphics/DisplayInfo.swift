import CoreGraphics

public enum DisplayInfo {
    /// Refresh rate of the main display in Hz (120 on ProMotion MacBook Pros), or 60 when the display reports none,
    /// as some external displays do.
    public static func refreshRate() -> Int {
        guard let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()), mode.refreshRate > 0 else { return 60 }
        return Int(mode.refreshRate.rounded())
    }

    /// The largest pixel size among the active displays, in their current modes (3024×1964 on a 14-inch MacBook Pro
    /// at its default size): the engine never upscales a picture past it. nil when no display reports one.
    public static func largestPixelSize() -> PixelSize? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).compactMap { id -> PixelSize? in
            guard let mode = CGDisplayCopyDisplayMode(id), mode.pixelWidth > 0, mode.pixelHeight > 0 else { return nil }
            return PixelSize(width: mode.pixelWidth, height: mode.pixelHeight)
        }.max { $0.width * $0.height < $1.width * $1.height }
    }

    public struct PixelSize: Sendable, Equatable {
        public var width: Int
        public var height: Int
        public init(width: Int, height: Int) { self.width = width; self.height = height }
    }

    /// Size of the main display in points (the size Wine reports to games) and its pixels per point (2 on Retina).
    public static func pointSizeAndScale() -> (width: Int, height: Int, scale: Int)? {
        guard let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()), mode.width > 0 else { return nil }
        return (mode.width, mode.height, max(1, Int((Double(mode.pixelWidth) / Double(mode.width)).rounded())))
    }
}
