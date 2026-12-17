import CSMCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var store: SessionStore
    var snapshot = false  // ImageRenderer can't draw ScrollView / NSVisualEffectView
    let onHide: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                Header(store: store, onHide: onHide) {
                    if let first = store.sessions.first(where: { $0.phase == .needsApproval }) {
                        withAnimation { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }
                SpectrumBar(sessions: store.sessions)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                RestoreBanner(store: store)
                if store.sessions.isEmpty {
                    EmptyState().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if snapshot {
                    cards
                    Spacer(minLength: 0)
                } else {
                    ScrollView { cards }
                }
            }
        }
        .frame(minWidth: 340, idealWidth: 380, minHeight: 120, idealHeight: 320)
        .background(PanelBackground(snapshot: snapshot))
        .preferredColorScheme(.dark)
    }
}

extension PanelView {
    private var cards: some View {
        LazyVStack(spacing: 6) {
            ForEach(store.sessions) { session in
                SessionCard(session: session, store: store)
                    .id(session.id)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.85),
                   value: store.sessions.map(\.id))
    }
}

// MARK: - Header

struct Header: View {
    @ObservedObject var store: SessionStore
    let onHide: () -> Void
    let onBadge: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.brand)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Sessions").font(Typo.mono(11, .semibold)).tracking(1.2).textCase(.uppercase)
                    .foregroundColor(Theme.textSecondary)
                countText
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(store.sessions.count) sessions, \(store.approvalCount) awaiting approval")
            if store.approvalCount > 0 {
                Button(action: onBadge) {
                    HStack(spacing: 5) {
                        PulsingDot(color: Theme.amber)
                        Text("\(store.approvalCount) awaiting").tagStyle(Theme.amber)
                    }
                    .padding(.horizontal, 7).frame(height: 18)
                    .background(Capsule().fill(Theme.amber.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(Theme.amber, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Scroll to the first approval")
            }
            Spacer()
            HeaderButton(symbol: "minus", help: "Hide (click the menu-bar icon to show)", action: onHide)
            HeaderButton(symbol: "power", help: "Quit Claude Sessions Monitor") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    /// Zero-padded count: the padding zero is dimmed.
    private var countText: some View {
        let count = store.sessions.count
        let digits = String(count)
        return (Text(count < 10 ? "0" : "").foregroundColor(Theme.textTertiary)
            + Text(digits).foregroundColor(Theme.textPrimary))
            .font(Typo.mono(15, .bold)).monospacedDigit()
    }
}

struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundColor(hover ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// One segment per session, ordered by phase: the fleet's state at a glance.
struct SpectrumBar: View {
    let sessions: [Session]

    var body: some View {
        HStack(spacing: 2) {
            if sessions.isEmpty {
                Capsule().fill(Theme.hairline)
            } else {
                ForEach(sessions) { s in
                    let style = PhaseStyle(s)
                    if s.wrapped {
                        Capsule().fill(style.color)
                    } else {
                        Capsule().stroke(style.color, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                    }
                }
            }
        }
        .frame(height: 3)
        .animation(.easeInOut(duration: 0.3), value: sessions.map(\.phase))
        .accessibilityHidden(true)
    }
}

// MARK: - Session card

struct SessionCard: View {
    let session: Session
    let store: SessionStore
    @State private var editing = false
    @State private var draftName = ""
    @State private var error: String?
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let viewOnlyHelp = "View only: started from a terminal tab opened before the monitor was installed. "
        + "Restart it from a new tab (or run `exec zsh` in that tab) to get approve / mode / rename controls."

    private var style: PhaseStyle { PhaseStyle(session) }
    private var isApproval: Bool { session.phase == .needsApproval }
    private var isIdle: Bool { session.phase == .idle }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isApproval { HazardBand(since: session.statusSince) }
            VStack(alignment: .leading, spacing: 3) {
                nameRow
                if isApproval {
                    approvalContent.padding(.vertical, 3)
                } else if !isIdle {
                    activityRow
                }
                metaRow
                if let error { ErrorStrip(message: error).transition(.opacity) }
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8)
        }
        .background(shape.fill(session.wrapped ? (hover ? Theme.cardHover : Theme.card) : Theme.card.opacity(0.55)))
        .overlay(alignment: .leading) {
            PhaseRail(color: style.color, kind: style.rail, dotted: !session.wrapped)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(borderColor, style: StrokeStyle(lineWidth: isApproval ? 1.5 : 1, dash: session.wrapped ? [] : [4, 3])))
        .modifier(ApprovalGlow(active: isApproval, reduceMotion: reduceMotion))
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(.easeInOut(duration: reduceMotion ? 0.15 : 0.25), value: session.phase)
        .onHover { hover = $0 }
        .help(session.wrapped ? "" : Self.viewOnlyHelp)
        .task(id: error) {
            guard error != nil else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            withAnimation { error = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.name), \(style.word)")
        .accessibilityHint(session.wrapped ? "" : Self.viewOnlyHelp)
    }

    private var borderColor: Color {
        if isApproval { return Theme.amber }
        return hover || !session.wrapped ? Theme.strong : Theme.hairline
    }

    // Row 1: glyph · name · mode chip · jump
    private var nameRow: some View {
        HStack(spacing: 6) {
            Image(systemName: style.glyph)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(style.color)
                .symbolEffect(.variableColor.iterative, isActive: session.phase == .working && !reduceMotion)
                .frame(width: 14)
                .accessibilityHidden(true)
            if editing {
                RenameField(text: $draftName, onCommit: commitRename) { editing = false }
            } else {
                Text(session.name)
                    .font(Typo.name).tracking(-0.1)
                    .foregroundColor(isIdle ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(1).truncationMode(.tail)
                    .onTapGesture(count: 2, perform: startRename)
                    .help("Double-click to rename")
            }
            Spacer(minLength: 4)
            ModeChip(session: session) { mode in error = store.setMode(session, mode) }
            Button { error = Jump.toSession(pid: session.entry.pid) } label: {
                Image(systemName: "arrow.up.forward.app").font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0.5)
            .help("Jump to terminal")
        }
    }

    // Row 2: activity · elapsed
    private var activityRow: some View {
        HStack(spacing: 6) {
            if let glyph = ActivityGlyph.forActivity(activityText) {
                Image(systemName: glyph).font(.system(size: 10)).foregroundColor(Theme.textSecondary)
            }
            Text(activityText)
                .font(Typo.activity).foregroundColor(Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            ElapsedText(since: session.statusSince)
                .font(Typo.elapsed).foregroundColor(Theme.textSecondary)
        }
    }

    // Row 3: branch · path · VIEW ONLY · version (or IDLE · 1h12)
    private var metaRow: some View {
        HStack(spacing: 5) {
            if let branch = session.branch {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                    Text(branch).lineLimit(1)
                }
                .layoutPriority(1)
                Text("·")
            }
            Text(session.shortCwd).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 4)
            if !session.wrapped {
                HStack(spacing: 3) {
                    Image(systemName: "eye").font(.system(size: 9))
                    Text("View only").tagStyle(Theme.textTertiary)
                }
                .foregroundColor(Theme.textTertiary)
                .help(Self.viewOnlyHelp)
            }
            if isIdle {
                HStack(spacing: 0) {
                    Text(session.isDone ? "Done · " : "Idle · ").tagStyle(session.isDone ? Theme.mint : Theme.textTertiary)
                    ElapsedText(since: session.statusSince).font(Typo.tag)
                        .foregroundColor(session.isDone ? Theme.mint : Theme.textTertiary)
                }
                .fixedSize()
            } else if let version = session.entry.version {
                Text("v\(version)").font(Typo.version).foregroundColor(Theme.textTertiary)
            }
        }
        .font(Typo.meta)
        .foregroundColor(Theme.textSecondary)
    }

    private var approvalContent: some View {
        ApprovalContent(session: session, store: store, error: $error)
    }

    private var activityText: String {
        switch session.phase {
        case .working: return session.activity ?? "Working…"
        case .waitingInput:
            return session.entry.waitingFor.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Waiting for your input"
        default: return session.activity ?? ""
        }
    }

    private func startRename() {
        draftName = session.name
        editing = true
    }

    private func commitRename() {
        editing = false
        if draftName != session.name { store.rename(session, to: draftName) }
    }
}

/// What an approval shows, in a card or in the drop-down list: the prompt's options when the
/// screen is readable, otherwise "Answer in the terminal" + Jump.
struct ApprovalContent: View {
    let session: Session
    let store: SessionStore
    @Binding var error: String?
    /// Called after an answer was accepted by the session (the drop-down closes on it).
    var onAnswered: () -> Void = {}
    var onJump: () -> Void = {}

    var body: some View {
        if let menu = session.menu {
            ApprovalBlock(menu: menu) { option in
                done(store.answer(session, option: option), freeText: menu.options.first { $0.number == option }?.isFreeTextEntry == true)
            } onCancel: {
                done(store.cancel(session))
            } onSubmitText: { option, text in
                done(store.answerText(session, option: option, text: text))
            }
            .id(menu.title)  // a new question resets any in-progress "Type something" text field
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(session.pendingApproval ?? "Needs approval")
                    .font(Typo.approvalTitle).foregroundColor(Theme.textPrimary).lineLimit(2)
                Text("Answer in the terminal").font(Typo.mono(11)).foregroundColor(Theme.textSecondary)
                Button {
                    error = Jump.toSession(pid: session.entry.pid)
                    if error == nil { onJump() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Jump to terminal").tagStyle(Theme.amber)
                        Image(systemName: "arrow.up.forward.app").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(Theme.amber)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.amber, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Selecting "Type something." only highlights the entry: the answer comes with the text.
    private func done(_ result: String?, freeText: Bool = false) {
        error = result
        if result == nil && !freeText { onAnswered() }
    }
}

/// Inline text field used to rename a session.
struct RenameField: View {
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        TextField("Session name", text: $text, onCommit: onCommit)
            .textFieldStyle(.plain)
            .font(Typo.name).foregroundColor(Theme.textPrimary)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.cyan, lineWidth: 1))
            .onExitCommand(perform: onCancel)
    }
}

/// Pulsing amber glow around an approval card (static with Reduce Motion).
struct ApprovalGlow: ViewModifier {
    let active: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if !active {
            content
        } else if reduceMotion {
            content.shadow(color: Theme.amber.opacity(0.55), radius: 12)
        } else {
            content.phaseAnimator([0.30, 0.65]) { view, glow in
                view.shadow(color: Theme.amber.opacity(glow), radius: 12)
            } animation: { _ in .easeInOut(duration: 1.6) }
        }
    }
}

struct ErrorStrip: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 10, weight: .bold))
            Text(message).font(Typo.mono(11)).lineLimit(2)
        }
        .foregroundColor(Theme.danger)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.danger.opacity(0.12)))
        .padding(.top, 3)
    }
}

struct EmptyState: View {
    var body: some View {
        VStack(spacing: 10) {
            Radar()
            Text("No active sessions").font(Typo.mono(11, .semibold)).tracking(1.5).textCase(.uppercase)
                .foregroundColor(Theme.textSecondary)
            (Text("Start ") + Text("claude").font(Typo.mono(12)) + Text(" in a terminal to see it here"))
                .font(.system(size: 12)).foregroundColor(Theme.textTertiary)
        }
    }
}

struct ElapsedText: View {
    let since: Date?

    var body: some View {
        if let since {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Self.format(context.date.timeIntervalSince(since))).monospacedDigit()
                    .lineLimit(1).fixedSize()
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 600 { return "\(s / 60)m\(String(format: "%02d", s % 60))s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h\(String(format: "%02d", (s % 3600) / 60))"
    }

    /// "0:42" / "12:05" for the approval band.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }
}
