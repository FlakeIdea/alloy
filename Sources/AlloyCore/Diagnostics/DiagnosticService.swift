import Foundation

/// Removes the user's home path and credential-looking values before anything is shown, stored or exported.
public enum LogRedactor {
    public static let homePath = FileManager.default.homeDirectoryForCurrentUser.path
    static let steamIDPattern = try! NSRegularExpression(pattern: #"\b7656119\d{10}\b"#)
    static let secretPattern = try! NSRegularExpression(
        pattern: #"(?i)([A-Za-z0-9_-]{0,40}(?:password|passwd|pwd|token|secret|api[_-]?key|auth[_-]?code|session[_-]?id)[A-Za-z0-9_-]{0,40}"?)(\s*[=:]\s*)("[^"]*"|\S+)"#)
    static let bearerPattern = try! NSRegularExpression(pattern: #"(?i)\b(Bearer)(\s+)(\S+)"#)
    /// Sign-in tokens that stand alone, with no "token=" before them: Epic's ("eg1~…", which its launcher writes into
    /// web addresses such as …/oauth/sessions/kill/eg1~…) and any JSON Web Token ("eyJ….eyJ….sig").
    static let bareTokenPattern = try! NSRegularExpression(
        pattern: #"\beg1~[A-Za-z0-9._~+/=-]+|\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+)?"#)
    /// Values that name a person, an account or a machine: a sign-in or account ID, the machine ID Unreal Engine
    /// writes at start ("LogInit: MachineId=…"), an e-mail address given by name. A graphics card's short
    /// "DeviceId: 0x1234" is not one of these, so an ID must be 12 characters or longer.
    static let identityPattern = try! NSRegularExpression(
        pattern: #"(?i)\b((?:login|machine|device|account|user|epic[_-]?account|hardware|install(?:ation)?)[_-]?id"?)(\s*[=:]\s*"?)([0-9A-Za-z_-]{12,})"#)
    /// The computer's and the Windows user's name where a log labels them ("LogInit: Computer: …", "ComputerName=…",
    /// "-epicusername=…", "DisplayName: …").
    static let namePattern = try! NSRegularExpression(
        pattern: #"(?i)((?:\bLogInit: (?:Computer|User)|\bcomputer[ _-]?name|\bhost[ _-]?name|\bdisplay[ _-]?name|\buser[ _-]?name|-epicusername|\be-?mail)"?)(\s*[=:]\s*)("[^"]*"|[^\s&,;\])]+)"#)
    /// The name of a drive in a Mac path ("/Volumes/Name/…") or in Wine's form of one ("Z:\Volumes\Name\…").
    /// Wine's list of sound devices in the registry: each key is named after a device, which can be a display's or
    /// a headset's hardware id (advanced diagnostics, players' reports).
    static let soundDevicePattern = try! NSRegularExpression(pattern: #"(?i)(winecoreaudio\.drv\\+devices\\+\d+,)[^\]\n]+"#)
    /// Steamworks games print who is signed in: "User running is <display name>" (a player's report).
    static let runningUserPattern = try! NSRegularExpression(pattern: #"(?i)(\buser running is\s+)[^\n]+"#)
    static let volumePattern = try! NSRegularExpression(pattern: #"(?i)((?<![A-Za-z0-9._-])[/\\]+Volumes[/\\]+)[^/\\\n"<>|]+"#)
    static let emailPattern = try! NSRegularExpression(pattern: #"\b(?![A-Za-z0-9._%+-]+@flake\.co\.in\b)[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b"#)

    /// The names this Mac goes by, as a log can carry them: its host name without the domain, and the same cut to
    /// the 15 characters Windows allows (Wine gives programs that one, in capitals). Names under 4 characters are
    /// left out: replacing "mac" everywhere would spoil a log.
    public static let computerNames: [String] = {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return [] }
        return computerNameForms(String(cString: buffer))
    }()
    public static func computerNameForms(_ hostName: String) -> [String] {
        let short = String(hostName.split(separator: ".").first ?? "")
        guard short.count >= 4, short.lowercased() != "localhost" else { return [] }
        let windows = String(short.prefix(15))
        return windows == short ? [short] : [short, windows]
    }

    /// Wine names the Windows user folder after the Mac account (C:\\users\\<name>), so logs inside it carry the name.
    public static func userFolderPattern(_ name: String) -> NSRegularExpression? {
        guard !name.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: #"(?i)(users[/\\]+)"# + NSRegularExpression.escapedPattern(for: name) + #"(?=[/\\]|$)"#)
    }
    public static let accountPattern = userFolderPattern(NSUserName())

    public static func redact(_ text: String, homePath: String = LogRedactor.homePath, account: NSRegularExpression? = LogRedactor.accountPattern,
                              computerNames: [String] = LogRedactor.computerNames) -> String {
        var result = text
        if !homePath.isEmpty, homePath != "/" { result = result.replacingOccurrences(of: homePath, with: "~") }
        if let account {
            result = account.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1<user>")
        }
        // A drive's name is often its owner's ("/Volumes/Sams T7/…"); that the game is on another drive still shows.
        result = volumePattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1<drive>")
        let range = NSRange(result.startIndex..., in: result)
        result = secretPattern.stringByReplacingMatches(in: result, range: range, withTemplate: "$1$2<redacted>")
        result = bearerPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1$2<redacted>")
        result = bareTokenPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "<redacted>")
        result = identityPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1$2<redacted>")
        result = namePattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1$2<redacted>")
        result = soundDevicePattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1<device>")
        result = runningUserPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1<redacted>")
        result = emailPattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "<email>")
        for name in computerNames where name.count >= 4 {
            result = result.replacingOccurrences(of: name, with: "<computer>", options: .caseInsensitive)
        }
        // SteamID64 values identify an account.
        let idRange = NSRange(result.startIndex..., in: result)
        return steamIDPattern.stringByReplacingMatches(in: result, range: idRange, withTemplate: "<steamid>")
    }
}

public extension DiagnosticFinding {
    /// As shown next to `count` fixes: with none, a crash's "try Alloy's fixes here" becomes "no fix to offer".
    func offering(fixes count: Int) -> DiagnosticFinding {
        guard count == 0, suggestion.contains(DiagnosticService.crashFixesNote) else { return self }
        var shown = self
        shown.suggestion = suggestion.replacingOccurrences(of: DiagnosticService.crashFixesNote, with: DiagnosticService.crashNoFixNote)
        return shown
    }
}

public struct DiagnosticFinding: Identifiable, Hashable, Sendable {
    public enum Severity: String, Comparable, Sendable {
        case info, warning, error
        public static func < (a: Self, b: Self) -> Bool {
            let order: [Self] = [.info, .warning, .error]
            return order.firstIndex(of: a)! < order.firstIndex(of: b)!
        }
    }
    public enum Kind: String, Sendable {
        case missingDLL, rosettaMissing, runtimeBroken, runtimeMissing, badPath, vulkanUnavailable,
             directX12Unsupported, crash, antiCheat, wineserverMismatch, prefixPermissions,
             nonZeroExit, graphicsBackendConfirmed, graphicsBackendNotConfirmed, unsupportedArchitecture,
             runtimeLimitation, missingRuntimeComponent, freeze, illegalInstruction, outOfMemory, graphicsDeviceLost,
             storeRequired, readOnlyGameFolder, launcherStub, gameMessage, environmentIncomplete, frameGenerationPaused,
             steamWaiting, shaderNotConverted, shaderModelTooOld
    }

    public var id: String { "\(kind.rawValue):\(subject)" }
    public var kind: Kind
    public var severity: Severity
    public var title: String
    public var detail: String
    public var suggestion: String
    public var subject: String
    public var evidence: String?
    /// One-click fixes worth trying, best first (`DiagnosticFix.applies` says which fit this game).
    public var fixes: [DiagnosticFix] = []
}

/// Pattern-based analysis of Wine logs. Each rule maps a known failure signature to a fix.
public enum DiagnosticService {
    struct Rule {
        let kind: DiagnosticFinding.Kind
        let severity: DiagnosticFinding.Severity
        var fixes: [DiagnosticFix] = []
        let pattern: NSRegularExpression
        let make: (_ groups: [String], _ line: String) -> (title: String, detail: String, suggestion: String, subject: String)
    }

    static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }

    /// Wine's lines for a Windows program that crashed: a page fault, an exception nothing handled, a fail-fast.
    static let crashPattern = #"(?:wine: )?Unhandled (page fault(?: on (read|write|execute) access to (?:0x)?([0-9a-f]+))?|exception (?:0x)?([0-9a-f]{8})|stack overflow|privileged instruction|divide by zero)|EXCEPTION_ACCESS_VIOLATION|NtRaiseException Unhandled exception code [0-9a-f]{8}"#

    /// How many of the program's last log lines an allocation failure must be among to count as running out of memory.
    static let outOfMemoryTail = 25

    static let rules: [Rule] = [
        // Wine says so when a thread has waited 5 seconds for a critical section, and every minute after.
        Rule(kind: .freeze, severity: .warning,
             pattern: regex(#"wait timed out in thread ([0-9a-f]+), blocked by ([0-9a-f]+)"#)) { g, _ in
            ("A thread was stuck waiting on a lock",
             "Windows thread \(g[0]) waited more than 5 seconds for a lock held by thread \(g[1]). If the picture stopped changing (the cursor may still move), the game froze here.",
             "Alloy saved a backtrace of every thread to a “-threads” file in the Logs folder; it shows where each thread was waiting. Keep it with the log for a bug report. Nothing is sent anywhere.",
             "lock")
        },
        // Media Foundation asks for GStreamer's MP4 byte-stream handler; without winegstreamer videos never start.
        Rule(kind: .runtimeLimitation, severity: .warning,
             pattern: regex(#"class \{317df618-5e5a-468a-9f15-d827a9a08162\} not registered"#)) { _, _ in
            ("Videos cannot play in this runtime",
             "The game tried to open an MP4 video through Media Foundation, but Wine's video decoders (winegstreamer) are not available. Menus with video backgrounds stay blank and cutscenes are skipped or black.",
             "Use an Alloy runtime with video support (alloyctl runtimes shows “Video (GStreamer): yes”), or run scripts/patch-wine-runtime.sh on this one. Alloy adds the decoders to existing environments on the next launch.",
             "gstreamer")
        },
        // The engine's video library says which format it had no decoder for: "Missing decoder: WebM (video/webm)"
        // (Dynasty Warriors: Origins, 18 Dec: its WebM videos failed and the game stopped itself soon after).
        Rule(kind: .runtimeLimitation, severity: .warning,
             pattern: regex(#"Missing decoder: ([A-Za-z0-9 .+-]+?) \(([a-z0-9/.+-]+)\)"#)) { g, _ in
            ("The game has videos Alloy can't play yet: \(g[0])",
             "The game opened a video in the \(g[0]) format (\(g[1])), and the video library in Alloy's engine has no decoder for it. The video is skipped or stays black, and a game that waits for its video can stop there.",
             "No setting in Alloy changes this. If the game has an option or a start argument that skips its intro videos, use it. Send a report so the format gets added.",
             "video-format")
        },
        // A game that draws with OpenGL and asks for more than macOS has: OpenGL stops at 4.1 on a Mac, and only its
        // "core" form goes above 2.1 (Allumeria, 18 Dec: "WGL: Failed to create OpenGL context", then offered D3DMetal).
        Rule(kind: .runtimeLimitation, severity: .error,
             pattern: regex(#"(WGL: Failed to create OpenGL context|Failed to create (an |the )?OpenGL context|GLFW [Ee]rror:? 65543|requires OpenGL (4\.[2-6]|[5-9])|OpenGL 4\.[2-6] (is )?(required|not supported))"#)) { _, _ in
            ("The game needs a newer OpenGL than a Mac has",
             "The game draws with OpenGL and couldn't get the version it asked for. macOS stops at OpenGL 4.1, and offers nothing above 2.1 to a game that asks for the older “compatibility” form.",
             "Alloy's engine and D3DMetal are for DirectX games and don't change this, so switching graphics won't help. If the game has a DirectX or Vulkan version, or a start option for one, use that.",
             "opengl-version")
        },
        Rule(kind: .missingDLL, severity: .error,
             pattern: regex(#"Library (\S+\.dll) \(which is needed by L?"([^"]+)"\) not found"#)) { g, _ in
            ("Missing DLL: \(g[0])",
             "\((g[1] as NSString).lastPathComponent) needs a Windows file called \(g[0]) that isn't in this game's environment, so Windows stopped it before it could start.",
             DiagnosticService.dllSuggestion(g[0]), g[0].lowercased())
        },
        Rule(kind: .missingRuntimeComponent, severity: .error, fixes: [.installDotNetFramework],
             pattern: regex(DotNetFramework.assemblyFailure)) { g, _ in
            ("A .NET part couldn't load: \(g[0])",
             "The program is written in .NET and stopped because \(g[0]) wouldn't load. Wine's own .NET (Wine Mono) can't load some parts, such as ones mixed with C++ code; Microsoft's .NET Framework can.",
             "Click Install Microsoft .NET. Alloy downloads .NET Framework 4.8 from Microsoft (about \(DotNetFramework.approximateMegabytes) MB) and installs it in this environment in place of Wine Mono. It takes several minutes.",
             "dotnetframework")
        },
        // A .NET program in an environment without Wine Mono: Wine's mscoree says so and the program ends
        // ("err:mscoree:CLRRuntimeInfo_GetRuntimeHost Wine Mono is not installed").
        Rule(kind: .missingRuntimeComponent, severity: .error, fixes: [.installDotNet],
             pattern: regex(#"Wine Mono is not installed"#)) { _, _ in
            ("The game needs .NET, which this environment doesn’t have",
             "The program is written in .NET, and Wine’s own .NET (Wine Mono) isn’t installed in this game’s environment, so it stopped before it could start.",
             "Click Install .NET. Alloy downloads Wine Mono (about \(WineMono.approximateMegabytes) MB) from WineHQ, checks it against the checksum the game engine pins, and installs it in this environment.",
             "winemono")
        },
        // A Windows program with a part written in C++/CLI (C++ mixed with .NET; Mod Organizer 2's plugins): Wine
        // can't set up that part without a .NET that loads mixed code, and stops with "Assertion failed! …
        // corruntimehost.c Line: 1337" (17 Dec, twice). Wine Mono loads some such parts, Microsoft's .NET Framework all.
        Rule(kind: .missingRuntimeComponent, severity: .error, fixes: [.installDotNet, .installDotNetFramework],
             pattern: regex(#"(unable to fixup vtable|mscoree[/\\]corruntimehost\.c)"#)) { _, _ in
            ("A part of the program written in C++ with .NET couldn’t load",
             "The program has a part written in C++/CLI, C++ mixed with .NET, and this environment has no .NET that can load it, so Wine stopped it with an “Assertion failed” message about corruntimehost.c. Mod managers such as Mod Organizer 2 have such parts.",
             "Click Install .NET (Wine’s own .NET, Wine Mono) and start it again. If the same message comes back, click Install Microsoft .NET: Microsoft’s .NET Framework 4.8 loads every such part.",
             "mixed-mode")
        },
        // A program built on modern .NET (6 and later) with no runtime to start on. Its starter writes Microsoft's
        // download address to the Windows event log, which Wine prints.
        Rule(kind: .missingRuntimeComponent, severity: .error, fixes: [.installDotNetDesktop],
             pattern: regex(DotNetDesktopRuntime.launchFailure)) { g, _ in
            let need = DotNetDesktopRuntime.need(query: g[0])
            let name = need?.name ?? ".NET Desktop Runtime"
            let version = need.map { ".NET \($0.major)" } ?? "modern .NET"
            return ("The game needs Microsoft’s \(name)",
                    "The program is built on \(version) and stopped at once because this environment has no \(version) runtime. On Windows it shows “You must install .NET Desktop Runtime to run this application”. Wine’s own .NET (Wine Mono) and .NET Framework 4.8 are older, separate things and don’t count.",
                    need.flatMap(DotNetDesktopRuntime.release(for:)) != nil
                        ? "Click Install Microsoft .NET Desktop Runtime. Alloy downloads it from Microsoft (about \(DotNetDesktopRuntime.approximateMegabytes) MB) and installs it in this environment, beside what is already there."
                        : "Download the \(name) installer for Windows from dotnet.microsoft.com, then run it in this game’s environment with Add › Install from Setup File or Package.",
                    need?.subject ?? "dotnet-desktop")
        },
        // Microsoft's Edge WebView2, which a launcher uses to draw its window. Wine has none, and Microsoft's own
        // installer for it does not give a working one under Wine yet.
        Rule(kind: .runtimeLimitation, severity: .error,
             pattern: regex(#"Could not find the webview runtime|WebView2 ?(?:Runtime)? (?:is not|isn't|not) (?:installed|found)|Couldn't find a compatible Webview2 Runtime"#)) { _, _ in
            ("The launcher needs Microsoft Edge WebView2",
             "This program draws its window with Microsoft’s Edge WebView2, a part of Windows that Wine doesn’t have, so it stops before showing anything.",
             "If the game has its own program beside the launcher, add that instead (Add › Add Installed Game Folder, then choose the game’s .exe). A launcher that only runs with WebView2 can’t be used in Alloy yet.",
             "webview2")
        },
        // Apple's D3DMetal refused to load: its first lines never come, only this.
        Rule(kind: .runtimeBroken, severity: .error, fixes: [.useAlloyEngine],
             pattern: regex(#"Failed to dlopen D3DMetal"#)) { _, _ in
            ("D3DMetal couldn’t load on this Mac",
             "The game was set to Apple’s D3DMetal, and D3DMetal’s own files failed to load before the game could draw anything. That happens when the copy added to Alloy is incomplete, or is from a Game Porting Toolkit this macOS can’t run.",
             "Switch the game back to Alloy’s engine (Graphics on the game’s page). To use D3DMetal, add it again in Setup from the newest Game Porting Toolkit your macOS supports.",
             "d3dmetal-load")
        },
        Rule(kind: .directX12Unsupported, severity: .error, fixes: [.forceDX11, .addD3DMetal],
             pattern: regex(DirectX12OnAlloy.crashPattern)) { _, _ in
            (DirectX12OnAlloy.needsNewerMacOS,
             "The game started DirectX 12 on Alloy’s engine, which uses a part of macOS that arrived in macOS \(DirectX12OnAlloy.minimumMacOS). On this macOS the game ends as soon as it asks for it. DirectX 10 and 11 games are not affected.",
             "Update macOS to \(DirectX12OnAlloy.minimumMacOS) or later if your Mac can. Otherwise use DirectX 11 if the game offers it, or Apple’s D3DMetal (Add D3DMetal in Setup).",
             "macos14")
        },
        Rule(kind: .rosettaMissing, severity: .error, pattern: regex(#"Bad CPU type in executable"#)) { _, _ in
            ("Rosetta 2 is not installed",
             "The Wine runtime is an x86_64 build and macOS cannot run it without Rosetta 2.",
             "Open Setup and click Install Rosetta, or run `softwareupdate --install-rosetta` in Terminal, then try again.", "rosetta")
        },
        // "could not load kernel32.dll, status c0000135": the environment has no copy of it, which is what an
        // environment whose setup was cut short looks like to a 32-bit program (`WinePrefix.isIncomplete`).
        Rule(kind: .environmentIncomplete, severity: .error, fixes: [.repairEnvironment],
             pattern: regex(#"could not load kernel32\.dll, status c0000135"#)) { _, _ in
            ("This environment is missing Windows files",
             "Wine couldn't find kernel32.dll, a file every Windows program needs, in this game's environment. That happens when the environment's first setup was interrupted (Alloy was quit, or the Mac slept, while it said “Setting up”).",
             "Click Repair This Environment. Alloy fills in the missing files, which takes about a minute, and your games and saves there stay as they are.", "files")
        },
        // Steam's "Unexpected Transport Error (0x3008)": its web helper can't open its connection to steam.exe. In
        // an environment whose setup was cut short there is no network service, so Steam finds no network adapters
        // ("CalcUnIPThisBox - GetAdaptersAddresses returned 2", then "Failed to reconnect to websocket").
        Rule(kind: .environmentIncomplete, severity: .error, fixes: [.repairEnvironment],
             pattern: regex(#"GetAdaptersAddresses returned \d+|Failed to reconnect to websocket|Unexpected Transport Error|unexpected error during startup \(0x3008\)"#)) { _, _ in
            ("Steam couldn't reach its own helper (Unexpected Transport Error)",
             "Steam shows “Unexpected Transport Error” when its web helper can't connect to Steam itself. In Alloy that happens when the environment's first setup was interrupted (Alloy was quit, or the Mac slept, while it said “Setting up”): Windows' network service is missing there, so Steam finds no network adapters.",
             "Quit Steam, then click Repair This Environment. Alloy completes the environment, which takes about a minute; Steam and your games there stay as they are. Then open Steam again.", "steam-transport")
        },
        Rule(kind: .runtimeBroken, severity: .error,
             pattern: regex(#"(could not load ntdll|could not load kernel32\.dll(?!, status c0000135)|wine: failed to initialize)"#)) { g, _ in
            ("Wine runtime is broken or incomplete",
             "Wine could not load its core libraries (\(g[0])).",
             "Quit and reopen Alloy (it clears Wine's old links on each start), then try again. If it keeps happening, reinstall the game engine from Setup.", "core")
        },
        Rule(kind: .badPath, severity: .error, pattern: regex(#"wine: could not open working directory"#)) { _, _ in
            ("Game folder path is too long for Windows",
             "Windows programs cannot use folder paths longer than 260 characters, and this game's folder path is longer.",
             "Move the game folder somewhere with a shorter path, for example a Games folder in your home folder, then add it again.",
             "pathlength")
        },
        Rule(kind: .badPath, severity: .error,
             pattern: regex(#"wine: (cannot find|could not open|failed to open) (?!working directory)['"L]*([^'"]+)['"]*"#)) { g, _ in
            ("Executable path not found by Wine",
             "Wine could not open \(g[1]).",
             "Check that the game folder still exists and the selected executable is correct.", g[1])
        },
        // Baldur's Gate 3's Vulkan program (a player's report, macOS 27.2): MoltenVK turns each Vulkan shader into Metal's
        // language, and the Mac's Metal compiler refused one ("no viable conversion from 'matrix<…, 4, 3>' to
        // 'matrix<…, 3, 4>'"), so the game closed while it prepared its shaders. Nothing in Alloy can rewrite that
        // shader; the game's DirectX 11 program, when it has one, doesn't go through MoltenVK.
        Rule(kind: .vulkanUnavailable, severity: .warning, fixes: [.startGameProgram],
             pattern: regex(#"\[mvk-error\] VK_ERROR_INITIALIZATION_FAILED: Shader library compile failed"#)) { _, _ in
            ("macOS refused one of the game's Vulkan shaders",
             "This game draws with Vulkan, which reaches the Mac through MoltenVK: it rewrites each of the game's shaders for Metal, and this Mac's Metal compiler refused one of them. The game then can't draw what needs that shader, and often closes. Alloy can't change the game's shaders.",
             "If the game has a DirectX 11 version (Baldur's Gate 3 has bg3_dx11.exe), click Start the Game's Own Program to use it: it doesn't go through MoltenVK. Otherwise send a diagnostic report, so the shader can be looked at.",
             "moltenvk-shader")
        },
        Rule(kind: .vulkanUnavailable, severity: .warning,
             pattern: regex(#"(vkCreateInstance failed|Failed to load (libvulkan|libMoltenVK)|err:vulkan|No Vulkan|VK_ERROR_INCOMPATIBLE_DRIVER)"#)) { _, _ in
            ("Vulkan is unavailable",
             "A Vulkan-based graphics path was requested but no working Vulkan driver (MoltenVK) was found.",
             "Switch to WineD3D (OpenGL), or use a runtime that bundles MoltenVK.", "vulkan")
        },
        Rule(kind: .directX12Unsupported, severity: .warning,
             fixes: [.forceDX11, .addD3DMetal],
             pattern: regex(#"(D3D12CreateDevice failed|DX12 is not supported|D3D12 is not supported|DX11 feature level 10\.0 is required|feature level [0-9.]+ is not supported)"#)) { _, _ in
            ("The game asked for DirectX features this graphics path doesn't have",
             "The game wanted DirectX 12 (or a newer DirectX 11 feature level) and the graphics path it's set to doesn't provide it, so it stopped.",
             "Unreal Engine games can usually run with DirectX 11 instead. Games that only have DirectX 12 need Apple's D3DMetal, which you add from the Game Porting Toolkit.", "dx12")
        },
        // The engine's shader converter names what it couldn't turn into Metal ("dxil: …"). Most of what is left
        // unconverted is Shader Model 6.6 only (64-bit atomics), so a game told 6.0 often picks shaders that convert.
        Rule(kind: .shaderNotConverted, severity: .warning, fixes: [.olderShaderModel, .addD3DMetal],
             pattern: regex(#"dxil: (64-bit atomic[^\n]*|unsupported call to [A-Za-z0-9_.]+|createHandleFromBinding names no declared resource|bitwise waveMultiPrefixOp on floats|invalid waveMultiPrefixOp op)"#)) { g, _ in
            ("A shader couldn't be converted for the Mac",
             "Alloy's engine couldn't turn one of the game's shaders into Metal (\(g[0])). Whatever that shader draws may be missing, or the game may stop.",
             "Tell the game the Mac has Shader Model 6.0: many games then use shaders the engine can convert. If that doesn't help, D3DMetal may run the game.",
             "shader-convert")
        },
        // A game that needs a newer shader model than it was told about says so (Ghost of Tsushima: Shader Model 6.6).
        // 6.7 (Microsoft Flight Simulator 2024, GitHub issue 5) is offered 6.7; 6.8 and newer are past what the engine reports.
        Rule(kind: .shaderModelTooOld, severity: .error, fixes: [.highestShaderModel, .addD3DMetal],
             pattern: regex(#"shader model 6[.,]7"#)) { _, _ in
            ("The game needs a newer shader model",
             "The game needs Shader Model 6.7 and was told the Mac has less, so it stopped.",
             "Tell the game the Mac has Shader Model 6.7 and start it again. Alloy's engine converts the 6.7 shaders a game can use on a Mac.",
             "shader-model")
        },
        Rule(kind: .shaderModelTooOld, severity: .error, fixes: [.newerShaderModel, .addD3DMetal],
             pattern: regex(#"shader model 6[.,][56]"#)) { _, _ in
            ("The game needs a newer shader model",
             "The game needs Shader Model 6.5 or 6.6 and was told the Mac has less, so it stopped.",
             "Tell the game the Mac has Shader Model 6.6 and start it again. Alloy's engine converts 6.6 shaders.",
             "shader-model")
        },
        Rule(kind: .shaderModelTooOld, severity: .error, fixes: [.addD3DMetal],
             pattern: regex(#"shader model 6[.,][89]"#)) { _, _ in
            ("The game needs a newer shader model",
             "The game needs Shader Model 6.8 or newer. Alloy's engine reports up to 6.7, so the game stops on it.",
             "Try D3DMetal for this game, if it's on your Mac.",
             "shader-model")
        },
        // The CPU met an instruction Rosetta 2 doesn't run, nearly always AVX, which Rosetta only offers when asked.
        Rule(kind: .illegalInstruction, severity: .error, fixes: [.advertiseAVX],
             pattern: regex(#"(Unhandled illegal instruction|Unhandled exception: illegal instruction|exception 0xc000001d)"#)) { _, _ in
            ("The game needs a CPU feature it wasn't offered",
             "The game used a processor instruction (usually AVX) that this Mac only provides through Rosetta 2 when the game is told it's there. Without it Windows stops the game straight away.",
             "Turn on AVX for this game and start it again. If AVX is already on, the game needs an instruction set (such as AVX-512) that Rosetta 2 doesn't have.",
             "illegal-instruction")
        },
        Rule(kind: .outOfMemory, severity: .error, fixes: [.turnOffMetalFXUpscaling],
             pattern: regex(#"(out of memory|Out of video memory|E_OUTOFMEMORY|0xc0000017|not enough memory)"#)) { _, _ in
            ("The game ran out of memory",
             "The game asked for more memory than was free, and stopped. Games share memory with the graphics on a Mac, so high texture settings and other open apps both count.",
             "Close other apps (browsers especially), lower the game's texture quality or resolution, then try again.",
             "memory")
        },
        Rule(kind: .graphicsDeviceLost, severity: .error, fixes: [.turnOffMetalFXUpscaling, .turnOffDLSS, .compatibilityMode],
             pattern: regex(#"(DXGI_ERROR_DEVICE_REMOVED|DXGI_ERROR_DEVICE_HUNG|DXGI_ERROR_DEVICE_RESET|D3D device being lost|device removed reason|GPU crashed or D3D Device Removed|Device error at frame \d+: Error Domain=MTLCommandBufferErrorDomain|failed assertion [`'‘].*(MTL|Metal))"#)) { _, _ in
            ("The graphics stopped responding",
             "The game's graphics work stopped responding (Windows calls this “device removed”), so the game gave up. This usually comes from one heavy setting or effect, not from the Mac.",
             "Lower the game's graphics settings (ray tracing and the highest presets first) or turn off upscaling, then try again.",
             "device-lost")
        },
        // The Microsoft Store / Xbox build of a game starts through Microsoft's Gaming Runtime, which only Windows'
        // Xbox services install (Forever.Ago, 16 Dec: "Failed to initialize the XGame Runtime … GameRuntimeDllNotFound";
        // Minecraft Dungeons II, 20 Dec: Unreal's "GDKRuntimeInitialize.cpp … Game Runtime is not installed").
        Rule(kind: .runtimeLimitation, severity: .error,
             pattern: regex(GamingRuntime.pattern)) { _, _ in
            let f = GamingRuntime.finding
            return (f.title, f.detail, f.suggestion, f.subject)
        },
        // Unreal Engine's own line when Steam isn't there. Many such games carry on to their menu and stop later
        // (RV There Yet: 59 to 104 FPS in the menu, then nothing after New Game), so this one doesn't say "it closed".
        Rule(kind: .storeRequired, severity: .warning,
             pattern: regex(#"(SteamAPI failed to initialize|Steam API failed to initialize)"#)) { _, _ in
            ("The game couldn't reach Steam",
             "The game looked for Steam when it started and didn't find it. Some games carry on without it and then stop at a later point, such as starting a new game or going online; others close.",
             "Start it through Steam in Alloy: install Steam from Library → Install from Steam, Epic or Another Store, sign in, and start the game from Steam there.",
             "store-steam")
        },
        Rule(kind: .storeRequired, severity: .warning,
             pattern: regex(#"(SteamAPI_Init\(\) failed|\[S_API FAIL\] SteamAPI_Init|Steam must be running|EOS_Auth|EpicGamesLauncher.*not running|UPLAY_Startup failed|Unable to initialize Steam|Steam is not running|SteamAPI_RestartAppIfNecessary)"#)) { _, _ in
            ("The game wants its store app running",
             "This game checks with its store (Steam, Epic or Ubisoft Connect) when it starts, and couldn't reach it, so it closed.",
             "Install the store in Alloy from Setup, sign in there, and start the game from the store's entry in your library.",
             "store")
        },
        Rule(kind: .crash, severity: .error, fixes: [.forceDX11, .turnOffDLSS, .turnOffMetalFXUpscaling, .compatibilityMode],
             pattern: regex(crashPattern)) { g, line in
            DiagnosticService.crashExplanation(g, line: line)
        },
        Rule(kind: .antiCheat, severity: .error,
             // "Gears5_EAC.exe", "start_protected_game.exe": the starters Easy Anti-Cheat games go through. Gears 5
             // (17 Dec) started and closed in a loop with only that name in the log, and no finding said why.
             // "TslGame_BE.exe" (PUBG, 18 Dec): BattlEye's starters are named the same way.
             pattern: regex(#"(EasyAntiCheat|BattlEye|BEService|vgk\.sys|EAC launcher|[A-Za-z0-9]+_EAC\.exe|[A-Za-z0-9]+_BE\.exe|start_protected_game\.exe)"#)) { g, _ in
            let starter = g[0].lowercased().hasSuffix(".exe")
            let battlEye = g[0].lowercased().hasSuffix("_be.exe")
            let name = battlEye ? "BattlEye" : starter ? "Easy Anti-Cheat" : g[0]
            return ("Anti-cheat detected: \(name)",
             starter ? "The game starts through \(g[0]), its \(name) starter. Kernel-level or Windows-only anti-cheat usually blocks Wine on macOS; the game then closes at start, sometimes over and over."
                     : "Kernel-level or Windows-only anti-cheat usually blocks Wine on macOS.",
             "Online modes protected by this anti-cheat are unlikely to work. Offline modes sometimes do.", battlEye ? "battleye" : starter ? "easyanticheat" : g[0].lowercased())
        },
        // A crash inside Wine's own crash handling. The program is left running with no window and does nothing:
        // Steam right after "Update complete, launching Steam" on its first update (18 Dec: 0.1 GB, no CPU, minutes
        // on end), and anti-cheat starters. Stopping it and starting again is the way out of the Steam case, whose
        // update is already in place.
        Rule(kind: .freeze, severity: .error, fixes: [.stopEnvironment],
             pattern: regex(#"err:virtual:virtual_setup_exception nested exception on signal stack"#)) { _, _ in
            ("A program stopped inside Wine and is doing nothing",
             "A Windows program crashed, and crashed again while Wine was dealing with the first crash. It is usually left open with no window, using no processor. This has been seen with Steam right after its first update (“Update complete, launching Steam”) and with anti-cheat starters.",
             "Click Stop Everything in This Environment, then start it again. Steam's update is already in place, so its next start goes on from there. If it happens every time, send a report.",
             "nested-exception")
        },
        Rule(kind: .wineserverMismatch, severity: .error, fixes: [.stopEnvironment],
             pattern: regex(#"(Server is running with WINEMSYNC but this process is not|msync_init.*bootstrap_look_up|msync: error: client requested|version mismatch|wineserver.*incompatible)"#)) { g, _ in
            g[0].lowercased().contains("msync")
            ? ("Another program in this environment uses a different setting",
               "Every Windows program in an environment shares one Wine background process. One already running there (often Steam) uses a different MSync setting from this game, and Wine can't mix the two.",
               "Quit the other program, or stop the environment, then start the game again.", "msync")
            : ("A different Wine version is running in this environment",
               "Another program in this environment was started by a different Wine version, and the two can't share it.",
               "Stop the environment, then start the game again. Use one game engine per environment.", "wineserver")
        },
        Rule(kind: .prefixPermissions, severity: .error,
             pattern: regex(#"is not owned by you"#)) { _, _ in
            ("Prefix ownership problem",
             "The prefix folder is owned by another user (often after running Wine with sudo).",
             "Never run Wine as administrator. Create a new prefix in Alloy.", "ownership")
        },
        Rule(kind: .runtimeLimitation, severity: .warning,
             pattern: regex(#"failed to load libgnutls"#)) { _, _ in
            ("No encryption support in this runtime",
             "Wine could not load GnuTLS, so Windows programs cannot check certificates or open HTTPS connections. Sign-ins and online features fail.",
             "Update the game engine from the game's page, or choose another engine.", "gnutls")
        },
        Rule(kind: .runtimeLimitation, severity: .warning,
             pattern: regex(#"MetalFX spatial scaler is not supported on this device"#)) { _, _ in
            ("MetalFX upscaling is not active",
             "Alloy's engine reported that this Mac cannot run the MetalFX spatial scaler, so frames are shown at the game's own size.",
             "Turn off MetalFX upscaling for this game.", "metalfx-spatial")
        },
        // Alloy's engine met something in DirectX 12 it can't do yet. The game usually goes on with a black screen
        // or missing objects (The Witcher 3's DirectX 12 version: "unsupported resource handle operation").
        Rule(kind: .directX12Unsupported, severity: .warning, fixes: [.startGameProgram, .forceDX11, .addD3DMetal],
             pattern: regex(#"(Failed to initialize shader: dxil: unsupported[^\n]*|CreatePipelineState: [A-Za-z ]+ not supported|CreateGraphicsPipelineState failed|CreateComputePipelineState failed)"#)) { g, _ in
            ("This game uses a DirectX 12 feature Alloy's engine doesn't have yet",
             "Alloy's engine couldn't prepare part of the game's graphics (\(g[0].prefix(120))). DirectX 12 on Alloy's engine is still experimental. A game that hits this usually shows a black screen or leaves things undrawn.",
             "If the game has a DirectX 11 version or option, use that: it runs on the tested part of Alloy's engine. Otherwise switch the game to D3DMetal, Apple's DirectX 12 layer.",
             "dx12-feature")
        },
        // Wine writes a message box's text with trace+msgbox on (`LogLevel.wineDebug`).
        Rule(kind: .gameMessage, severity: .warning,
             pattern: regex(#"trace:msgbox:MSGBOX_OnInit L"(.*)"\s*$"#)) { g, _ in
            DiagnosticService.gameMessage(g[0])
        },
        // Chromium's GPU process drawing into the main process's window (ChromiumGame).
        // Also launchers built on Chromium (CEF), such as Star Wars: The Old Republic's (17 Dec).
        Rule(kind: .runtimeLimitation, severity: .warning, fixes: [.inProcessGPU],
             pattern: regex(#"CreateSwapChain: cross-process swapchain not supported"#)) { _, _ in
            ("The game's picture can't reach its window",
             "The game or its launcher draws from a separate helper process, as programs built on Chromium (NW.js, used by RPG Maker, Electron, or the Chromium Embedded Framework many launchers use) do, and that drawing can't be shown in a window another process owns. The window stays empty or see-through while the program runs.",
             "Click Start It with --in-process-gpu: Chromium then draws in the window's own process. Alloy already does this for NW.js and Electron games it recognises. If the window is still empty, remove the switch again from Launch arguments on the game's page.",
             "cross-process-swapchain")
        },
        // Chromium 63 and older showing frames through DirectComposition, which Wine doesn't have (ChromiumGame).
        Rule(kind: .runtimeLimitation, severity: .warning,
             pattern: regex(#"SwapChain11::reset.*HRESULT: 0x80004001"#)) { _, _ in
            ("The game's old Chromium can't show its picture",
             "The game is built on an old version of Chromium (NW.js 0.27 or older, or Electron 2 or older) that shows its picture through Windows' DirectComposition, which Wine doesn't have. The window stays black or white, and some of these games close themselves after a few seconds.",
             "Alloy starts the old NW.js and Electron games it recognises with --disable-direct-composition, which fixes this. If this game wasn't recognised, add --in-process-gpu --disable-direct-composition to its Launch arguments on the game's page.",
             "direct-composition")
        },
    ]

    /// "The picture can't reach its window" for a launcher that a store app started (Steam starting the Rockstar Games
    /// Launcher before Grand Theft Auto V): the one-click fix adds an argument to what Alloy starts, which is the
    /// store, so it can't help and isn't offered. Nil when Alloy started the program itself.
    static func storeLauncherWindow(_ lines: [String]) -> (title: String, detail: String, suggestion: String)? {
        let rockstar = lines.contains { $0.contains("SocialClubHelper.exe") }
        let throughStore = lines.contains {
            $0.hasPrefix("[Alloy] Starting") && ($0.contains("steam://") || $0.contains("com.epicgames.launcher://") || $0.contains("uplay://"))
        }
        guard rockstar || throughStore else { return nil }
        let update = "Check that the game engine is up to date: Alloy offers engine updates on the game's page, and newer engines start the launchers they know with their picture in their own window."
        if rockstar {
            return ("The Rockstar Games Launcher can't show its window",
                    "Rockstar's launcher starts before the game (Grand Theft Auto V, Red Dead Redemption 2 and others). It draws its window from a helper program, and Alloy's engine couldn't show that drawing, so the launcher stayed empty or hidden and the game never started.",
                    update + " A launch argument set in Alloy can't fix this: it goes to the program Alloy starts, not to Rockstar's launcher.")
        }
        return ("The game's launcher can't show its window",
                "The store app started this game's own launcher. The launcher draws its window from a helper program, as programs built on Chromium do, and Alloy's engine couldn't show that drawing, so the window stayed empty.",
                update + " A launch argument set in Alloy goes to the store app, not to the launcher; if the store lets you set launch options for the game (Steam: the game's Properties), --in-process-gpu there reaches the launcher.")
    }

    /// Wine's escaped text of a message box, readable: `\n` and `\t` become spaces, `\"` a quote.
    static func readableMessage(_ escaped: String) -> String {
        var text = escaped.replacingOccurrences(of: "\\r", with: " ").replacingOccurrences(of: "\\n", with: " ")
            .replacingOccurrences(of: "\\t", with: " ").replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        return String(LogRedactor.redact(text.trimmingCharacters(in: .whitespaces)).prefix(400))
    }

    /// A message box the game (or its launcher) showed, with what Alloy can say about it.
    static func gameMessage(_ escaped: String) -> (title: String, detail: String, suggestion: String, subject: String) {
        let text = readableMessage(escaped)
        let lower = text.lowercased()
        let quoted = "The game showed this message: “\(text)”"
        func has(_ words: String...) -> Bool { words.contains(where: lower.contains) }
        // Z: is the Mac's whole disk. An installer told to put the game in a new folder at its top (Z:\Games) is
        // refused by macOS: "Setup was unable to create the directory "Z:\Games". Error 5", or from repacks
        // ISDone.dll / Unarc.dll -11 "can't open file Z:\Games\…". The home folder and external drives are fine.
        if let range = lower.range(of: #"z:\\[^\\"”]+"#, options: .regularExpression),
           !["z:\\users", "z:\\volumes"].contains(where: { lower[range].hasPrefix($0) }),
           has("unable to create", "can't create", "cannot create", "could not create", "can't open file", "cannot open file",
               "error 5", "access is denied", "access denied", "isdone", "unarc") {
            return ("The installer can't write to the top of your Mac's disk", quoted,
                    "Z: is your Mac's whole disk, and macOS doesn't let programs make folders at its top. Run the installer again and choose a folder on C: instead (for example C:\\Games, Alloy's Windows drive for this environment), or one inside your home folder.",
                    "message-install-folder")
        }
        if has("steam") && has("not running", "must be running", "isn't running", "is required", "unable to initialize", "failed to initialize", "launch", "client") {
            return ("The game says it needs Steam", quoted,
                    "Start it through Steam in Alloy: install Steam from Library → Install from Steam, Epic or Another Store, sign in, and start the game from Steam there.",
                    "message-steam")
        }
        // Also a game made without DirectX 11 and started with -dx11 ("not compiled for DX11", Star Wars Zero Company;
        // "RHI DX11 lack of", Gothic 1 Remake).
        if has("directx 11", "dx11", "d3d11", "feature level 11") && has("not supported", "required", "lack", "failed", "unable", "cannot", "can't",
                                                                         "not compiled", "wasn't compiled", "not cooked", "not packaged", "missing", "not available") {
            return ("The game says it can't use DirectX 11", quoted,
                    "If Use DirectX 11 is on for this game, turn it off: this game only runs with DirectX 12, on Alloy's engine (experimental) or on D3DMetal.",
                    "message-dx11")
        }
        if has("directx 12", "dx12", "d3d12", "direct3d 12", "feature level 12", "shader model") {
            return ("The game says it needs DirectX 12 features this Mac's graphics path doesn't offer", quoted,
                    "Switch the game to D3DMetal, Apple's DirectX 12 layer (Add D3DMetal on the game's page). Unreal Engine games can often use DirectX 11 instead.",
                    "message-dx12")
        }
        if has("vulkan") || (has("graphics device", "graphics card", "graphics adapter", "video card", "gpu", "display adapter", "graphics driver", "video driver")
                              && has("no compatible", "not supported", "unsupported", "not found", "does not meet", "doesn't meet", "minimum", "failed", "update")) {
            return ("The game says this Mac's graphics aren't supported", quoted,
                    "The game asked for a graphics feature it didn't get. If it uses DirectX 12, try D3DMetal (Add D3DMetal on the game's page). A game that draws with Vulkan runs through MoltenVK, which doesn't have every Vulkan feature; such a game may not run on a Mac yet.",
                    "message-graphics")
        }
        if has("visual c++", "msvcp", "vcruntime", "vcredist") {
            return ("The game says it needs Microsoft's Visual C++ runtime", quoted,
                    "Click Install Visual C++ on the game's page. Alloy downloads it from Microsoft and installs it in this environment.",
                    "message-vc")
        }
        if has(".net", "dotnet") && has("framework", "runtime", "install", "required") {
            return ("The game says it needs Microsoft .NET", quoted,
                    "Click Install .NET on the game's page.", "message-dotnet")
        }
        return ("The game showed a message", quoted,
                "This is the game's own message, not Alloy's. If it names a missing file or program, that is what to install; otherwise it is worth including in a report.",
                "message-\(abs(text.hashValue) % 100000)")
    }

    /// Windows exit codes that say what happened: the last byte of the status Windows ended the program with.
    static func exitCodeMeaning(_ code: Int32) -> (detail: String, fixes: [DiagnosticFix])? {
        switch code {
        case 53: // 0xC0000135, STATUS_DLL_NOT_FOUND
            return ("Code 53 means Windows couldn't find a DLL the program needs, so it never started. The log usually names the file (“Library … not found”); if it names a Windows file such as bcrypt.dll or kernel32.dll, this environment is missing files.", [.repairEnvironment])
        case 5: // 0xC0000005
            return ("Code 5 means the game crashed: it tried to use memory it doesn't own (an access violation).", [])
        case 29: // 0xC000001D
            return ("Code 29 means the game used a processor instruction this Mac didn't offer it (usually AVX).", [.advertiseAVX])
        default: return nil
        }
    }

    /// Wine Mono, Wine's own .NET, stopped a program at a part it doesn't have: "System.NotImplementedException" thrown
    /// inside .NET itself, with Mono's own stack lines ("[0x0009e] in <…>:0") under it. The launchers of Trails of Cold
    /// Steel IV (a player's report) and Final Fantasy XIII both died in System.Drawing's Font.FromLogFont while Windows
    /// Forms made a ComboBox, before showing a window. Microsoft's .NET Framework has those parts. An exception thrown
    /// in the program's own code (its first line isn't in System.* or Mono.*) is the program's, not Mono's.
    static func monoMissingPart(_ lines: [String]) -> DiagnosticFinding? {
        let monoFrame = regex(#"^\s*at (?:\(wrapper [^)]*\) )?((?:System|Mono|Microsoft\.Win32)\.[A-Za-z0-9_.<>`]+) ?\(.*\[0x[0-9a-f]+\] in <[0-9a-f]*>:\d+"#)
        guard let i = lines.firstIndex(where: { $0.contains("System.NotImplementedException") }) else { return nil }
        let frames = lines[(i + 1)...].prefix(20).prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("at ") }
        guard let first = frames.first,
              let m = monoFrame.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)),
              let placeRange = Range(m.range(at: 1), in: first) else { return nil }
        let place = String(first[placeRange])
        let windowsForms = frames.contains { $0.contains("System.Windows.Forms.") }
        var f = DiagnosticFinding(kind: .missingRuntimeComponent, severity: .error,
            title: "Wine's own .NET is missing a part this program needs",
            detail: "The program is written in .NET and stopped with “The method or operation is not implemented” in \(place). That part isn't in Wine Mono, Wine's own .NET\(windowsForms ? ", and the program needed it to open its window (often a game's launcher or settings window)" : "").",
            suggestion: "Click Install Microsoft .NET. Alloy downloads .NET Framework 4.8 from Microsoft (about \(DotNetFramework.approximateMegabytes) MB) and installs it in this environment in place of Wine Mono, for every program there. Microsoft's .NET has this part, so it's the one to try. It takes several minutes.",
            subject: "mono-notimplemented", evidence: lines[i])
        f.fixes = [.installDotNetFramework]
        return f
    }

    /// The last sentence of a crash finding while it has fixes to offer (buttons beside it on the game's page).
    public static let crashFixesNote = "Try Alloy's fixes for this on the game's page, the most likely one first. If none helps, export a diagnostic report from Advanced → Diagnostics; nothing is sent anywhere."
    /// The same sentence where Alloy has no fix for it (it said "fixes below" over an empty space before).
    public static let crashNoFixNote = "Alloy has no fix to offer for this one. Export a diagnostic report from Advanced → Diagnostics (nothing is sent anywhere), or tell Flake under Messages."

    /// Plain-English explanation of a Windows crash Wine reported, by kind of exception.
    static func crashExplanation(_ g: [String], line: String) -> (title: String, detail: String, suggestion: String, subject: String) {
        let lower = line.lowercased()
        let tryThis = crashFixesNote
        if lower.contains("stack overflow") || lower.contains("c00000fd") {
            return ("The game crashed: it ran out of stack space",
                    "A part of the game called itself too deeply and used up its stack, so Windows stopped it. This is usually a bug the game hits under Wine.", tryThis, "crash-stack")
        }
        if lower.contains("c0000409") {
            return ("The game stopped itself after an internal error",
                    "The game noticed something wrong in its own memory and shut itself down on purpose (Windows calls this a fail-fast).", tryThis, "crash-failfast")
        }
        if lower.contains("e06d7363") {
            return ("The game crashed on an error it didn't handle",
                    "The game's own code raised an error and nothing in the game caught it. Missing files or settings it can't read are common reasons.",
                    "Check the game's files (Steam: Verify integrity) and that it has write access to its folder. " + tryThis, "crash-cpp")
        }
        if g.count > 2, !g[1].isEmpty, !g[2].isEmpty {
            let address = g[2].drop { $0 == "0" }
            let null = address.isEmpty || address.count <= 4
            return ("The game crashed",
                    null ? "The game tried to use something that was never created (a null pointer). Under Wine this usually means a feature it expected, often in graphics, failed earlier without saying so."
                         : "The game tried to \(g[1]) memory it doesn't own, so Windows stopped it.",
                    tryThis, "crash")
        }
        return ("The game crashed", "Windows stopped the game after an error it didn't handle.", tryThis, "crash")
    }

    /// Lines of Wine's address-space probe: three or more allocation failures in a row, each asking for less than the
    /// one before. Source 2 games (Deadlock, CS2) do this at every start and then play on, so these lines never mean
    /// the game ran out of memory, even when the game later froze and logged nothing after them (Deadlock, 18 Dec:
    /// frozen in its Settings, reported as "ran out of memory").
    static func addressSpaceProbe(_ lines: [String]) -> Set<Int> {
        let size = try! NSRegularExpression(pattern: #"allocate_virtual_memory out of memory for allocation.* size (?:0x)?([0-9a-fA-F]+)"#)
        func sizeAt(_ i: Int) -> UInt64? {
            let line = lines[i]
            guard let m = size.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let r = Range(m.range(at: 1), in: line) else { return nil }
            return UInt64(line[r], radix: 16)
        }
        var found = Set<Int>(), run: [Int] = [], last: UInt64 = .max
        func close() { if run.count >= 3 { found.formUnion(run) }; run = []; last = .max }
        for i in lines.indices {
            guard lines[i].contains("allocate_virtual_memory") else { continue }
            guard let s = sizeAt(i) else { close(); continue }
            if s >= last { close() }
            run.append(i); last = s
        }
        close()
        return found
    }

    public static func analyze(log: String, exitState: LaunchState? = nil,
                               requestedGraphics: GraphicsBackendKind? = nil) -> [DiagnosticFinding] {
        var findings: [String: DiagnosticFinding] = [:]
        let allLines = log.split(whereSeparator: \.isNewline).map(String.init)
        // The last of Wine's allocation failures counts only when little of the program's own output follows it.
        let lastProgramLines = allLines.indices.filter { !allLines[$0].hasPrefix("[Alloy]") }.suffix(outOfMemoryTail)
        let probe = addressSpaceProbe(allLines)
        for (index, line) in allLines.enumerated() {
            let range = NSRange(line.startIndex..., in: line)
            for rule in rules {
                guard let m = rule.pattern.firstMatch(in: line, range: range) else { continue }
                let groups = (1..<max(m.numberOfRanges, 1)).map { i -> String in
                    guard let r = Range(m.range(at: i), in: line) else { return "" }
                    return String(line[r])
                }
                if rule.kind == .missingDLL, groups.count > 1, SteamLibrary.isSteamHelper(groups[1]) { continue }
                // Wine's address-space probe: Source 2 games (Deadlock, CS2) ask for ever smaller reservations at start
                // and take the one that fits, then play on. Only a failure near the log's end is the game running out.
                if rule.kind == .outOfMemory, line.contains("allocate_virtual_memory"),
                   probe.contains(index) || lastProgramLines.first.map({ index < $0 }) == true { continue }
                let made = rule.make(groups, line)
                var finding = DiagnosticFinding(kind: rule.kind, severity: rule.severity, title: made.title,
                                                detail: made.detail, suggestion: made.suggestion,
                                                subject: made.subject, evidence: line)
                finding.fixes = rule.kind == .missingDLL ? dllFixes(made.subject) : rule.fixes
                if rule.kind == .gameMessage { finding.fixes = messageFixes(made.subject) }
                if made.subject == "cross-process-swapchain", let told = storeLauncherWindow(allLines) {
                    // A launch argument set in Alloy goes to the store app, never to the launcher the store starts.
                    finding = DiagnosticFinding(kind: rule.kind, severity: rule.severity, title: told.title,
                                                detail: told.detail, suggestion: told.suggestion,
                                                subject: made.subject, evidence: line)
                }
                if findings[finding.id] == nil { findings[finding.id] = finding }
            }
        }
        // Alloy Frame Generation paused itself (its own lines in the game's log): said, with how often and why.
        if let pauses = AlloyFrameGeneration.pauses(in: allLines) {
            let f = AlloyFrameGeneration.pauseFinding(pauses)
            findings[f.id] = f
        }
        // Steam was asked to start the game and none appeared within a minute (Alloy's own line in the run's log).
        if let f = SteamHandOff.waitingFinding(in: allLines) { findings[f.id] = f }
        // A .NET program stopped at a part Wine Mono doesn't have (Mono's own stack lines).
        if let f = monoMissingPart(allLines) { findings[f.id] = f }
        // DirectX 12 asked for on a path without it, and no DirectX 11 device after: the game's own error box never
        // reaches the log, so this is the only sign (DirectX12Request).
        if requestedGraphics?.runsDirectX12 != true, findings.values.allSatisfy({ $0.kind != .directX12Unsupported }),
           DirectX12Request.unmet(in: log.split(whereSeparator: \.isNewline)) {
            var f = DiagnosticFinding(kind: .directX12Unsupported, severity: .warning,
                                      title: "The game asked for DirectX 12, which this graphics path doesn't have",
                                      detail: "It tried to start with DirectX 12 and made no DirectX 11 device instead, so it can't run this way. Its own error message, if it showed one, doesn't reach this log.",
                                      suggestion: "Switch the game to D3DMetal, Apple's DirectX 12 layer. If it isn't on this Mac yet, add it from Apple's Game Porting Toolkit.",
                                      subject: "dx12", evidence: log.split(whereSeparator: \.isNewline).last(where: { DirectX12Request.isRequest(String($0)) }).map(String.init))
            f.fixes = [.addD3DMetal]
            findings[f.id] = f
        }
        // DXMT's own Direct3D 12 (Alloy Game Engine DirectX 1–12, the test engine) was asked for a device and couldn't make one.
        if findings.values.allSatisfy({ $0.kind != .directX12Unsupported }),
           let line = log.split(whereSeparator: \.isNewline).last(where: { $0.contains(DirectX12Request.dxmtD3D12DeviceFailed) }) {
            let f = DiagnosticFinding(kind: .directX12Unsupported, severity: .warning,
                                      title: "Alloy's engine couldn't start this game with DirectX 12",
                                      detail: "The game asked for a DirectX 12 device and Alloy's engine couldn't make one. DirectX 12 on Alloy's engine is experimental, so some games don't run with it yet.",
                                      suggestion: "Switch the game to D3DMetal, Apple's DirectX 12 layer.",
                                      subject: "dx12-dxmt", evidence: String(line))
            findings[f.id] = f
        }
        // Wine also logs failed large allocations that a game recovers from; after a clean exit they meant nothing.
        if exitState == .exited(code: 0) { findings = findings.filter { $0.value.kind != .outOfMemory } }
        // A specific explanation replaces the general "crashed" one for the same crash.
        if findings.values.contains(where: { [.illegalInstruction, .outOfMemory, .graphicsDeviceLost].contains($0.kind) }) {
            findings = findings.filter { $0.value.kind != .crash }
        }
        if let backend = requestedGraphics, let f = GraphicsVerifier.verify(backend: backend, log: log) {
            findings[f.id] = f
        }
        // DirectX 12 ran on Alloy's engine. Compatibility mode only changes how DirectX 9 to 11 run on this engine
        // (DirectX12Request), so it can't help a DirectX 12 problem and isn't offered; D3DMetal, the other DirectX 12
        // path, is. Games that pick DirectX 12 in their own settings can also be switched to Alloy's DirectX 11 there.
        let programLines = log.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("[Alloy]") }
        let ranAlloyDX12 = programLines.contains { $0.contains(DirectX12Request.dxmtMadeD3D12Device) }
        if ranAlloyDX12 {
            for (id, var f) in findings where f.fixes.contains(.compatibilityMode) || f.kind == .crash {
                f.fixes.removeAll { $0 == .compatibilityMode }
                if !f.fixes.contains(.addD3DMetal) { f.fixes.append(.addD3DMetal) }
                if f.kind == .crash {
                    f.suggestion += " This game ran DirectX 12 on Alloy's engine, which is still experimental: if the game has a DirectX 12 option in its own graphics settings, turning it off runs the game on Alloy's DirectX 11, or try D3DMetal."
                }
                findings[id] = f
            }
            if let backend = requestedGraphics, backend.isCompatibilityMode {
                findings = findings.filter { $0.value.kind != .graphicsBackendNotConfirmed }
                let f = DiagnosticFinding(kind: .graphicsBackendConfirmed, severity: .info,
                    title: "DirectX 12 ran on Alloy's engine",
                    detail: "Compatibility mode changes only how DirectX 9, 10 and 11 run. This game used DirectX 12, which ran on Alloy's engine as it does without Compatibility mode.",
                    suggestion: "Switch the game back to Alloy Engine, or try D3DMetal for DirectX 12.",
                    subject: "dx12-alloy", evidence: DirectX12Request.dxmtMadeD3D12Device)
                findings[f.id] = f
            }
        }
        if case .exited(let code) = exitState, code != 0 {
            // Notes such as "Alloy Engine confirmed active" aren't problems: with only those, the exit is still
            // unexplained (Little Nightmares Enhanced Edition got "See the other problems" and no fix).
            let unexplained = findings.values.allSatisfy { $0.severity == .info }
            var f = DiagnosticFinding(kind: .nonZeroExit, severity: unexplained ? .warning : .info,
                                      title: "The game closed with an error (code \(code))",
                                      detail: "The game ended by itself and reported a problem, but its log has no error Alloy recognises.",
                                      suggestion: unexplained
                                        ? (ranAlloyDX12
                                            ? "Unreal Engine games can run DirectX 11 instead: click Use DirectX 11. Otherwise try D3DMetal for DirectX 12, or turn off DirectX 12 in the game's own graphics settings if it has that option. If that doesn't help, turn on Verbose logging in Advanced → Settings and start the game again, so the log says more."
                                            : "Try Compatibility mode. If that doesn't help, turn on Verbose logging in Advanced → Settings and start the game again, so the log says more.")
                                        : "See the other problems for the likely cause.",
                                      subject: "\(code)", evidence: nil)
            if unexplained { f.fixes = ranAlloyDX12 ? [.forceDX11, .addD3DMetal] : [.letGameChooseDirectX, .compatibilityMode] }
            if unexplained, let meaning = exitCodeMeaning(code) {
                f.detail = meaning.detail
                f.fixes = meaning.fixes + f.fixes
            }
            findings[f.id] = f
        }
        return findings.values.sorted {
            $0.severity != $1.severity ? $0.severity > $1.severity : $0.title < $1.title
        }
    }

    /// A Vulkan-only game (`GameTraits.vulkanOnly`): the graphics backend setting doesn't apply to it.
    public static let vulkanFinding = DiagnosticFinding(
        kind: .graphicsBackendConfirmed, severity: .info, title: "Vulkan game: runs through MoltenVK",
        detail: "This game draws with Vulkan, not DirectX. On a Mac, Vulkan goes through MoltenVK whichever graphics backend is chosen, so Alloy's engine and D3DMetal make no difference to it.",
        suggestion: "Some Vulkan games need features MoltenVK doesn't fully have yet. If the game closes at start, a diagnostic report helps.",
        subject: "vulkan", evidence: nil)

    /// What a finished run shows: the log's findings, and for a Steam game started without Steam that closed with an
    /// error within a minute, that as the likely cause (the game's own message box never reaches the log).
    public static func afterRun(game: Game, log: String, state: LaunchState, ranFor: TimeInterval,
                                requestedGraphics: GraphicsBackendKind?, prefix: WinePrefix? = nil,
                                expectsEngineOutput: Bool = false, vulkanOnly: Bool = false,
                                runtime: WineRuntime? = nil, traits: GameTraits? = nil,
                                displayPixels: (width: Int, height: Int)? = nil, steamOverlay: Bool = false,
                                stuckThreads: (([String]) -> String?)? = nil) -> [DiagnosticFinding] {
        var found = analyze(log: log, exitState: state, requestedGraphics: requestedGraphics)
        // A lock wait the game never came out of, with Steam's overlay in it: said first, with the switch.
        if steamOverlay, log.contains(FreezeCapture.trigger) {
            let lines = log.split(whereSeparator: \.isNewline).map(String.init)
            if let f = SteamOverlay.stuckFinding(threads: (stuckThreads ?? { FreezeCapture.stuckThreads(inLog: $0) })(lines)) {
                found.insert(f, at: 0)
            }
        }
        if let displayPixels, let big = oversizedPicture(log: log, factor: game.graphics.metalFXSpatialFactor, displayPixels: displayPixels) {
            found.append(big)
        }
        if let runtime { found = environmentFindings(found, runtime: runtime) }
        // A Vulkan game never uses the chosen DirectX path, so "requested, not confirmed" would only mislead.
        if vulkanOnly {
            found.removeAll { [.graphicsBackendConfirmed, .graphicsBackendNotConfirmed].contains($0.kind) }
            found.append(vulkanFinding)
        }
        if let prefix, let crash = UnrealCrash.latest(in: prefix, since: Date().addingTimeInterval(-ranFor - 5)) {
            let dx12 = requestedGraphics == .dxmt && DirectX12Request.ranOnAlloyEngine(log: log)
            found.insert(UnrealCrash.finding(crash, ranDX12OnAlloy: dx12), at: 0)
        }
        if let stuck = stuckAtStart(log: log, runningFor: ranFor, expectsEngineOutput: expectsEngineOutput) { found.insert(stuck, at: 0) }
        // A store's launcher that stays open draws its main window itself; the line is about one helper window (Epic's
        // download manager, 17 Dec: 12 minutes at 30 FPS, signed in, library showing, and a warning that the picture
        // "can't reach its window" with a button that changes how the launcher starts).
        if GameStore.store(for: game) != nil, let i = found.firstIndex(where: { $0.subject == "cross-process-swapchain" }) {
            found[i].severity = .info
            found[i].title = "One of the launcher's small windows may have stayed empty"
            found[i].detail = "The launcher drew one helper window (a pop-up such as a download manager) from a separate process, which Alloy's engine can't show yet. The launcher's main window isn't affected."
            found[i].suggestion = "Nothing to do if the launcher itself shows its picture. If its main window is empty, send a report."
            found[i].fixes = []
        }
        // An installer step that ended with Windows Installer's 1603 right where Wine says no .NET is there: steps
        // written in .NET (WiX's managed actions) can't run without it. Epic's self-update stopped this way twice
        // (17 Dec) and the launcher never came back. That .NET is what the step wanted is likely, not proven.
        if log.contains("returned 1603"), log.contains("err:mscoree:"), prefix.map({ !WineMono.isInstalled(in: $0) }) ?? true,
           !found.contains(where: { $0.subject == "message-dotnet" }) {
            var f = DiagnosticFinding(kind: .gameMessage, severity: .warning,
                title: "An installer step failed, and .NET isn't in this environment",
                detail: "Windows Installer stopped with error 1603 while \(game.name) was installing or updating something, and Wine reported beside it that no .NET runtime was found. Installer steps written in .NET can't run without one, and the program often closes and doesn't come back.",
                suggestion: "Click Install .NET (Wine Mono, \(WineMono.approximateMegabytes) MB from WineHQ), then start \(game.name) again.",
                subject: "installer-dotnet", evidence: nil)
            f.fixes = [.installDotNet]
            found.insert(f, at: 0)
        }
        // "Turn on AVX" helps nobody whose game already has it on (Battlefield: Bad Company 2, 17 Dec).
        if game.graphics.advertiseAVX, let i = found.firstIndex(where: { $0.subject == "illegal-instruction" }) {
            found[i].detail = "The game used a processor instruction this Mac doesn't have, even through Rosetta 2. AVX is already on for this game, so it is something else: AVX-512, or an instruction a copy protection or an old 32-bit program uses."
            found[i].suggestion = "There is no setting for this in Alloy. Check for a newer version of the game, and send a report so the instruction can be looked up."
            found[i].fixes = []
        }
        // A Microsoft Store / Xbox build stops whatever the graphics: Compatibility mode isn't the cause there.
        if !found.contains(where: { $0.subject == GamingRuntime.finding.subject }),
           let misfit = compatibilityModeMisfit(traits: traits, backend: requestedGraphics, state: state, ranFor: ranFor, log: log) {
            // Said once: the general "The game crashed" for the same line goes.
            if misfit.subject == "compatibility-crash" { found.removeAll { $0.kind == .crash && $0.evidence == misfit.evidence } }
            found.insert(misfit, at: 0)
        }
        // A mod file in the game's folder that showed an error and ended the game: named first, above the box's text.
        let modFiles = ModLoaderDLLs.stoppedTheStart(log: log, ranFor: ranFor)
        if !modFiles.isEmpty { found.insert(ModLoaderDLLs.finding(gameName: game.name, files: modFiles), at: 0) }
        let failed: Bool
        switch state {
        case .exited(let code): failed = code != 0
        case .failed: failed = true
        default: failed = false
        }
        // A Steam game restarting itself through Steam (SteamAPI_RestartAppIfNecessary) quits with code 0, not an error.
        // Only within seconds: nobody plays a game for under 20 seconds and quits it themselves. A Source 2 game takes
        // longer and says so as it leaves (Deadlock: "CSteam3Client::Shutdown" after 28 seconds, code 0).
        let quitAtOnce = (state == .exited(code: 0) || state == .closed)
            && (ranFor < 20 || (ranFor < 60 && log.contains("CSteam3Client::Shutdown")))
        // A GOG copy carries a stand-in for Steam's library, and says so in the log: Steam is not what it lacks.
        let gogCopy = log.contains("[GalaxySteamWrapper]")
        if failed || quitAtOnce, ranFor < 60, !gogCopy, GameStore.store(for: game) == nil,
           let store = preflight(game: game, runtime: nil, prefix: nil)
               .first(where: { $0.subject == "steamlibrary" || $0.subject == "ubisoftconnect" }) {
            var likely = store
            let name = store.subject == "steamlibrary" ? "Steam" : "Ubisoft Connect"
            // When the run already says why it ended, that comes first and the store is only a "may also": the game's
            // own words (Unreal's crash file, a message box Alloy recognises), or a crash once the game had been
            // running for half a minute (Sekiro: opened, then crashed on a click in its settings).
            let ownWords = ["modloader", "compatibility-dx12", "compatibility-crash", "unrealcrash", "message-dx11", "message-dx12", "message-graphics", "message-vc", "message-dotnet", "mono-notimplemented", "xbox-gaming-runtime"]
            let saysWhy = found.contains { ownWords.contains($0.subject) }
                || (ranFor >= 30 && found.contains { $0.kind == .crash && $0.severity == .error })
            if saysWhy {
                likely.severity = .warning
                likely.title = "May also need \(name) running"
                let afterCauses = found.lastIndex(where: { $0.severity == .error || ownWords.contains($0.subject) }).map { $0 + 1 } ?? 0
                found.insert(likely, at: afterCauses)
            } else {
                likely.severity = .error
                likely.title = "Probably needs \(name) running"
                found.insert(likely, at: 0)
            }
        }
        return found
    }

    /// A DirectX 12 game (or an Unreal Engine one, which draws with DirectX 11 or 12) that ended within a minute in
    /// Compatibility mode: OpenGL has no DirectX 12, and Unreal shows only "Fatal error!" there (Returnal, Assassin's
    /// Creed Black Flag Resynced and Forza Horizon 5 on 17 Dec, each left on OpenGL with nothing saying why).
    ///
    /// Also any DirectX 11 or 12 game that crashed in Compatibility mode, however long it ran, as the log shows it: a
    /// crash line after WineD3D's "Using the OpenGL renderer". Anno 117 (c0000409 after 1 min 35 s), Metaphor:
    /// ReFantazio (a page fault) and Final Fantasy XV were Steam entries left on Compatibility mode (21 Dec reports), and
    /// the minute limit and the need for the game's files let all three end with nothing said. Without the game's
    /// files, the start line's -dx11 / -dx12 or a request for DirectX 12 in the log says it is a modern DirectX game.
    public static func compatibilityModeMisfit(traits: GameTraits?, backend: GraphicsBackendKind?, state: LaunchState,
                                               ranFor: TimeInterval, log: String = "") -> DiagnosticFinding? {
        guard backend?.isCompatibilityMode == true, traits?.vulkanOnly != true else { return nil }
        switch state {
        case .running, .idle: return nil
        default: break
        }
        let usage = traits?.usage ?? []
        let lines = log.split(whereSeparator: \.isNewline)
        let wantsDX12 = usage.contains(.d3d12) || traits?.isUnreal == true || DirectX12Request.unmet(in: lines)
        let modern = wantsDX12 || usage.contains(.d3d11) || startsWithModernDirectX(log)
        let crash = crashOnWineD3D(lines)
        if wantsDX12, traits != nil, ranFor < 60 || crash != nil {
            let only12 = DirectXUsage.onlyDirectX12(usage)
            let ended = crash != nil ? "crashed there" : "closed within a minute"
            var finding = DiagnosticFinding(kind: .directX12Unsupported, severity: .error,
                title: only12 ? "This game needs DirectX 12, which Compatibility mode doesn't have" : "This game is in Compatibility mode, which has no DirectX 12",
                detail: "The game is set to Compatibility mode (WineD3D on OpenGL). \(only12 ? "It only draws with DirectX 12" : "It draws with DirectX 12 when it can"), and that path stops at DirectX 11, so the game \(ended).",
                suggestion: "Click Use Alloy's Engine and start it again. If it doesn't run well there, D3DMetal is the other way to run DirectX 12 (Add D3DMetal on the game's page).",
                subject: "compatibility-dx12", evidence: crash)
            finding.fixes = [.leaveCompatibilityMode, .addD3DMetal]
            return finding
        }
        guard modern, let crash else { return nil }
        var finding = DiagnosticFinding(kind: .crash, severity: .error,
            title: "The game crashed in Compatibility mode",
            detail: "The game is set to Compatibility mode (WineD3D on OpenGL), the older and slower way Alloy runs DirectX. It is a DirectX 11 or 12 game, and it crashed there. Compatibility mode is meant for games that don't work on Alloy's engine.",
            suggestion: "Click Use Alloy's Engine and start it again. If the game runs worse there, you can turn Compatibility mode back on from the game's page.",
            subject: "compatibility-crash", evidence: crash)
        finding.fixes = [.leaveCompatibilityMode]
        return finding
    }

    /// The first crash line after WineD3D said it was drawing ("Using the OpenGL renderer"): a program crashed while
    /// Compatibility mode was in use.
    static func crashOnWineD3D<S: Sequence>(_ lines: S) -> String? where S.Element: StringProtocol {
        let crash = regex(crashPattern)
        var onOpenGL = false
        for line in lines {
            let text = String(line)
            if text.contains("wined3d_dll_init Using the OpenGL renderer") { onOpenGL = true; continue }
            guard onOpenGL, !text.hasPrefix("[Alloy]"),
                  crash.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { continue }
            return text
        }
        return nil
    }

    /// Alloy's start line asks the game for DirectX 11 or 12 (Use DirectX 11, or the game's own -dx12): it has them.
    static func startsWithModernDirectX(_ log: String) -> Bool {
        guard let start = log.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("[Alloy] Starting ") }) else { return false }
        return start.split(separator: " ").contains { ["-dx11", "-dx12", "-d3d11", "-d3d12"].contains($0.lowercased()) }
    }

    /// The lowest macOS the engine's D3DMetal says it runs on; nil without D3DMetal or when its file doesn't say.
    static func d3dMetalMinimumMacOS(for runtime: WineRuntime, fileManager: FileManager = .default) -> (major: Int, minor: Int)? {
        let companion = D3DMetalCompanion.location(forEngineRoot: runtime.root)
        let places = [companion.appendingPathComponent("lib/external"), runtime.root.appendingPathComponent("lib/external")]
        for place in places {
            for binary in ["D3DMetal.framework/Versions/A/D3DMetal", "D3DMetal.framework/D3DMetal"] {
                let file = place.appendingPathComponent(binary)
                if fileManager.fileExists(atPath: file.path), let v = MachOInspector.minimumMacOS(of: file) { return v }
            }
        }
        return nil
    }

    /// Engine files that exist for 64-bit programs only.
    static let sixtyFourBitOnly: Set<String> = ["wow64.dll", "wow64cpu.dll", "wow64win.dll", "vcruntime140_1.dll", "nvapi64.dll",
                                                "nvngx.dll", "amd_fidelityfx_dx12.dll", "sl.interposer.dll"]

    /// "Missing DLL: bcrypt.dll" for a file the engine itself provides isn't a file to go looking for: the
    /// environment lacks its copy, because its setup was cut short (`WinePrefix.isIncomplete`). Said so, with Repair.
    public static func environmentFindings(_ found: [DiagnosticFinding], runtime: WineRuntime,
                                           fileManager: FileManager = .default,
                                           system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> [DiagnosticFinding] {
        let lib = runtime.wineBinary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/wine")
        func engineHas(_ dll: String, in folder: String) -> Bool {
            fileManager.fileExists(atPath: lib.appendingPathComponent(folder).appendingPathComponent(dll).path)
        }
        func engineHas(_ dll: String) -> Bool { engineHas(dll, in: "x86_64-windows") || engineHas(dll, in: "i386-windows") }
        var out: [DiagnosticFinding] = []
        for finding in found {
            // D3DMetal that wouldn't load: said with the reason when its own file gives one.
            if finding.kind == .runtimeBroken, finding.subject == "d3dmetal-load" {
                var said = finding
                if let needs = d3dMetalMinimumMacOS(for: runtime, fileManager: fileManager),
                   needs.major > system.majorVersion || (needs.major == system.majorVersion && needs.minor > system.minorVersion) {
                    said.detail = "The game was set to Apple’s D3DMetal, and D3DMetal’s own files failed to load before the game could draw anything. The D3DMetal added to Alloy is built for macOS \(needs.major).\(needs.minor) or later, and this Mac has macOS \(system.majorVersion).\(system.minorVersion)."
                    said.suggestion = "Switch the game back to Alloy’s engine (Graphics on the game’s page). To use D3DMetal, update macOS, or add D3DMetal again in Setup from a Game Porting Toolkit made for your macOS."
                }
                out.append(said)
                continue
            }
            // macOS 14: Alloy leaves the engine's Direct3D 12 out (`DirectX12OnAlloy`), so a DirectX 12-only game
            // stops at d3d12.dll. That is not a missing file to go looking for.
            if finding.kind == .missingDLL, ["d3d12.dll", "d3d12core.dll"].contains(finding.subject.lowercased()),
               runtime.hasDXMTD3D12, !DirectX12OnAlloy.systemAllows(system) {
                guard !out.contains(where: { $0.kind == .directX12Unsupported && $0.subject == "macos14" }) else { continue }
                var needs = DiagnosticFinding(kind: .directX12Unsupported, severity: .error,
                    title: DirectX12OnAlloy.needsNewerMacOS,
                    detail: "This game only runs with DirectX 12. DirectX 12 on Alloy’s engine uses a part of macOS that arrived in macOS \(DirectX12OnAlloy.minimumMacOS), so on this macOS Alloy leaves it out and the game can’t start. DirectX 10 and 11 games are not affected.",
                    suggestion: "Update macOS to \(DirectX12OnAlloy.minimumMacOS) or later if your Mac can. Otherwise run the game with Apple’s D3DMetal (Add D3DMetal in Setup).",
                    subject: "macos14", evidence: finding.evidence)
                needs.fixes = [.addD3DMetal]
                out.append(needs)
                continue
            }
            guard finding.kind == .missingDLL, engineHas(finding.subject) else { out.append(finding); continue }
            // The engine itself has lost files: it holds this one for 64-bit programs but not for 32-bit ones, though
            // Wine builds it for both (17 Dec: an engine with 62 of its 32-bit files gone, Steam stopped at
            // PSAPI.DLL, and deleting and reinstalling Steam changed nothing). Repairing the environment copies
            // from the engine, so it can't bring the file back; the engine has to be installed again.
            if engineHas(finding.subject, in: "x86_64-windows"), !engineHas(finding.subject, in: "i386-windows"),
               !sixtyFourBitOnly.contains(finding.subject.lowercased()) {
                guard !out.contains(where: { $0.kind == .runtimeBroken && $0.subject == "engine-files" }) else { continue }
                var broken = DiagnosticFinding(kind: .runtimeBroken, severity: .error,
                    title: "The game engine on this Mac is missing files",
                    detail: "The program needs \(finding.subject). Alloy’s engine comes with that file, but this Mac’s copy of the engine no longer has it for 32-bit programs, so the engine’s own files are incomplete. Reinstalling the game or the store app doesn’t change that.",
                    suggestion: "Install the engine again: quit Alloy, open ~/Library/Application Support/Alloy/Runtimes in Finder (Go › Go to Folder) and move the engine’s folder to the Trash, then open Alloy and let it install the engine. Your games, saves and settings are kept elsewhere and stay. If you added D3DMetal, add it again afterwards.",
                    subject: "engine-files", evidence: finding.evidence)
                broken.fixes = []
                out.append(broken)
                continue
            }
            guard !out.contains(where: { $0.kind == .environmentIncomplete }) else { continue }
            var repaired = DiagnosticFinding(kind: .environmentIncomplete, severity: .error,
                title: "This environment is missing Windows files",
                detail: "The game needs \(finding.subject), a Windows file Alloy's engine provides, and this game's environment has no copy of it. That happens when the environment's first setup was interrupted (Alloy was quit, or the Mac slept, while it said “Setting up”).",
                suggestion: "Click Repair This Environment. Alloy fills in the missing files, which takes about a minute, and your games and saves there stay as they are.",
                subject: "files", evidence: finding.evidence)
            repaired.fixes = [.repairEnvironment]
            out.append(repaired)
        }
        return out
    }

    /// A game that has written nothing at all for this long since Alloy started it is stuck before it got going.
    public static let silentStartLimit: TimeInterval = 90

    /// Hogwarts Legacy (16 Dec 2026, M1 Max): started directly while Steam was open, then nothing, not even the first
    /// line the graphics engine prints as it loads. The player gave up and the report had no findings. Such a start
    /// is held up in Wine itself, most often by another program in the same environment, so the fix is to stop
    /// everything there and start again.
    /// Only for games whose silence means something: a DirectX 11 or 12 game on Alloy's engine always gets lines
    /// from the engine as it loads, while many other games write nothing at all while they run fine.
    public static func stuckAtStart(log: String, runningFor: TimeInterval, expectsEngineOutput: Bool) -> DiagnosticFinding? {
        guard expectsEngineOutput, runningFor >= silentStartLimit else { return nil }
        let quiet = log.split(whereSeparator: \.isNewline).allSatisfy {
            // Without the session log's time stamp ("[   0.01s] ").
            let line = String($0).replacingOccurrences(of: #"^\[\s*[0-9.]+s\]\s*"#, with: "", options: .regularExpression)
            return line.hasPrefix("[Alloy]") || line.hasPrefix("msync:") || line.hasPrefix("sandbox_extension_issue_file_to_process")
                || line.contains(":err:kerberos:") || line.contains(":err:ntoskrnl:")
        }
        guard quiet else { return nil }
        let minutes = Int(runningFor / 60)
        var finding = DiagnosticFinding(kind: .freeze, severity: .error, title: "The game never got going",
            detail: "Alloy started it \(minutes >= 2 ? "\(minutes) minutes" : "over a minute") ago, but it hasn't written anything since, not even the first line games write when their graphics load. It's stuck before it started, which usually means something else in the same environment is holding Wine up, such as Steam updating itself or a program that crashed earlier.",
            suggestion: "Click Stop Everything in This Environment, then start the game again. If it gets stuck again, send a report.",
            subject: "silentstart", evidence: nil)
        finding.fixes = [.stopEnvironment]
        return finding
    }

    /// Whether Alloy's engine prints lines as the game loads its graphics (see `stuckAtStart`).
    public static func expectsEngineOutput(_ game: Game, traits: GameTraits?) -> Bool {
        game.graphics.backend == .dxmt && !(traits?.usage.intersection([.d3d11, .d3d12]).isEmpty ?? true)
    }

    /// Context checks that do not need a log.
    public static func preflight(game: Game, runtime: WineRuntime?, prefix: WinePrefix?) -> [DiagnosticFinding] {
        var result: [DiagnosticFinding] = []
        if runtime == nil {
            result.append(DiagnosticFinding(kind: .runtimeMissing, severity: .error, title: "No Wine runtime selected",
                detail: "Alloy could not find a usable Wine installation.",
                suggestion: RuntimeInstallGuide.summary, subject: "runtime", evidence: nil))
        }
        // Another Wine found on this Mac (Homebrew's, or a Wine app's) runs the game, not Alloy's engine: none of
        // Alloy's fixes or its DirectX engine are in it, and an old one can't run 32-bit games on a current macOS
        // (17 Dec: a 2005 game on Homebrew's Wine 7.7, gone after 6 seconds with code 105, and the advice shown was
        // Compatibility mode, which it was already in).
        if let runtime, ForeignWine.isOne(runtime) {
            var finding = DiagnosticFinding(kind: .runtimeLimitation, severity: .warning,
                title: "This game runs on another Wine, not Alloy's engine",
                detail: "Alloy is starting it with \(ForeignWine.name(runtime)), which was already on this Mac. That Wine has none of Alloy's fixes and no Alloy DirectX engine\(ForeignWine.isOldFor32Bit(runtime) ? ", and a Wine this old can't run 32-bit games on current macOS" : "").",
                suggestion: "Click Install the Game Engine…. Once Alloy's engine is installed, choose it under Engine on the game's page if the game still shows the other Wine.",
                subject: "foreignwine", evidence: nil)
            finding.fixes = [.openSetup]
            result.append(finding)
        }
        do { try ExecutableValidator.validate(game) } catch let error as AlloyError {
            let kind: DiagnosticFinding.Kind
            if case .unsupportedExecutableArchitecture = error { kind = .unsupportedArchitecture } else { kind = .badPath }
            result.append(DiagnosticFinding(kind: kind, severity: .error, title: "Executable problem",
                detail: error.errorDescription ?? "\(error)",
                suggestion: "Edit the game and choose its main .exe again.", subject: "exe", evidence: nil))
        } catch {}
        // Windows programs commonly fail beyond MAX_PATH (260); Z:\ plus the Unix path is what they see.
        if game.executableURL.path.count + 3 > 240 {
            result.append(DiagnosticFinding(kind: .badPath, severity: .warning, title: "Path may be too long for Windows",
                detail: "The executable path is \(game.executableURL.path.count + 3) characters as Windows sees it; many programs fail above 260.",
                suggestion: "Move the game to a shorter folder, for example inside the environment's C: drive.", subject: "pathlength", evidence: nil))
        }
        if let prefix, !prefix.isInitialized() {
            result.append(DiagnosticFinding(kind: .badPath, severity: .warning, title: "Prefix not initialised",
                detail: "\(prefix.name) has not been set up yet.",
                suggestion: "Start the game: Alloy sets the environment up first.", subject: "prefix", evidence: nil))
        }
        if let prefix, prefix.isInitialized(), VisualCppRuntime.installedVersion(.x64, in: prefix) == nil,
           VisualCppRuntime.gameShipsInstaller(game) {
            result.append(DiagnosticFinding(kind: .missingRuntimeComponent, severity: .warning,
                title: "Visual C++ runtime not installed",
                detail: "This game comes with Microsoft's Visual C++ installer, so it most likely needs the runtime (games then ask for “Visual C++” or report a missing MSVCP140.dll). \(prefix.name) does not have it yet.",
                suggestion: VisualCppRuntime.canInstall(in: prefix)
                    ? "Click Install Visual C++ on the game page. Alloy downloads it from Microsoft and installs it in this environment."
                    : "\(prefix.name) cannot run 32-bit programs, which Microsoft's installer needs. Use a new environment for this game, then install Visual C++ there.",
                subject: "vcruntime", evidence: nil))
        }
        if let runtime, let store = GameStore.store(for: game) {
            for (i, problem) in store.missingRequirements(in: runtime).enumerated() {
                result.append(DiagnosticFinding(kind: .runtimeLimitation, severity: .warning, title: "\(store.displayName) will not fully work on this runtime",
                    detail: problem,
                    suggestion: store == .steam
                        ? "Pick a runtime that has the Steam web helper fix and GnuTLS (Alloy's patched runtimes), or run scripts/patch-wine-runtime.sh on this one."
                        : "Pick a runtime built with GnuTLS, such as Alloy's game engine.",
                    subject: "\(store.rawValue)\(i)", evidence: nil))
            }
        }
        // A game's own program inside a Steam library (often another app's bottle) started directly: Steam isn't running
        // beside it, and most Steam games then close within seconds ("Steam Client not active", or no message at all).
        // Copied out of a Steam library (another folder or drive), the program still links to Steam's library.
        let inLibrary = SteamLibrary.isInSteamLibrary(game.executableURL)
        // A GOG copy outside a Steam library links to a stand-in for Steam's library (GOG's own): it needs no Steam.
        let gogCopy = !inLibrary && SteamLibrary.isGOGCopy(game.executableURL)
        if GameStore.store(for: game) == nil, !gogCopy, inLibrary || SteamLibrary.linksToSteam(game.executableURL) {
            let crossOver = SteamLibrary.isInCrossOverBottle(game.executableURL)
            // The Steam that installed it is right there: one click starts the game through it.
            let ownSteam = inLibrary && !crossOver && SteamLibrary.steamEntry(forProgram: game.executableURL) != nil
            var steamFinding = DiagnosticFinding(kind: .storeRequired, severity: inLibrary ? .warning : .info,
                title: inLibrary ? "This Steam game starts without Steam" : "This game may need Steam",
                detail: inLibrary
                    ? "\(game.executableURL.lastPathComponent) is in a Steam library, and Alloy starts it directly, so Steam isn't running beside it. Most Steam games then close within a few seconds, some with “Steam Client not active”."
                    : "\(game.executableURL.lastPathComponent) uses Steam's library (steam_api), and Alloy starts it directly, so Steam isn't running beside it. Games with Steam's copy protection then close within a few seconds; others run without it.",
                suggestion: ownSteam
                    ? "Click Start It Through Steam: Alloy then opens the Steam this game was installed with and has it start the game, signed in, the way Steam's own Play button does."
                    : crossOver
                    ? "Alloy can't use the Steam inside CrossOver. Install Steam in Alloy (Library → Install from Steam, Epic or Another Store), sign in and quit it, then click Find Steam Games in CrossOver in the same window: your CrossOver games are added to Steam in Alloy without downloading them again."
                    : "Install Steam in Alloy (Library → Install from Steam, Epic or Another Store), sign in, and start the game from Steam there. A game already on this Mac (from NotProton, Whisky or another Wine app) doesn't need downloading again: quit Steam in Alloy, then click Choose a Folder… in the same window and pick the other app's Steam folder or bottle. Games without Steam's copy protection can still run directly.",
                subject: "steamlibrary", evidence: nil)
            if ownSteam { steamFinding.fixes = [.startThroughSteam] }
            result.append(steamFinding)
        }
        // CrossOver's own steam.exe added as a game (players' reports): it runs in Alloy's environment, and what it
        // installs stays in CrossOver's bottle, where Alloy's library doesn't look.
        if GameStore.store(for: game) == .steam, SteamLibrary.isInCrossOverBottle(game.executableURL) {
            result.append(DiagnosticFinding(kind: .storeRequired, severity: .warning,
                title: "This is CrossOver's Steam",
                detail: "Alloy runs this steam.exe in its own environment. Games you install with it go into CrossOver's folder, which Alloy's library doesn't read, so they don't show in Alloy. When it quits, Alloy stops the helpers it leaves open here; CrossOver itself isn't touched.",
                suggestion: "Install Steam in Alloy (Library → Install from Steam, Epic or Another Store), sign in and quit it, then click Find Steam Games in CrossOver in the same window: the games you downloaded in CrossOver are added to Steam in Alloy without downloading them again.",
                subject: "crossover-steam", evidence: nil))
        }
        // A Ubisoft game's own program started directly: its Ubisoft Connect loader (uplay/upc) looks for Ubisoft
        // Connect, and without it the game closes within a minute, often with no message (Far Cry 5).
        if GameStore.store(for: game) == nil, !inLibrary,
           UbisoftConnectGame.needsConnect(executable: game.executableURL) {
            result.append(DiagnosticFinding(kind: .storeRequired, severity: .warning,
                title: "This Ubisoft game starts without Ubisoft Connect",
                detail: "\(game.executableURL.lastPathComponent) comes with Ubisoft Connect's loader, and Alloy starts it directly, so Ubisoft Connect isn't running beside it. Ubisoft games then close within a minute, often without a message.",
                suggestion: "Install Ubisoft Connect in Alloy (Library → Install from Steam, Epic or Another Store), sign in, and start the game from Ubisoft Connect there.",
                subject: "ubisoftconnect", evidence: nil))
        }
        // A Battle.net game's own program started directly (Diablo IV from a CrossOver bottle): it needs Battle.net running.
        if GameStore.store(for: game) == nil, !inLibrary, BattleNetGame.needsLauncher(executable: game.executableURL) {
            result.append(DiagnosticFinding(kind: .storeRequired, severity: .warning,
                title: "This Battle.net game starts without Battle.net",
                detail: "\(game.executableURL.lastPathComponent) is a Battle.net game, and Alloy starts it directly, so Battle.net isn't running beside it. Battle.net games then close at start or ask for Battle.net.",
                suggestion: "Install Battle.net in Alloy (Library → Install from Steam, Epic or Another Store), sign in, and start the game from Battle.net there.",
                subject: "battlenet", evidence: nil))
        }
        // An Epic game's own program started directly (Hogwarts Legacy from CrossOver's Epic bottle: "Epic should be installed").
        if GameStore.store(for: game) == nil, !inLibrary, EpicGame.needsLauncher(executable: game.executableURL) {
            result.append(DiagnosticFinding(kind: .storeRequired, severity: .warning,
                title: "This Epic game starts without the Epic Games Launcher",
                detail: "\(game.executableURL.lastPathComponent) was installed by the Epic Games Launcher, and Alloy starts it directly, so Epic isn't running beside it. Many Epic games then close at start or ask for Epic.",
                suggestion: SteamLibrary.isInCrossOverBottle(game.executableURL)
                    ? "Alloy can't use the Epic Games Launcher inside CrossOver. Install it in Alloy (Library → Install from Steam, Epic or Another Store), sign in, then install and start the game from Epic there."
                    : "Install the Epic Games Launcher in Alloy (Library → Install from Steam, Epic or Another Store), sign in, then install and start the game from Epic there.",
                subject: "epicgames", evidence: nil))
        }
        if let program = GameLauncherStub.realProgram(for: game) {
            result.append(GameLauncherStub.finding(for: game, program: program))
        }
        // A game on a drive macOS only reads (Windows' NTFS) can't write its settings, saves or shader cache beside
        // itself; many then close at start or show a black screen. Only the game's own folder is looked at.
        if GameStore.store(for: game) == nil, GameFolderAccess.isReadOnly(game.folder) {
            result.append(DiagnosticFinding(kind: .readOnlyGameFolder, severity: .warning,
                title: "The game's folder can't be written to",
                detail: "\(game.name) is on a drive or in a folder that macOS only reads. Drives formatted for Windows (NTFS) are read-only on a Mac. Many games write settings, saves or shader caches beside themselves and close at start or stay black when they can't.",
                suggestion: "Copy the game's folder to your Mac, or to a drive formatted as APFS or exFAT, then add it again from there.",
                subject: "gamefolder", evidence: nil))
        }
        // Store apps' folders hold no game; games started through a store are checked by their log instead.
        // A game a store starts is looked at in its own folder.
        let antiCheatFolder = GameStore.store(for: game) == nil ? game.folder
            : GameScanCache.scanned(game, in: prefix).map(\.folder).flatMap { $0.standardizedFileURL == game.folder.standardizedFileURL ? nil : $0 }
        let antiCheat = antiCheatFolder.map { AntiCheat.detect(in: $0) } ?? []
        if !antiCheat.isEmpty {
            result.append(DiagnosticFinding(kind: .antiCheat, severity: .info,
                title: "Online play may be refused: \(antiCheat.joined(separator: " and "))",
                detail: AntiCheat.explanation(for: antiCheat),
                suggestion: "Try the game's offline or single-player mode. If online play is refused, only the developer can allow it.",
                subject: "anticheat", evidence: nil))
        }
        return result
    }

    /// One-click fixes for what a game's own message says (`gameMessage`).
    /// Upscaling enlarges the picture by its factor whatever the game's own resolution is. A game left at the
    /// display's resolution with 3× makes a picture larger than the display has pixels (Deadlock, 17 Dec:
    /// 5184×3351 on a 3456×2234 display, 19 to 70 FPS): the extra pixels cost graphics time and are thrown away when
    /// the picture is shrunk to fit. The size is in the log only while Alloy frame generation is on.
    static func oversizedPicture(log: String, factor: Double?, displayPixels: (width: Int, height: Int)) -> DiagnosticFinding? {
        guard let factor, factor > 1, displayPixels.width > 0, displayPixels.height > 0 else { return nil }
        let size = try! NSRegularExpression(pattern: #"Frame generation: on for a ([0-9]+)x([0-9]+) picture"#)
        guard let m = size.matches(in: log, range: NSRange(log.startIndex..., in: log)).last,
              let w = Range(m.range(at: 1), in: log).flatMap({ Int(log[$0]) }),
              let h = Range(m.range(at: 2), in: log).flatMap({ Int(log[$0]) }),
              // A few pixels over (rounding, a title bar) is not this.
              Double(w) > Double(displayPixels.width) * 1.1 || Double(h) > Double(displayPixels.height) * 1.1 else { return nil }
        let name = MetalFXSpatialUpscaling.displayName(factor)
        return DiagnosticFinding(kind: .runtimeLimitation, severity: .warning,
            title: "Upscaling made the picture larger than your display",
            detail: "With Upscaling at \(name) the picture was \(w)×\(h), and this display has \(displayPixels.width)×\(displayPixels.height) pixels. The extra pixels cost graphics time and can't be shown, so the game runs slower for no gain.",
            suggestion: factor > 2 ? "Choose 2× under Upscaling on the game's page, or keep \(name) and lower the resolution in the game's own settings."
                                   : "Lower the resolution in the game's own settings, or turn Upscaling off on the game's page.",
            subject: "upscaling-oversized", evidence: "\(w)x\(h)")
    }

    static func messageFixes(_ subject: String) -> [DiagnosticFix] {
        switch subject {
        case "message-dx11": return [.letGameChooseDirectX, .addD3DMetal]
        case "message-dx12": return [.forceDX11, .addD3DMetal]
        case "message-graphics": return [.addD3DMetal]
        case "message-vc": return [.installVisualCpp]
        case "message-dotnet": return [.installDotNet]
        default: return []
        }
    }

    static func dllFixes(_ dll: String) -> [DiagnosticFix] {
        let name = dll.lowercased()
        if ["msvcp", "vcruntime", "msvcr", "vcomp", "concrt"].contains(where: name.hasPrefix) { return [.installVisualCpp] }
        if name == "mscoree.dll" { return [.installDotNet] }
        if name.hasPrefix("d3d12") { return [.forceDX11, .addD3DMetal] }
        return CustomDLLs.protected.contains(name) ? [] : [.addDLL]
    }

    static func dllSuggestion(_ dll: String) -> String {
        let name = dll.lowercased()
        if name.hasPrefix("msvcp") || name.hasPrefix("vcruntime") || name.hasPrefix("msvcr") || name.hasPrefix("concrt") {
            return "It comes with Microsoft's Visual C++ runtime. Click Install Visual C++: Alloy downloads it from Microsoft and installs it in this environment."
        }
        if name.hasPrefix("d3dx9") || name.hasPrefix("d3dx10") || name.hasPrefix("d3dx11") || name.hasPrefix("xinput1_") || name.hasPrefix("xaudio2_") || name.hasPrefix("d3dcompiler") {
            return "It's part of Microsoft's older DirectX runtime (June 2010). Many games ship its installer in a folder such as _CommonRedist or DirectX: run DXSETUP.exe from there with Install from Setup File or Package, in this game's environment."
        }
        if name == "mscoree.dll" {
            return "The game is a .NET program. Click Install .NET: Alloy installs Wine Mono, Wine's own .NET, from WineHQ."
        }
        if name.hasPrefix("d3d12") {
            return "The game needs DirectX 12 here. Unreal Engine games can usually use DirectX 11 instead; otherwise add Apple's D3DMetal."
        }
        return "Look in the game's folder for a redistributables folder (often _CommonRedist or Redist) with the installer that provides \(dll), and run it with Install from Setup File or Package in this game's environment. If you have the file itself from the program's maker, click Add DLL. Avoid DLL download websites: they often spread malware."
    }
}

/// Decides whether the requested graphics backend is actually in use, using evidence in the log.
public enum GraphicsVerifier {
    static let markers: [GraphicsBackendKind: [String]] = [
        .dxvk: ["info:  DXVK: v", "DXVK: v"],
        .d3dMetal: ["D3DMetal", "D3DM"],
        // DXVK prints "D3D11InternalCreateDevice: Maximum supported…", so this exact form is DXMT's.
        // DXMT's own Direct3D 12 (Alloy Game Engine DirectX 1–12, the test engine) announces its device the same way (patches/dxmt-main/0004).
        .dxmt: ["info:  Maximum supported feature level: ", "info:  " + DirectX12Request.dxmtMadeD3D12Device],
        .wined3dVulkan: ["Using the Vulkan renderer", "wined3d_adapter_vk"],
        .vkd3d: ["vkd3d:", "vkd3d-"],
        .wined3dOpenGL: ["Using the OpenGL renderer", "wined3d_adapter_gl"],
    ]

    public static func verify(backend: GraphicsBackendKind, log: String) -> DiagnosticFinding? {
        let markers = markers[backend] ?? []
        // Only lines produced by the program count, not Alloy's own "Starting ..." line with the environment.
        // Nor a line that says the path failed: "Failed to dlopen D3DMetal" names D3DMetal because it did not load
        // (two reports on 17 Dec said "D3DMetal confirmed active" on exactly that line).
        let programLog = log.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("[Alloy]") && !$0.contains("Failed to dlopen") }.joined(separator: "\n")
        if let hit = markers.first(where: { programLog.contains($0) }) {
            return DiagnosticFinding(kind: .graphicsBackendConfirmed, severity: .info,
                                     title: "\(backend.displayName) confirmed active",
                                     detail: "The log contains “\(hit)”.", suggestion: "", subject: backend.rawValue, evidence: hit)
        }
        return DiagnosticFinding(kind: .graphicsBackendNotConfirmed, severity: .info,
                                 title: "\(backend.displayName) requested, not confirmed",
                                 detail: "No log evidence shows this graphics path was used. Many games log nothing about their renderer, so this is not necessarily a problem.",
                                 suggestion: "Enable the Metal HUD to see the active Metal device, or use Verbose logging.",
                                 subject: backend.rawValue, evidence: nil)
    }
}

public enum RuntimeInstallGuide {
    public static let summary = "Install a free Wine build: download wine-devel or wine-staging (osx64) from github.com/Gcenx/macOS_Wine_builds/releases, extract it and move “Wine Devel.app” or “Wine Staging.app” to /Applications. These builds run under Rosetta 2. The Homebrew wine-stable cask was disabled on 2026-09-01."
}

/// Builds a redacted diagnostic report. It stays on the Mac unless the person sends it from Diagnostics.
public struct DiagnosticReport: Sendable {
    public var generatedAt = Date()
    public var system: [String: String]
    public var game: Game?
    public var runtime: WineRuntime?
    public var prefix: WinePrefix?
    public var state: LaunchState?
    public var findings: [DiagnosticFinding]
    public var logTail: [String]
    /// `PerformanceRecord` rows from the whole log, not only its tail.
    public var duringPlay: [String]
    /// What the run in the log was started with (its `graphicsNote` line), which the game's setting may no longer be.
    public var graphicsOfLoggedRun: String?

    /// Written to the log as a run starts, so a report made later can tell the run's graphics from the setting's.
    public static let graphicsNotePrefix = "Graphics: "
    public static func graphicsNote(_ backend: GraphicsBackendKind, runtime: WineRuntime? = nil) -> String {
        graphicsNotePrefix + backend.runLabel(on: runtime)
    }

    public init(game: Game?, runtime: WineRuntime?, prefix: WinePrefix?, state: LaunchState?,
                findings: [DiagnosticFinding], log: String, tailLines: Int = 400) {
        self.game = game
        self.runtime = runtime
        self.prefix = prefix
        self.state = state
        self.findings = findings
        let lines = log.split(whereSeparator: \.isNewline)
        self.duringPlay = PerformanceRecord.timeline(in: lines)
        let marker = "[Alloy] " + DiagnosticReport.graphicsNotePrefix
        self.graphicsOfLoggedRun = lines.last(where: { $0.contains(marker) }).flatMap { line in
            line.range(of: marker).map { String(line[$0.upperBound...]).trimmingCharacters(in: .whitespaces) }
        }
        // The rows have their own section.
        self.logTail = Array(DiagnosticReport.withoutRepeats(lines.filter { !$0.contains("[Alloy] " + PerformanceRecord.marker) }.map(String.init))
            .suffix(tailLines).map { LogRedactor.redact($0) })
        self.system = DiagnosticReport.systemInfo()
    }

    /// How many times a line may appear (numbers and addresses aside) before later copies are left out.
    public static let repeatsKept = 2
    /// How many frames of an event-log stack trace a report keeps.
    public static let stackFramesKept = 3

    /// What the game's own log says about its end, for a report: Unreal writes "Fatal error!" and "Unhandled
    /// Exception: EXCEPTION_ACCESS_VIOLATION reading address …" with a call stack there, and when the game sends
    /// crashes to its maker itself (Sentry) no crash folder is left for `UnrealCrash` to read. RuneScape: Dragonwilds
    /// (17 Dec) arrived with that in the attached log and nothing about it under Findings.
    public static func crashInGameLog(_ lines: [String], gameName: String) -> DiagnosticFinding? {
        guard let at = lines.lastIndex(where: { $0.contains("Unhandled Exception: ") || $0.contains("Fatal error: ") || $0.contains("Assertion failed: ") })
        else { return nil }
        func text(_ line: String) -> String {
            // "[2026.12.17-15.55.57:098][  3]LogSentrySdk: Error: Unhandled Exception: …" → "Unhandled Exception: …"
            for mark in ["Unhandled Exception: ", "Fatal error: ", "Assertion failed: "] {
                if let r = line.range(of: mark) { return String(line[r.lowerBound...]).trimmingCharacters(in: .whitespaces) }
            }
            return line
        }
        var detail = "\(gameName)'s own log ends with: “\(text(lines[at]))”."
        // The first frame of the call stack says whose code it was in.
        let frame = try! NSRegularExpression(pattern: #"0x[0-9A-Fa-f]+ ([A-Za-z0-9_.+-]+\.(?:exe|dll))!"#, options: .caseInsensitive)
        for line in lines[(at + 1)...].prefix(12) {
            let range = NSRange(line.startIndex..., in: line)
            guard let m = frame.firstMatch(in: line, range: range), let r = Range(m.range(at: 1), in: line) else { continue }
            let module = String(line[r])
            let engine = ["d3d12.dll", "d3d11.dll", "dxgi.dll", "winemetal.dll", "d3d10core.dll", "nvngx.dll"].contains(module.lowercased())
            detail += engine ? " The crash was inside \(module), part of the graphics engine." : " The crash was inside \(module)."
            break
        }
        return DiagnosticFinding(kind: .crash, severity: .error, title: "The game's own log records a crash", detail: detail,
                                 suggestion: "The game's log is attached to this report.", subject: "gamelog-crash", evidence: nil)
    }

    /// The log with repeats left out: each line, ignoring its numbers and addresses, is kept the first `repeatsKept`
    /// times, and a note says where and how many copies were left out. A game that fails the same way every frame
    /// otherwise fills the report's last 400 lines with copies, and the first error, the one that says why, is lost
    /// (Trailmakers: 400 lines of "Ignored (for causing prior/excessive GPU errors)"; Forza Horizon 6: the same three
    /// COM lines over and over). Alloy's own lines are always kept.
    public static func withoutRepeats(_ lines: [String]) -> [String] {
        var seen: [String: Int] = [:]
        var out: [String] = []
        var skipped = 0
        func flush() {
            guard skipped > 0 else { return }
            out.append("[Alloy] … \(skipped) repeated line\(skipped == 1 ? "" : "s") left out …")
            skipped = 0
        }
        var frames = 0
        for line in lines {
            // A .NET program's stack trace in Windows' event log, one line a frame: a game's crash reporter that
            // crashed itself filled 40 of a report's 60 lines with it (Resident Evil Requiem, 17 Dec), and the game's
            // own last lines were pushed out. The first frames say where; the rest are left out.
            if line.contains(#"err:eventlog:ReportEventW L"   at "#) {
                frames += 1
                if frames > stackFramesKept { skipped += 1; continue }
            } else {
                frames = 0
            }
            if !line.hasPrefix("[Alloy] ") {
                let key = line.replacingOccurrences(of: #"0x[0-9A-Fa-f]+|[0-9]+"#, with: "#", options: .regularExpression)
                let count = seen[key, default: 0]
                seen[key] = count + 1
                if count >= repeatsKept { skipped += 1; continue }
            }
            flush()
            out.append(line)
        }
        flush()
        return out
    }

    public static func systemInfo() -> [String: String] {
        let info = ProcessInfo.processInfo
        var arch = "unknown"
        #if arch(arm64)
        arch = "arm64"
        #elseif arch(x86_64)
        arch = "x86_64"
        #endif
        return [
            "macOS": info.operatingSystemVersionString,
            "Architecture": arch,
            "Physical memory": "\(info.physicalMemory / 1_073_741_824) GB",
            "Rosetta 2": FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime") ? "installed" : "not found",
        ]
    }

    public func markdown() -> String {
        var out = "# Alloy diagnostic report\n\nGenerated: \(ISO8601DateFormatter().string(from: generatedAt))\n\n## System\n"
        for key in system.keys.sorted() { out += "- \(key): \(system[key]!)\n" }
        if let game {
            out += "\n## Game\n- Name: \(LogRedactor.redact(game.name))\n- Executable: \(LogRedactor.redact(game.executableURL.path))\n"
            out += "- Arguments: \(LogRedactor.redact(ArgumentParser.join(game.arguments)))\n"
            out += "- Graphics (requested): \(game.graphics.backend.displayName), preset \(game.graphics.preset.displayName)\n"
            if let used = graphicsOfLoggedRun, used != game.graphics.backend.runLabel(on: runtime), used != game.graphics.backend.displayName {
                out += "- Graphics of the run in this log: \(used) (the setting was changed after it)\n"
            }
            out += "- Custom environment keys: \(game.environment.isEmpty ? "none" : game.environment.keys.sorted().joined(separator: ", "))\n"
        }
        if let runtime {
            out += "\n## Runtime\n- \(runtime.displayName)\n- Binary: \(LogRedactor.redact(runtime.wineBinary.path))\n"
            out += "- Architectures: \(runtime.architectures.map(\.rawValue).joined(separator: ", "))\n"
            out += "- MoltenVK: \(runtime.hasMoltenVK ? "yes" : "no"), D3DMetal: \(runtime.hasD3DMetal ? "yes" : "no")\n"
        }
        if let prefix {
            out += "\n## Prefix\n- \(LogRedactor.redact(prefix.name)) (\(prefix.origin.rawValue), \(prefix.architecture))\n- Path: \(LogRedactor.redact(prefix.path.path))\n"
        }
        if let state {
            out += "\n## Result\n- \(state.summary)\n"
            if state == .closed { out += "- The game ran behind a starter program that had already exited, so its own exit code isn't known. A crash shows under Findings.\n" }
        }
        if !duringPlay.isEmpty {
            out += "\n## During play\nEvery \(Int(PerformanceRecord.rowSpacing)) s, and when something changed sharply. FPS is measured only while metrics are shown.\n```\n"
            out += duringPlay.joined(separator: "\n") + "\n```\n"
        }
        out += "\n## Findings\n"
        if findings.isEmpty { out += "- None\n" }
        for f in findings {
            out += "- **[\(f.severity.rawValue)] \(LogRedactor.redact(f.title))**: \(LogRedactor.redact(f.detail))"
            if !f.suggestion.isEmpty { out += " Suggestion: \(LogRedactor.redact(f.suggestion))" }
            out += "\n"
        }
        out += "\n## Log (last \(logTail.count) lines, redacted, repeats left out)\n```\n\(logTail.joined(separator: "\n"))\n```\n"
        return out
    }

    public func write(to url: URL) throws {
        do { try markdown().write(to: url, atomically: true, encoding: .utf8) }
        catch { throw AlloyError.persistenceFailed(error.localizedDescription) }
    }
}
