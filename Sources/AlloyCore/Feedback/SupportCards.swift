import Foundation

/// A box in a conversation with Flake that offers to do something: show a setting, switch a game's engine, use
/// recommended settings, send diagnostics, update Alloy.
///
/// A card only describes the offer. Nothing changes on this Mac until the person clicks it, and Alloy shows exactly
/// what would change first. Alloy decides what each card may do (`GameSetting`, `AppSwitch`): a card naming anything
/// else is shown as its text only, so nothing the server sends can change a setting Alloy doesn't offer here, start a
/// program or reach a file.
public struct SupportCard: Codable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// From Flake.
        case setting, engine, settings, diagnostics, update
        /// From this Alloy: diagnostics that were sent into the conversation, and a card that was used or undone.
        case report, event
    }

    public var type: String
    /// `setting`: which switch to show (`AppSwitch` or a `GameSetting` that is a switch).
    public var setting: String?
    /// `engine`: the engine to switch to (`GraphicsBackendKind`).
    public var backend: String?
    /// The game the card is about, by name. Without one it is about the conversation's game.
    public var game: String?
    /// `settings`: the recommended values, by `GameSetting`.
    public var changes: [String: CardValue]?
    /// `engine`, `settings`: Flake asks for diagnostics of the next run after the change.
    public var sendAfter: Bool?
    /// `diagnostics`: Flake asks for the advanced kind.
    public var advanced: Bool?
    /// `update`: the newest version.
    public var version: String?
    /// `report`: the report's number.
    public var report: Int?
    /// `event`: "applied" or "reverted", and the message whose card it was.
    public var action: String?
    public var about: Int?

    public init(type: Kind, setting: String? = nil, backend: String? = nil, game: String? = nil, changes: [String: CardValue]? = nil,
                sendAfter: Bool? = nil, advanced: Bool? = nil, version: String? = nil, report: Int? = nil, action: String? = nil, about: Int? = nil) {
        self.type = type.rawValue
        self.setting = setting
        self.backend = backend
        self.game = game
        self.changes = changes
        self.sendAfter = sendAfter
        self.advanced = advanced
        self.version = version
        self.report = report
        self.action = action
        self.about = about
    }

    public var kind: Kind? { Kind(rawValue: type) }

    /// The engine an `engine` card offers: only the two a player chooses between.
    public var offeredBackend: GraphicsBackendKind? {
        guard kind == .engine, let backend, let found = GraphicsBackendKind(rawValue: backend), [.dxmt, .d3dMetal].contains(found) else { return nil }
        return found
    }

    /// True when Alloy can show this card as a box with a button. Otherwise the message's text stands alone.
    public var isUsable: Bool {
        switch kind {
        case .setting: return setting.map { AppSwitch(rawValue: $0) != nil || GameSetting(rawValue: $0)?.isSwitch == true } ?? false
        case .engine: return offeredBackend != nil
        case .settings: return !(changes ?? [:]).isEmpty && (changes ?? [:]).allSatisfy { key, value in GameSetting(rawValue: key)?.accepts(value) == true }
        case .diagnostics, .update: return true
        case .report, .event: return true
        case nil: return false
        }
    }
}

/// A setting's value in a card: a switch, a number or a word.
public enum CardValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case number(Double)
    case text(String)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else { self = .text(try container.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .text(let value): try container.encode(value)
        }
    }
}

/// Alloy's own switches a `setting` card can show. Each is a switch in Settings; the card shows the same switch.
public enum AppSwitch: String, CaseIterable, Sendable {
    case advancedDiagnostics, askHowGamesRan, sendDiagnosticsWhenGamesRunBadly, keepMouseInGame, steamOverlay, installUpdatesAutomatically

    public var title: String {
        switch self {
        case .advancedDiagnostics: return AdvancedDiagnostics.title
        case .askHowGamesRan: return "Ask whether a game worked well after you play it"
        case .sendDiagnosticsWhenGamesRunBadly: return "Send diagnostics when a game doesn't run well"
        case .keepMouseInGame: return "Keep the mouse inside full-screen games"
        case .steamOverlay: return "Steam overlay in games (Shift-Tab)"
        case .installUpdatesAutomatically: return "Install updates automatically"
        }
    }

    /// Where the switch lives, said in words under it.
    public var place: String { "Advanced, then Settings" }

    public func isOn(in settings: AppSettings) -> Bool {
        switch self {
        case .advancedDiagnostics: return settings.sendAdvancedDiagnostics
        case .askHowGamesRan: return settings.askHowGamesRan
        case .sendDiagnosticsWhenGamesRunBadly: return settings.sendDiagnosticsWhenGamesRunBadly
        case .keepMouseInGame: return settings.keepMouseInGame
        case .steamOverlay: return settings.steamOverlay
        case .installUpdatesAutomatically: return settings.installUpdatesAutomatically
        }
    }

    public func set(_ on: Bool, in settings: inout AppSettings) {
        switch self {
        case .advancedDiagnostics: settings.sendAdvancedDiagnostics = on
        case .askHowGamesRan: settings.askHowGamesRan = on
        case .sendDiagnosticsWhenGamesRunBadly: settings.sendDiagnosticsWhenGamesRunBadly = on
        case .keepMouseInGame: settings.keepMouseInGame = on
        case .steamOverlay: settings.steamOverlay = on
        case .installUpdatesAutomatically: settings.installUpdatesAutomatically = on
        }
    }
}

/// A game's settings a card may recommend. The list is Alloy's: environment variables, custom DLLs, the game's files
/// and its environment are not on it, so no card can change them.
public enum GameSetting: String, CaseIterable, Sendable {
    case dlss, generatedFrames, forceDX11, metalHUD, advertiseAVX, largeAddressSpace, rayTracing, loadsFolderModFiles
    case syncMode, frameRateCap, videoMemoryMB, arguments

    public static let maxArguments = 200

    public var title: String {
        switch self {
        case .dlss: return "DLSS upscaling"
        case .generatedFrames: return "Frame generation"
        case .forceDX11: return "Force DirectX 11"
        case .metalHUD: return "Show metrics when the game starts"
        case .advertiseAVX: return "Advertise AVX to the game"
        case .largeAddressSpace: return "More memory for 32-bit games"
        case .rayTracing: return "Ray tracing"
        case .loadsFolderModFiles: return "Load mod files in the game's folder"
        case .syncMode: return "Sync mode"
        case .frameRateCap: return "Frame limit"
        case .videoMemoryMB: return VideoMemory.title
        case .arguments: return "Launch arguments"
        }
    }

    public var isSwitch: Bool {
        switch self {
        case .syncMode, .frameRateCap, .videoMemoryMB, .arguments: return false
        default: return true
        }
    }

    public func value(in game: Game) -> CardValue {
        switch self {
        case .dlss: return .bool(game.graphics.dlss)
        case .generatedFrames: return .bool(game.graphics.generatedFrames)
        case .forceDX11: return .bool(game.graphics.forceDX11)
        case .metalHUD: return .bool(game.graphics.metalHUD)
        case .advertiseAVX: return .bool(game.graphics.advertiseAVX)
        case .largeAddressSpace: return .bool(game.largeAddressSpace)
        case .rayTracing: return .bool(game.rayTracing)
        case .loadsFolderModFiles: return .bool(game.loadsFolderModFiles)
        case .syncMode: return .text(game.graphics.syncMode.rawValue)
        case .frameRateCap:
            switch game.graphics.frameRateCap {
            case .displayMaximum: return .text("display")
            case .off: return .text("off")
            case .fixed(let fps): return .number(Double(fps))
            }
        case .videoMemoryMB: return game.graphics.videoMemoryMB.map { .number(Double($0)) } ?? .text("automatic")
        case .arguments: return .text(ArgumentParser.join(StoreLibraryScanner.editableArguments(of: game)))
        }
    }

    /// True when `value` is one this setting takes.
    public func accepts(_ value: CardValue) -> Bool {
        switch (self, value) {
        case (.syncMode, .text(let word)): return SyncMode(rawValue: word) != nil
        case (.frameRateCap, .text(let word)): return word == "display" || word == "off"
        case (.frameRateCap, .number(let fps)): return fps == fps.rounded() && (20...360).contains(fps)
        case (.videoMemoryMB, .text(let word)): return word == "automatic"
        case (.videoMemoryMB, .number(let mb)): return mb == mb.rounded() && (1024...65_536).contains(mb)
        case (.arguments, .text(let text)):
            return text.count <= Self.maxArguments && !text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
        case (_, .bool): return isSwitch
        default: return false
        }
    }

    /// Sets the value. Returns false, changing nothing, when it isn't one this setting takes.
    @discardableResult
    public func set(_ value: CardValue, in game: inout Game) -> Bool {
        guard accepts(value) else { return false }
        switch (self, value) {
        case (.dlss, .bool(let on)): game.graphics.dlss = on
        case (.generatedFrames, .bool(let on)): game.graphics.generatedFrames = on
        case (.forceDX11, .bool(let on)): game.graphics.forceDX11 = on
        case (.metalHUD, .bool(let on)): game.graphics.metalHUD = on
        case (.advertiseAVX, .bool(let on)): game.graphics.advertiseAVX = on
        case (.largeAddressSpace, .bool(let on)): game.largeAddressSpace = on
        case (.rayTracing, .bool(let on)): game.rayTracing = on
        case (.loadsFolderModFiles, .bool(let on)): game.loadsFolderModFiles = on
        case (.syncMode, .text(let word)): game.graphics.syncMode = SyncMode(rawValue: word) ?? game.graphics.syncMode
        case (.frameRateCap, .text(let word)): game.graphics.frameRateCap = word == "off" ? .off : .displayMaximum
        case (.frameRateCap, .number(let fps)): game.graphics.frameRateCap = .fixed(Int(fps))
        case (.videoMemoryMB, .text): game.graphics.videoMemoryMB = nil
        case (.videoMemoryMB, .number(let mb)): game.graphics.videoMemoryMB = Int(mb)
        case (.arguments, .text(let text)):
            // As the game's page does it: a store game keeps the part that says which game to start.
            game.arguments = StoreLibraryScanner.arguments(ArgumentParser.split(text), keepingAddressOf: game)
        default: return false
        }
        return true
    }

    /// The value in words, as the game's page would show it.
    public func describe(_ value: CardValue) -> String {
        switch (self, value) {
        case (_, .bool(let on)): return on ? "On" : "Off"
        case (.syncMode, .text(let word)): return SyncMode(rawValue: word)?.displayName ?? word
        case (.frameRateCap, .text(let word)): return word == "off" ? "Off" : "The display's refresh rate"
        case (.frameRateCap, .number(let fps)): return "\(Int(fps)) frames a second"
        case (.videoMemoryMB, .text): return "Automatic"
        case (.videoMemoryMB, .number(let mb)): return mb.truncatingRemainder(dividingBy: 1024) == 0 ? "\(Int(mb) / 1024) GB" : "\(Int(mb)) MB"
        case (.arguments, .text(let text)): return text.isEmpty ? "None" : text
        case (_, .text(let word)): return word
        case (_, .number(let number)): return String(format: "%g", number)
        }
    }
}

public enum RecommendedSettings {
    /// One line of "what changes": the setting, what it is now and what it would be.
    public struct Change: Equatable, Sendable, Identifiable {
        public let setting: GameSetting
        public let from: CardValue
        public let to: CardValue
        public var id: String { setting.rawValue }
        public var title: String { setting.title }
        public var before: String { setting.describe(from) }
        public var after: String { setting.describe(to) }
    }

    /// What using the card would change for `game`, in the order of Alloy's list. Values the game already has are left out.
    public static func changes(_ recommended: [String: CardValue], for game: Game) -> [Change] {
        GameSetting.allCases.compactMap { setting in
            guard let to = recommended[setting.rawValue], setting.accepts(to) else { return nil }
            let from = setting.value(in: game)
            return from == to ? nil : Change(setting: setting, from: from, to: to)
        }
    }

    /// The game with the recommended values, and what those settings were before, for Revert.
    public static func apply(_ recommended: [String: CardValue], to game: Game) -> (game: Game, before: [String: CardValue]) {
        var changed = game
        var before: [String: CardValue] = [:]
        for change in changes(recommended, for: game) where change.setting.set(change.to, in: &changed) {
            before[change.setting.rawValue] = change.from
        }
        return (changed, before)
    }

    /// Puts back what `apply` saved. A setting the person has changed again since is put back too: Revert means the
    /// values from before the card.
    public static func revert(_ before: [String: CardValue], in game: Game) -> Game {
        var restored = game
        for (key, value) in before { GameSetting(rawValue: key)?.set(value, in: &restored) }
        return restored
    }
}

/// What this Mac remembers about a card it used, kept with the conversation so the same button can undo it.
public struct CardState: Codable, Equatable, Sendable {
    public struct Saved: Codable, Equatable, Sendable {
        public var gameID: UUID
        public var gameName: String
        /// `settings`: the values before, by `GameSetting`.
        public var before: [String: CardValue]?
        /// `engine`: the engine and engine build before.
        public var backend: String?
        public var runtimeID: String?

        public init(gameID: UUID, gameName: String, before: [String: CardValue]? = nil, backend: String? = nil, runtimeID: String? = nil) {
            self.gameID = gameID
            self.gameName = gameName
            self.before = before
            self.backend = backend
            self.runtimeID = runtimeID
        }
    }

    /// The card is in use: its button now undoes it.
    public var applied = false
    public var saved: [Saved] = []
    /// The person said no to it.
    public var declined = false
    /// `diagnostics`: sent.
    public var sent = false

    public init() {}
}
