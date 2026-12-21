import SwiftUI
import AppKit
import AlloyCore

extension View {
    /// A card for page content: a dark tint over the window's art, the same on every page.
    func glassCard(cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        modifier(ContentCard(cornerRadius: cornerRadius, interactive: interactive))
    }

    /// The main action on a page: the white solid glass capsule (red for something that deletes).
    func primaryAction(_ tint: Color = Theme.accent) -> some View {
        buttonStyle(SolidGlassButton(prominent: true, tint: tint == Theme.accent ? nil : tint, height: 34))
    }

    /// A secondary action: the solid glass capsule.
    func secondaryAction() -> some View { buttonStyle(SolidGlassButton(height: 32)) }
}

private struct ContentCard: ViewModifier {
    let cornerRadius: CGFloat
    let interactive: Bool
    @Environment(\.glassCards) private var glassCards

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if glassCards {
            content.solidGlass(shape)
        } else {
            // A raised graphite card: lit slightly from above, with a fine bright top edge and a soft shadow under it.
            content
                .background(shape.fill(LinearGradient(colors: [Color(white: 0.155), Color(white: 0.118)],
                                                      startPoint: .top, endPoint: .bottom)).opacity(0.97))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0.035)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .compositingGroup()
                .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
        }
    }
}

private struct GlassCardsKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Content cards are tinted over the art (the default) rather than solid graphite.
    var glassCards: Bool {
        get { self[GlassCardsKey.self] }
        set { self[GlassCardsKey.self] = newValue }
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let trailing: Trailing

    init(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Kicker(text: subtitle)
                Text(title).font(.system(size: 34, weight: .heavy)).tracking(-0.8)
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 12)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) { self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }) }
}

/// The outline of every icon and cover in Alloy (stores, apps, games): the rounded square of macOS app icons, whose
/// corner radius is 185 of the icon body's 824 points, measured on the shorter side so a tall cover gets the same
/// corners as a square tile of its width. One shape, so nothing in Alloy looks rounder or squarer than the Dock.
struct MacIconShape: InsettableShape {
    static let cornerRatio: CGFloat = 185.0 / 824.0
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let radius = max(0, min(rect.width, rect.height) * Self.cornerRatio - inset)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r)
    }

    func inset(by amount: CGFloat) -> MacIconShape { MacIconShape(inset: inset + amount) }
}

struct Panel<Content: View>: View {
    let title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Kicker(text: title).padding(.bottom, 2) }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)
    }
}

struct StatusPill: View {
    let state: LaunchState
    var body: some View {
        let color: Color = {
            switch state {
            case .idle: return .gray
            case .running: return Theme.success
            case .exited(let c): return c == 0 ? .gray : Theme.warning
            case .terminatedBySignal, .closed: return .gray
            case .failed: return Theme.danger
            }
        }()
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(state.summary).font(.system(size: 12, weight: .medium)).tracking(1).textCase(.uppercase)
        }
        .padding(.horizontal, 10).frame(height: 22)
        .background(Capsule().fill(.black.opacity(0.62)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16)))
        .foregroundStyle(.white.opacity(0.88))
    }
}

struct CapabilityTag: View {
    let status: CapabilityStatus
    var body: some View {
        switch status {
        case .available: tag("Available", Theme.accent)
        case .experimental: tag("Experimental", Theme.warning)
        case .unavailable: tag("Unavailable", .gray)
        }
    }
    func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.callout.bold()).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.2))).foregroundStyle(color)
    }
}

/// Games' output, published on its own so only the consoles showing it redraw as it arrives.
@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var lines: [UUID: [LogLine]] = [:]
    func set(_ new: [LogLine], for id: UUID) { lines[id] = new }
}

/// A game's output as it arrives.
struct GameLogConsole: View {
    @ObservedObject var store: LogStore
    let gameID: UUID
    var body: some View { LogConsole(lines: store.lines[gameID] ?? []) }
}

struct LogConsole: View {
    let lines: [LogLine]
    @State private var copied = false

    /// The most recent lines, as one text so a selection can span lines (⌘A, ⌘C or drag).
    static let shownLines = 3000

    var body: some View {
        let shown = lines.suffix(Self.shownLines)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if lines.count > shown.count {
                        Text("Showing the last \(shown.count) of \(lines.count) lines. Copy All copies every line.")
                            .font(.callout).foregroundStyle(.secondary).padding(.bottom, 6)
                    }
                    Text(attributed(shown))
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(10)
                .padding(.top, 18)
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.45)))
            .overlay {
                if lines.isEmpty { Text("No output yet").foregroundStyle(.secondary) }
            }
            .overlay(alignment: .topTrailing) {
                if !lines.isEmpty {
                    Button { copyAll() } label: {
                        Label(copied ? "Copied" : "Copy All", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.callout.bold())
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .padding(8)
                    .help("Copy the whole output to the clipboard")
                }
            }
            .onChange(of: lines.last?.id) { _, newID in
                if newID != nil { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    func attributed(_ shown: ArraySlice<LogLine>) -> AttributedString {
        var out = AttributedString()
        for (i, line) in shown.enumerated() {
            var part = AttributedString(i == shown.count - 1 ? line.text : line.text + "\n")
            part.foregroundColor = color(line)
            out += part
        }
        return out
    }

    func copyAll() {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(lines.map(\.text).joined(separator: "\n"), forType: .string)
        copied = true
        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
    }

    func color(_ line: LogLine) -> Color {
        if line.stream == .alloy { return Theme.accentAlt }
        if line.text.contains("err:") || line.text.contains("Unhandled") { return Theme.danger }
        if line.stream == .stderr { return Color.white.opacity(0.65) }
        return .white
    }
}

struct FindingRow: View {
    let finding: DiagnosticFinding
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(symbol).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title).font(.callout.bold())
                Text(finding.detail).font(.callout).foregroundStyle(.secondary)
                if !finding.suggestion.isEmpty {
                    Text(finding.suggestion).font(.callout).foregroundStyle(Theme.accent)
                }
                if let evidence = finding.evidence {
                    Text(evidence).font(.system(size: 12)).foregroundStyle(.tertiary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 4)
    }

    var symbol: String {
        switch finding.severity {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    var color: Color {
        switch finding.severity {
        case .error: return Theme.danger
        case .warning: return Theme.warning
        case .info: return Theme.accentAlt
        }
    }
}

struct GamePicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        GlassMenuButton(title: "Game", selection: $model.selectedGameID) {
            Text("Select a game").tag(UUID?.none)
            ForEach(model.games) { Text($0.name).tag(UUID?.some($0.id)) }
        }
        .frame(maxWidth: 280, alignment: .leading)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Icon(symbol).font(.system(size: 44)).foregroundStyle(Theme.gradient)
            Text(title).font(.title3.bold())
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A drop-down menu on a solid glass capsule. The system's menu buttons have almost no surface over the game's art,
/// so they read as greyed-out text; this one has a frosted capsule with a light edge, full-strength text and a clear
/// arrow, and keeps its label in the form's left column like a plain `Picker`.
struct GlassPicker<Value: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var content: Content

    init(_ title: String, selection: Binding<Value>, @ViewBuilder content: () -> Content) {
        self.title = title
        _selection = selection
        self.content = content()
    }

    var body: some View {
        LabeledContent(title) {
            GlassMenuButton(title: title, selection: $selection) { content }
        }
    }
}

/// The capsule of `GlassPicker`, on its own (for a picker without a label column).
struct GlassMenuButton<Value: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var content: Content
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        // The picker that is seen only draws: a menu picker opens from its own text and arrows, not from the capsule
        // around it. An unseen menu with the same choices is stretched over the whole capsule and takes the clicks.
        Picker(title, selection: $selection) { content }
            .labelsHidden()
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .tint(.primary)
            .foregroundStyle(.primary)
            .font(.system(size: 13, weight: .medium))
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .padding(.leading, 12).padding(.trailing, 8)
            .frame(height: 30)
            .modifier(SolidGlassCapsule(hovering: hovering))
            .overlay {
                Menu {
                    Picker(title, selection: $selection) { content }.pickerStyle(.inline).labelsHidden()
                } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(title)
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}
