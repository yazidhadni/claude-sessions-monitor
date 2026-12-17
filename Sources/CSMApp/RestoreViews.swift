import CSMCore
import SwiftUI

/// "↺ 6 sessions open before restart  [Restore…] ✕" at the top of the drop-down and the full window.
/// Opens into a checklist (all ticked): Restore reopens the ticked ones in terminal tabs, Not now dismisses.
struct RestoreBanner: View {
    @ObservedObject var store: SessionStore
    @State private var expanded = false
    /// Unticked ids (so sessions added to the offer later start ticked).
    @State private var unticked: Set<String> = []

    private var offer: [SavedSession] { store.restoreOffer }
    private var ticked: [SavedSession] { offer.filter { !unticked.contains($0.id) } }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    var body: some View {
        if !offer.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                header
                if expanded {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(offer) { row($0) }
                    }
                    footer
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(shape.fill(Theme.card))
            .overlay(shape.strokeBorder(Theme.cyan.opacity(0.5), lineWidth: 1))
            .padding(.horizontal, 8).padding(.bottom, 6)
            .animation(.easeInOut(duration: 0.15), value: expanded)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(offer.count) sessions open before restart")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 11, weight: .bold)).foregroundColor(Theme.cyan).frame(width: 14)
            Text("\(offer.count) session\(offer.count == 1 ? "" : "s") open before restart")
                .font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.textPrimary).lineLimit(1)
            Spacer(minLength: 4)
            if !expanded {
                pill("Restore…", filled: true) { expanded = true }
            }
            Button { store.dismissRestore() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.textTertiary)
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Not now: forget these sessions")
            .accessibilityLabel("Dismiss restore")
        }
        .frame(height: 22)
    }

    private func row(_ s: SavedSession) -> some View {
        let on = !unticked.contains(s.id)
        let opening = store.restoring[s.id] != nil || store.restoreQueued.contains(s.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if on { unticked.insert(s.id) } else { unticked.remove(s.id) }
            } label: {
                HStack(spacing: 6) {
                    if opening {
                        ProgressView().controlSize(.mini).frame(width: 14)
                    } else {
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                            .font(.system(size: 11)).foregroundColor(on ? Theme.cyan : Theme.textTertiary).frame(width: 14)
                    }
                    Text(s.displayName).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.textPrimary)
                        .lineLimit(1).layoutPriority(1)
                    Text(s.shortCwd).font(Typo.mono(10)).foregroundColor(Theme.textTertiary)
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 4)
                    modeTag(s)
                    Text(ago(s.lastUsed)).font(Typo.mono(10)).foregroundColor(Theme.textTertiary)
                        .frame(width: 40, alignment: .trailing)
                }
                .frame(height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(opening)
            .accessibilityLabel("\(s.displayName), \(s.shortCwd)")
            .accessibilityValue(on ? "selected" : "not selected")
            if let error = store.restoreErrors[s.id] { ErrorStrip(message: error).padding(.leading, 20) }
        }
    }

    @ViewBuilder
    private func modeTag(_ s: SavedSession) -> some View {
        if s.mode == .bypassPermissions {
            Text("OPENS IN MANUAL").tagStyle(Theme.amber)
                .help("Was in bypass mode: it reopens in Manual, switch it back yourself if you want")
        } else if let mode = s.mode {
            Text(ModeStyle(mode).chip).tagStyle(ModeStyle(mode).tint)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("Opens in new terminal tabs").font(Typo.mono(10)).foregroundColor(Theme.textTertiary)
            Spacer()
            pill("Not now", filled: false) { store.dismissRestore() }
            pill("Restore \(ticked.count)", filled: true) {
                store.restore(ids: Set(ticked.map(\.id)))
            }
            .disabled(ticked.isEmpty)
            .opacity(ticked.isEmpty ? 0.5 : 1)
        }
        .padding(.top, 4)
    }

    private func pill(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .foregroundColor(filled ? Theme.onAccent : Theme.textPrimary)
                .padding(.horizontal, 9).frame(height: 20)
                .background(Capsule().fill(filled ? Theme.cyan : Color.clear))
                .overlay(Capsule().strokeBorder(filled ? Color.clear : Theme.strong, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Registry ms timestamp → "2h05 ago".
    private func ago(_ ms: Double) -> String {
        guard ms > 0 else { return "" }
        return ElapsedText.format(Date().timeIntervalSince1970 - ms / 1000)
    }
}
