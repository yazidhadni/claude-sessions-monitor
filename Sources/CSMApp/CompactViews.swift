import CSMCore
import SwiftUI

/// The drop-down under the top-bar icon: one line per session. Sessions that need you are open
/// with their buttons; any other line opens on click (branch, folder, mode, rename, jump).
struct CompactListView: View {
    @ObservedObject var store: SessionStore
    var snapshot = false  // ImageRenderer can't draw ScrollView / NSVisualEffectView
    /// Called after an answer, a jump or "Open the full window": the popover decides whether to close.
    var onAnswered: () -> Void = {}
    var onJump: () -> Void = {}
    var onOpenWindow: () -> Void = {}
    var onQuit: () -> Void = {}

    static let idleShown = 5
    static let maxListHeight: CGFloat = 560

    @State private var openId: String?
    @State private var showAllIdle = false
    @State private var listHeight: CGFloat = 0

    private var needs: [Session] { store.sessions.filter { $0.phase == .needsApproval } }
    private var active: [Session] { store.sessions.filter { $0.phase == .working || $0.phase == .waitingInput } }
    private var idle: [Session] { store.sessions.filter { $0.phase == .idle } }

    var body: some View {
        VStack(spacing: 0) {
            CompactHeader(sessions: store.sessions)
            SpectrumBar(sessions: store.sessions)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            RestoreBanner(store: store)
            if store.sessions.isEmpty {
                EmptyState().frame(height: store.restoreOffer.isEmpty ? 150 : 90)
            } else if snapshot {
                list
            } else {
                ScrollView { list.background(heightReader) }
                    .frame(height: min(max(listHeight, 40), Self.maxListHeight))
            }
            footer
        }
        .frame(width: 380)
        .background(PanelBackground(snapshot: snapshot))
        .preferredColorScheme(.dark)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(needs) { s in
                CompactApprovalBlock(session: s, store: store, onAnswered: onAnswered, onJump: onJump)
                    .padding(.bottom, 4)
            }
            ForEach(active) { row($0) }
            if !idle.isEmpty && !(needs.isEmpty && active.isEmpty) {
                Rectangle().fill(Theme.hairline).frame(height: 1).padding(.vertical, 4)
            }
            let shownIdle = showAllIdle ? idle : Array(idle.prefix(Self.idleShown))
            ForEach(shownIdle) { row($0) }
            if idle.count > Self.idleShown {
                Button { showAllIdle.toggle() } label: {
                    Text(showAllIdle ? "▾ Show fewer" : "▸ \(idle.count - Self.idleShown) more idle")
                        .font(Typo.mono(11)).foregroundColor(Theme.textTertiary)
                        .padding(.horizontal, 8).frame(height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.15), value: openId)
    }

    private func row(_ s: Session) -> some View {
        CompactRow(session: s, store: store, expanded: openId == s.id, onJump: onJump) {
            openId = openId == s.id ? nil : s.id
        }
    }

    /// The ScrollView has no ideal height of its own: measure the list so the popover fits it.
    private var heightReader: some View {
        GeometryReader { geo in
            Color.clear
                .onAppear { listHeight = geo.size.height }
                .onChange(of: geo.size.height) { _, h in listHeight = h }
        }
    }

    /// "Open the full window" · quit (⌘Q works while the drop-down is open).
    private var footer: some View {
        HStack(spacing: 0) {
            Button(action: onOpenWindow) {
                HStack {
                    Text("Open the full window")
                    Spacer()
                    Image(systemName: "macwindow").font(.system(size: 11))
                }
                .font(Typo.mono(11)).foregroundColor(Theme.textSecondary)
                .padding(.horizontal, 12).frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(Theme.hairline).frame(width: 1, height: 16)
            HeaderButton(symbol: "power", help: "Quit Claude Sessions Monitor", action: onQuit)
                .keyboardShortcut("q", modifiers: .command)
                .padding(.horizontal, 5)
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// "SESSIONS 10  ⚠1 ≋2 ☾7"
private struct CompactHeader: View {
    let sessions: [Session]

    var body: some View {
        let needs = sessions.filter { $0.phase == .needsApproval }.count
        let working = sessions.filter { $0.phase == .working || $0.phase == .waitingInput }.count
        let idle = sessions.filter { $0.phase == .idle }.count
        HStack(spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.brand)
            Text("Sessions").font(Typo.mono(11, .semibold)).tracking(1.2).textCase(.uppercase)
                .foregroundColor(Theme.textSecondary)
            Text("\(sessions.count)").font(Typo.mono(15, .bold)).monospacedDigit().foregroundColor(Theme.textPrimary)
            HStack(spacing: 7) {
                if needs > 0 { tally("exclamationmark.triangle.fill", needs, Theme.amber) }
                if working > 0 { tally("waveform", working, Theme.cyan) }
                if idle > 0 { tally("moon.zzz.fill", idle, Theme.slate) }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sessions.count) sessions: \(needs) need you, \(working) working, \(idle) idle")
    }

    private func tally(_ symbol: String, _ n: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            Text("\(n)").font(Typo.mono(11, .bold)).monospacedDigit()
        }
        .foregroundColor(color)
    }
}

/// One session on one line; opens under itself on click.
struct CompactRow: View {
    let session: Session
    let store: SessionStore
    let expanded: Bool
    var onJump: () -> Void = {}
    let onToggle: () -> Void

    @State private var hover = false
    @State private var error: String?
    @State private var editing = false
    @State private var draftName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var style: PhaseStyle { PhaseStyle(session) }
    private var isIdle: Bool { session.phase == .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line
            if expanded { detail.transition(.opacity) }
            if let error { ErrorStrip(message: error).padding(.leading, 22).transition(.opacity) }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(expanded ? Theme.card : (hover ? Theme.cardHover : .clear)))
        .onHover { hover = $0 }
        .task(id: error) {
            guard error != nil else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            withAnimation { error = nil }
        }
    }

    private var line: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold)).foregroundColor(Theme.textTertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .frame(width: 8)
            Image(systemName: style.glyph)
                .font(.system(size: 10, weight: .semibold)).foregroundColor(style.color)
                .symbolEffect(.variableColor.iterative, isActive: session.phase == .working && !reduceMotion)
                .frame(width: 14)
            Text(session.name)
                .font(.system(size: 13, weight: .semibold)).tracking(-0.1)
                .foregroundColor(isIdle ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(1)
            Text(activityText)
                .font(Typo.mono(11)).foregroundColor(session.phase == .waitingInput ? Theme.violet : Theme.textSecondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if let mode = session.mode {
                Text(ModeStyle(mode).chip).tagStyle(ModeStyle(mode).tint)
            }
            ElapsedText(since: session.statusSince)
                .font(Typo.mono(11, .medium)).foregroundColor(elapsedColor)
                .frame(width: 44, alignment: .trailing)
            JumpButton(session: session, error: $error, onJump: onJump).opacity(hover ? 1 : 0.5)
        }
        .padding(.leading, 6).padding(.trailing, 2)
        .frame(height: 28)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .help(session.wrapped ? session.name : "\(session.name) — \(SessionCard.viewOnlyHelp)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(session.name), \(style.word)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(expanded ? "Close details" : "Show details")
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let branch = session.branch {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                    Text(branch).lineLimit(1).layoutPriority(1)
                    Text("·")
                }
                Text(session.shortCwd).lineLimit(1).truncationMode(.head)
            }
            .font(Typo.meta).foregroundColor(Theme.textSecondary)
            HStack(spacing: 6) {
                ModeChip(session: session) { mode in error = store.setMode(session, mode) }
                if editing {
                    RenameField(text: $draftName, onCommit: commitRename) { editing = false }
                } else if session.wrapped {
                    smallButton("Rename", symbol: "pencil") {
                        draftName = session.name
                        editing = true
                    }
                }
                Spacer()
                if !session.wrapped {
                    HStack(spacing: 3) {
                        Image(systemName: "eye").font(.system(size: 9))
                        Text("View only").tagStyle(Theme.textTertiary)
                    }
                    .foregroundColor(Theme.textTertiary)
                    .help(SessionCard.viewOnlyHelp)
                }
            }
        }
        .padding(.leading, 30).padding(.trailing, 8).padding(.bottom, 8)
    }

    private func smallButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundColor(Theme.textPrimary)
            .padding(.horizontal, 7).frame(height: 18)
            .overlay(Capsule().strokeBorder(Theme.strong, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var activityText: String {
        switch session.phase {
        case .working: return session.activity ?? "Working…"
        case .waitingInput: return session.entry.waitingFor ?? "waiting for you"
        default: return ""
        }
    }

    private var elapsedColor: Color {
        switch session.phase {
        case .working: return Theme.cyan
        case .idle where session.isDone: return Theme.mint
        default: return Theme.textSecondary
        }
    }

    private func commitRename() {
        editing = false
        if draftName != session.name { store.rename(session, to: draftName) }
    }
}

/// A session that needs you: its line plus the prompt's buttons, always open.
struct CompactApprovalBlock: View {
    let session: Session
    let store: SessionStore
    var onAnswered: () -> Void = {}
    var onJump: () -> Void = {}
    @State private var error: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.amber)
                    .frame(width: 14)
                Text(session.name).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.textPrimary)
                    .lineLimit(1).layoutPriority(1)
                Text("needs you").font(Typo.mono(11)).foregroundColor(Theme.amber).lineLimit(1)
                Spacer(minLength: 4)
                if let mode = session.mode { Text(ModeStyle(mode).chip).tagStyle(ModeStyle(mode).tint) }
                if let since = session.statusSince {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(ElapsedText.clock(context.date.timeIntervalSince(since)))
                            .font(Typo.mono(11, .bold)).monospacedDigit().foregroundColor(Theme.amber)
                    }
                }
                JumpButton(session: session, error: $error, onJump: onJump)
            }
            .frame(height: 24)
            ApprovalContent(session: session, store: store, error: $error, onAnswered: onAnswered, onJump: onJump)
                .padding(.leading, 20)
            if let error { ErrorStrip(message: error) }
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.top, 4).padding(.bottom, 8)
        .background(shape.fill(Theme.card))
        .overlay(shape.strokeBorder(Theme.amber, style: StrokeStyle(lineWidth: 1.5, dash: session.wrapped ? [] : [4, 3])))
        .modifier(ApprovalGlow(active: true, reduceMotion: reduceMotion))
        .task(id: error) {
            guard error != nil else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            withAnimation { error = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.name), needs approval")
    }
}

private struct JumpButton: View {
    let session: Session
    @Binding var error: String?
    var onJump: () -> Void = {}

    var body: some View {
        Button {
            error = Jump.toSession(pid: session.entry.pid)
            if error == nil { onJump() }
        } label: {
            Image(systemName: "arrow.up.forward.app").font(.system(size: 11, weight: .medium))
                .foregroundColor(Theme.textPrimary)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Jump to terminal")
        .accessibilityLabel("Jump to \(session.name)'s terminal")
    }
}
