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

    /// DXMT's own Direct3D 12 (Alloy Game Engine DirectX 1–12, the test engine, with patches/dxmt-main/0004) says which way device creation
    /// went: "info:  D3D12CreateDevice: Created a Direct3D 12 device", or "err:   D3D12CreateDevice: Failed to create a
    /// device: 0x…".
    public static let dxmtMadeD3D12Device = "D3D12CreateDevice: Created a Direct3D 12 device"
    public static let dxmtD3D12DeviceFailed = "D3D12CreateDevice: Failed to create a device"

    /// The game made a Direct3D 12 device on Alloy's engine during this run. Being on the engine isn't enough: it runs
    /// DirectX 9 to 11 games too, and those were asked about "DirectX 12" and offered D3DMetal (Ori and the Blind
    /// Forest, a 32-bit DirectX 11 game D3DMetal can't run; Trailmakers).
    ///
    /// Making the device isn't drawing with it either: Unity makes a Direct3D 12 device to see what the Mac offers and
    /// then draws with Direct3D 11 (Timberborn, 17 Dec: both reports said "It ran DirectX 12"). A Direct3D 11 device
    /// made after the last Direct3D 12 one means DirectX 11 is what the game went on with.
    ///
    /// The engine also says when frames go out through its Direct3D 12 ("D3D12 swap chain: 1 frames presented"): that
    /// is drawing with it, whatever else is in the log. In a run through Steam nothing less counts, because Steam's
    /// own browser makes a Direct3D 12 device to see what the Mac offers and its lines share the log: on 17 and 18
    /// December PEAK (DirectX 11), Battlefield V on DirectX 11 and Allumeria (OpenGL) were all reported as "ran
    /// DirectX 12 on Alloy's engine", and the OpenGL game was offered D3DMetal.
    public static func ranOnAlloyEngine(log: String) -> Bool {
        if drewWithDirect3D12(log: log) { return true }
        guard !isSteamRun(log: log), let last = log.range(of: dxmtMadeD3D12Device, options: .backwards) else { return false }
        return !log[last.upperBound...].contains(madeD3D11Device)
    }

    /// The engine's line as frames go out through Direct3D 12.
    public static func drewWithDirect3D12(log: String) -> Bool {
        log.range(of: #"D3D12 swap chain: \d+ frames presented"#, options: .regularExpression) != nil
    }

    /// The run went through Steam's own program, whose browser's lines are in the same log.
    static func isSteamRun(log: String) -> Bool {
        log.contains("steam.exe") || log.contains("steamwebhelper")
    }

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

    /// The same on a given engine: DXMT also runs Direct3D 12 on an engine with DXMT's own d3d12 (`hasDXMTD3D12`).
    public func runsDirectX12(on runtime: WineRuntime?) -> Bool {
        runsDirectX12 || (self == .dxmt && runtime?.hasDXMTD3D12 == true && DirectX12OnAlloy.systemAllows())
    }

    /// The name shown for this graphics path on a given engine. DXMT on an engine with DXMT's own Direct3D 12 is
    /// Alloy Game Engine DirectX 1–12, and is named so wherever a game's graphics path is chosen or shown.
    /// Name and DirectX versions in one line, for lists of graphics paths. The engine with DXMT's own Direct3D 12
    /// carries its versions in its name (1–12 across all its paths), so the line says what this path itself runs.
    public func pathLabel(on runtime: WineRuntime?) -> String {
        self == .dxmt && runtime?.hasDXMTD3D12 == true
            ? "\(displayName(on: runtime)) (\(directXVersions(on: runtime)))"
            : "\(displayName(on: runtime)), \(directXVersions(on: runtime))"
    }

    /// The line for this path in More settings › Graphics backend. Alloy's engine is named with DXMT there, the
    /// open-source project it is built on, so nobody takes Alloy to be without DXMT.
    public func settingsMenuLabel(on runtime: WineRuntime?) -> String {
        guard self == .dxmt else { return pathLabel(on: runtime) }
        return "Alloy Engine DXMT (\(directXVersions(on: runtime)))"
    }

    public func displayName(on runtime: WineRuntime?) -> String {
        if isPlainDXMT(on: runtime) { return "Compatibility mode" }
        return self == .dxmt && runtime?.hasDXMTD3D12 == true ? "Alloy Game Engine DirectX 1–12" : displayName
    }

    /// Compatibility mode (`wined3dOpenGL`) on an engine whose builtin d3d11/dxgi (and d3d12) are DXMT's: DirectX 10
    /// and up are still drawn by DXMT, only Alloy's options are off. WineD3D draws only DirectX 1–9 there.
    public func isPlainDXMT(on runtime: WineRuntime?) -> Bool {
        self == .wined3dOpenGL && runtime?.hasDXMT == true
    }

    /// What a run on this path really draws with, for the run's log line and the "Run this Windows program?" sheet.
    /// Compatibility mode on Alloy's engine said "WineD3D (OpenGL)" while DirectX 10 and up went through the engine.
    public func runLabel(on runtime: WineRuntime?) -> String {
        guard isPlainDXMT(on: runtime) else { return displayName }
        return "Compatibility mode: Alloy's engine, WineD3D for DirectX 1–9"
    }

    /// Compatibility mode on an engine with its own Direct3D 12, on a macOS where that runs (`DirectX12OnAlloy`):
    /// with Compatibility mode off, a DirectX 12 game runs on Alloy's engine, so that is offered before D3DMetal,
    /// which has to be added from Apple's toolkit. On macOS 14 the engine has no DirectX 12, and D3DMetal it is.
    public func compatibilityModeHidesDirectX12(on runtime: WineRuntime?,
                                                system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        isPlainDXMT(on: runtime) && runtime?.hasDXMTD3D12 == true && DirectX12OnAlloy.systemAllows(system)
    }

    /// The DirectX versions this graphics path runs on a given engine.
    public func directXVersions(on runtime: WineRuntime?) -> String {
        if isPlainDXMT(on: runtime) {
            return "Alloy's engine for DirectX 10–11\(runtime?.hasDXMTD3D12 == true ? " and experimental 12" : ""), WineD3D for DirectX 1–9"
        }
        // DirectX 12 on Alloy's engine is still experimental; 10 and 11 are the tested part.
        if self == .dxmt, runtime?.hasDXMTD3D12 == true, !DirectX12OnAlloy.systemAllows() {
            return "DirectX 10–11 (DirectX 12 needs macOS \(DirectX12OnAlloy.minimumMacOS))"
        }
        return self == .dxmt && runtime?.hasDXMTD3D12 == true ? "DirectX 10–11, DirectX 12 experimental" : directXVersions
    }
}
