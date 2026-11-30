import Foundation

/// A game asking for DirectX 12 on a graphics path that doesn't have it, seen in its log while it runs.
///
/// Wine's `d3d12.dll` starts every `D3D12CreateDevice` by asking the DXGI adapter for `IWineDXGIAdapter`
/// (`include/wine/winedxgi.idl`, uuid 17399d75-964e-4c03-99f8-9d4fd196dd62). DXMT's DXGI hasn't got it, says
/// "DXGIAdapter: Unknown interface query 17399d75-…", and the device fails (E_NOINTERFACE). Most games then show their
/// own "DirectX 12 is not supported" box, which never reaches the log, so the game looks as if it's running.
/// Measured with a test program calling `D3D12CreateDevice` in Alloy's DXMT engine, and in Hogwarts Legacy's log.
///
/// A game that only checks for DirectX 12 and then uses DirectX 11 makes a Direct3D 11 device next, which DXMT
/// announces ("Using feature level …"); only a request with no such device after it counts.
public enum DirectX12Request {
    static let wineAdapterInterface = "17399d75-964e-4c03-99f8-9d4fd196dd62"
    /// DXMT's line when a Direct3D 11 (or 10) device is made.
    static let madeD3D11Device = "Using feature level"
    /// How long a game gets, after asking, to fall back to DirectX 11 before Alloy says anything.
    public static let settle: TimeInterval = 15

    /// The line DXMT writes when something asks it for DirectX 12.
    public static func isRequest(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains(wineAdapterInterface) && text.localizedCaseInsensitiveContains("unknown interface")
    }

    static func madeDevice(_ text: String) -> Bool { text.contains(madeD3D11Device) }

    /// Over a whole log: DirectX 12 was asked for and no Direct3D 11 device was made after the last request.
    public static func unmet<S: Sequence>(in lines: S) -> Bool where S.Element: StringProtocol {
        var asked = false
        for line in lines {
            let text = String(line)
            if isRequest(text) { asked = true } else if asked, madeDevice(text) { asked = false }
        }
        return asked
    }

    /// While the game runs: calls `found` once, `settle` seconds after a request that no Direct3D 11 device followed.
    public static func watch(_ session: LaunchSession, settle: TimeInterval = settle,
                             found: @escaping @Sendable () -> Void) {
        let state = State()
        let previous = session.onLine
        session.onLine = { [weak session] line in
            previous?(line)
            guard line.stream != .alloy else { return }
            if isRequest(line.text) {
                guard let ticket = state.asked() else { return }
                DispatchQueue.global().asyncAfter(deadline: .now() + settle) { [weak session] in
                    guard let session, session.state.isRunning, state.stillUnmet(ticket) else { return }
                    session.note("The game asked for DirectX 12, which this graphics path doesn't have, and made no DirectX 11 device instead. Apple's D3DMetal runs DirectX 12 games.")
                    found()
                }
            } else if madeDevice(line.text) {
                state.madeDevice()
            }
        }
    }

    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var request = 0
        private var answered = 0
        private var reported = false

        /// A new request; nil once the game has been reported.
        func asked() -> Int? {
            lock.withLock {
                if reported { return nil }
                request += 1
                return request
            }
        }
        func madeDevice() { lock.withLock { answered = request } }
        /// True (once) when no device followed this request or a later one.
        func stillUnmet(_ ticket: Int) -> Bool {
            lock.withLock {
                guard !reported, answered < ticket, ticket == request else { return false }
                reported = true
                return true
            }
        }
    }
}

extension GraphicsBackendKind {
    /// Paths with Direct3D 12: Apple's D3DMetal, and Wine's vkd3d (through MoltenVK).
    public var runsDirectX12: Bool { self == .d3dMetal || self == .vkd3d }
}
