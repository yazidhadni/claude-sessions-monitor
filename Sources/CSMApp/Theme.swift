import AppKit
import CSMCore
import SwiftUI

// "Flight Deck" design tokens (docs/DESIGN.md §2). Forced dark: phase colours are the only
// saturated colours on screen, so whatever is amber is what needs you.

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

enum Theme {
    // Surfaces
    static let window = Color(hex: 0x07090D)
    static let card = Color(hex: 0x0E131B)
    static let cardHover = Color(hex: 0x141B26)
    static let well = Color(hex: 0x05070A)
    static let hairline = Color.white.opacity(0.08)
    static let strong = Color.white.opacity(0.14)

    // Text
    static let textPrimary = Color(hex: 0xE8EEF6)
    static let textSecondary = Color(hex: 0x8B98A9)
    static let textTertiary = Color(hex: 0x708095)
    static let onAccent = Color(hex: 0x0B0D10)

    // Phases
    static let amber = Color(hex: 0xFFB020)
    static let cyan = Color(hex: 0x22D3EE)
    static let violet = Color(hex: 0xA78BFA)
    static let slate = Color(hex: 0x64748B)
    static let mint = Color(hex: 0x34D399)

    // Semantic
    static let danger = Color(hex: 0xFF5C7A)
    static let lime = Color(hex: 0xBEF264)
    static let brand = Color(hex: 0xD97757)

    /// Amber for the menu-bar item, readable on dark and light menu bars.
    static let menuBarAmber = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.69, blue: 0.125, alpha: 1)
            : NSColor(srgbRed: 0.78, green: 0.467, blue: 0, alpha: 1)
    }
}

enum Typo {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let name = Font.system(size: 13, weight: .semibold)
    static let activity = mono(12)
    static let meta = mono(11)
    static let tag = mono(10, .bold)
    static let elapsed = mono(11, .medium)
    static let version = mono(10)
    static let approvalTitle = Font.system(size: 13, weight: .semibold)
    static let command = mono(12, .medium)
    static let option = Font.system(size: 12, weight: .medium)
    static let keycap = mono(10, .bold)
}

extension View {
    /// Tracked uppercase mono tag (mode chip, IDLE, VIEW ONLY, band label).
    func tagStyle(_ color: Color, tracking: CGFloat = 0.8) -> some View {
        font(Typo.tag).tracking(tracking).textCase(.uppercase).foregroundColor(color)
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}

/// True only for `--render` design snapshots: ImageRenderer can't draw a ScrollView's content
/// reliably, so a couple of views fall back to a plain, non-scrolling layout in that mode.
private struct IsSnapshotRenderingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isSnapshotRendering: Bool {
        get { self[IsSnapshotRenderingKey.self] }
        set { self[IsSnapshotRenderingKey.self] = newValue }
    }
}

enum RailKind {
    case scan       // working: light travelling down
    case solid
    case hairline   // idle
}

/// One mapping from session state to colour / glyph / rail, used by card, spectrum bar and menu bar.
struct PhaseStyle {
    let color: Color
    let glyph: String
    let rail: RailKind
    let word: String

    init(_ session: Session) {
        switch session.phase {
        case .needsApproval:
            self.init(color: Theme.amber, glyph: "exclamationmark.triangle.fill", rail: .solid, word: "needs approval")
        case .working:
            self.init(color: Theme.cyan, glyph: "waveform", rail: .scan, word: "working")
        case .waitingInput:
            self.init(color: Theme.violet, glyph: "keyboard", rail: .solid, word: "waiting for input")
        case .idle where session.isDone:
            self.init(color: Theme.mint, glyph: "checkmark.circle.fill", rail: .hairline, word: "done")
        case .idle:
            self.init(color: Theme.slate, glyph: "moon.zzz.fill", rail: .hairline, word: "idle")
        }
    }

    private init(color: Color, glyph: String, rail: RailKind, word: String) {
        self.color = color
        self.glyph = glyph
        self.rail = rail
        self.word = word
    }
}

struct ModeStyle {
    let chip: String
    let glyph: String
    let tint: Color
    let description: String
    let dangerous: Bool

    init(_ mode: PermissionMode) {
        switch mode {
        case .manual:
            self.init("MANUAL", "hand.raised.fill", Theme.textSecondary, "Ask before each action")
        case .acceptEdits:
            self.init("EDITS", "pencil.line", Theme.textSecondary, "Auto-accept file edits")
        case .plan:
            self.init("PLAN", "map", Theme.textSecondary, "Read-only planning")
        case .dontAsk:
            self.init("DON'T ASK", "bell.slash.fill", Theme.textSecondary, "Never prompt")
        case .auto:
            self.init("AUTO", "bolt.fill", Theme.lime, "Approve actions automatically")
        case .bypassPermissions:
            self.init("BYPASS", "exclamationmark.octagon.fill", Theme.danger, "Skip all permission checks", dangerous: true)
        }
    }

    private init(_ chip: String, _ glyph: String, _ tint: Color, _ description: String, dangerous: Bool = false) {
        self.chip = chip
        self.glyph = glyph
        self.tint = tint
        self.description = description
        self.dangerous = dangerous
    }
}

extension Session {
    var isDone: Bool { activity == "Done" }
}

enum ActivityGlyph {
    static func forActivity(_ text: String?) -> String? {
        guard let text else { return nil }
        let prefixes: [(String, String)] = [
            ("Editing", "pencil"), ("Reading", "doc.text"), ("Running", "terminal"),
            ("Searching web", "globe"), ("Fetching", "globe"), ("Searching", "magnifyingglass"),
            ("Agent", "person.2"), ("Thinking", "sparkles"),
        ]
        return prefixes.first { text.hasPrefix($0.0) }?.1
    }
}
