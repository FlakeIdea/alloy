import Foundation

/// Reading done off the calling thread, for a caller that must not be held up by it: the app's start, which reads the
/// games' folders. Reading a folder on an external drive (or in Downloads, Documents or on the Desktop) can make
/// macOS ask the person a question first, and the read doesn't come back until that is answered. The caller waits a
/// moment only: on an ordinary start the result is there within that and is used at once, exactly as if it had been
/// read in place; otherwise the caller goes on (the window opens) and is handed the result when it arrives.
public final class BackgroundRead<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var later: ((Value) -> Void)?
    private let done = DispatchSemaphore(value: 0)

    /// Starts `work` on a background queue at once.
    public init(_ work: @escaping () -> Value) {
        DispatchQueue.global(qos: .userInitiated).async {
            let value = work()
            let later = self.lock.withLock { () -> ((Value) -> Void)? in
                self.value = value
                defer { self.later = nil }
                return self.later
            }
            self.done.signal()
            later?(value)
        }
    }

    /// The result, if it is ready within `seconds`. Otherwise nil, and `later` is called with it once, when it is
    /// ready, on the background queue. Call this once.
    public func value(within seconds: TimeInterval, orLater later: @escaping (Value) -> Void) -> Value? {
        _ = done.wait(timeout: .now() + seconds)
        return lock.withLock {
            if let value { return value }
            self.later = later
            return nil
        }
    }
}
