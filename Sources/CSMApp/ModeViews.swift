import CSMCore
import SwiftUI

/// Mode chip; opens a styled popover listing the modes.
struct ModeChip: View {
    let session: Session
    let onSelect: (PermissionMode) -> Void
    @State private var showModes = false
    @State private var hover = false

    var body: some View {
        if session.wrapped {
            Button { showModes.toggle() } label: {
                chip(showChevron: true)
                    .background(Capsule().fill(hover ? Color.white.opacity(0.06) : .clear))
                    .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Change mode (same as Shift+Tab)")
            .popover(isPresented: $showModes, arrowEdge: .bottom) {
                ModeList(session: session) { mode in
                    showModes = false
                    onSelect(mode)
                }
            }
        } else {
            // View only: a static tag, no chevron.
            HStack(spacing: 3) {
                Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold))
                if let mode = session.mode { Text(ModeStyle(mode).chip).tagStyle(Theme.textTertiary) }
            }
            .foregroundColor(Theme.textTertiary)
            .frame(height: 18)
            .help(SessionCard.viewOnlyHelp)
        }
    }

    private var style: ModeStyle? { session.mode.map(ModeStyle.init) }

    private var borderColor: Color {
        style?.dangerous == true ? Theme.danger : Theme.strong
    }

    private func chip(showChevron: Bool) -> some View {
        let tint = style?.tint ?? Theme.textSecondary
        return HStack(spacing: 4) {
            if let style { Image(systemName: style.glyph).font(.system(size: 9, weight: .semibold)) }
            Text(style?.chip ?? "MODE").tagStyle(tint)
            if showChevron { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)) }
        }
        .foregroundColor(tint)
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Capsule().fill(style?.dangerous == true ? Theme.danger.opacity(0.12) : .clear))
        .contentShape(Capsule())
    }
}

struct ModeList: View {
    let session: Session
    let onSelect: (PermissionMode) -> Void

    private var modes: [PermissionMode] {
        [.manual, .acceptEdits, .plan, .auto] + (session.seenModes.contains(.bypassPermissions) ? [.bypassPermissions] : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(modes, id: \.self) { mode in
                ModeRow(mode: mode, current: mode == session.mode) { onSelect(mode) }
            }
            Divider().overlay(Theme.hairline).padding(.vertical, 4)
            Text("⇧⇥ cycles modes in the terminal").font(Typo.mono(10)).foregroundColor(Theme.textTertiary)
                .padding(.horizontal, 8)
        }
        .padding(8)
        .frame(width: 230)
        .background(Theme.card)
        .environment(\.colorScheme, .dark)
    }
}

private struct ModeRow: View {
    let mode: PermissionMode
    let current: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let style = ModeStyle(mode)
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: style.glyph).font(.system(size: 11, weight: .semibold))
                    .foregroundColor(style.tint == Theme.textSecondary ? Theme.textPrimary : style.tint)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode == .bypassPermissions ? "Bypass (dangerous)" : mode.label)
                        .font(Typo.option)
                        .foregroundColor(style.dangerous ? Theme.danger : Theme.textPrimary)
                    Text(style.description).font(Typo.mono(10)).foregroundColor(Theme.textTertiary)
                }
                Spacer()
                if current {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundColor(Theme.cyan)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.white.opacity(0.06) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
