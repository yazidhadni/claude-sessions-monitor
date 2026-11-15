import CSMCore
import SwiftUI

/// 18 pt amber band across the top of an approval card: "▲ APPROVAL REQUIRED … 0:42".
struct HazardBand: View {
    let since: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .symbolEffect(.pulse, isActive: !reduceMotion)
                Text("Approval required").tagStyle(Theme.amber)
            }
            .foregroundColor(Theme.amber)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Theme.card))
            Spacer()
            if let since {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = context.date.timeIntervalSince(since)
                    Text(ElapsedText.clock(seconds))
                        .font(Typo.mono(10, seconds > 60 ? .bold : .medium)).monospacedDigit()
                        .foregroundColor(seconds > 60 ? Theme.amber : Theme.textPrimary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.card))
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 18)
        .background(HazardStripes(color: Theme.amber))
        .accessibilityHidden(true)
    }
}

/// Prompt title, command well and numbered options.
struct ApprovalBlock: View {
    let menu: PromptMenu
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    let onSubmitText: (Int, String) -> Void
    @State private var typingOption: Int?
    @State private var draftText = ""
    @FocusState private var draftFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(menu.title).font(Typo.approvalTitle).foregroundColor(Theme.textPrimary)
            if !menu.context.isEmpty { CommandWell(context: menu.context) }
            VStack(spacing: 4) {
                ForEach(menu.options, id: \.number) { option in
                    if typingOption == option.number {
                        FreeTextRow(text: $draftText, focused: $draftFocused) {
                            let answer = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !answer.isEmpty else { return }
                            onSubmitText(option.number, answer)
                            typingOption = nil
                        }
                    } else {
                        Button {
                            onSelect(option.number)
                            if option.isFreeTextEntry {
                                draftText = ""
                                typingOption = option.number
                                draftFocused = true
                            }
                        } label: {
                            OptionLabel(option: option, selected: menu.selected == option.number)
                        }
                        .buttonStyle(OptionButtonStyle(kind: OptionKind(option)))
                        .help(option.label)
                        .accessibilityLabel("Option \(option.number): \(option.label)")
                    }
                }
            }
            HStack {
                Spacer()
                Button {
                    typingOption = nil
                    onCancel()
                } label: {
                    HStack(spacing: 5) {
                        Text("esc").font(Typo.keycap)
                            .padding(.horizontal, 4).frame(height: 16)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.strong, lineWidth: 1))
                        Text("Cancel").font(Typo.mono(11))
                    }
                    .foregroundColor(Theme.textSecondary)
                    .frame(height: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Press Esc on this prompt")
            }
        }
    }
}

/// Terminal-style well with the command preview. A short label line ("Bash command") becomes its caption.
struct CommandWell: View {
    let context: [String]

    private var parts: (caption: String?, lines: [String]) {
        let shown = Array(context.suffix(3))
        guard let first = shown.first else { return (nil, []) }
        let lower = first.lowercased()
        let isLabel = ["command", "edit", "file", "write", "fetch", "search"].contains { lower.hasSuffix($0) }
            || (first.count < 24 && shown.count > 1 && !first.contains("/"))
        return isLabel ? (first, Array(shown.dropFirst())) : (nil, shown)
    }

    var body: some View {
        let (caption, lines) = parts
        VStack(alignment: .leading, spacing: 3) {
            if let caption {
                Text(caption).tagStyle(Theme.textTertiary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.amber)
                    Text(line).font(Typo.command).foregroundColor(Theme.textPrimary).lineLimit(2).textSelection(.enabled)
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.amber.opacity(0.25), lineWidth: 1))
    }
}

enum OptionKind {
    case primary
    case ghost
    case destructive

    init(_ option: MenuOption) {
        if option.number == 1 {
            self = .primary
        } else if option.label.lowercased().hasPrefix("no") {
            self = .destructive
        } else {
            self = .ghost
        }
    }
}

struct OptionLabel: View {
    let option: MenuOption
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("\(option.number)")
                .font(Typo.keycap)
                .frame(width: 16, height: 16)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.15)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.strong, lineWidth: 1))
            if selected {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
            }
            Text(option.label).font(Typo.option).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// Replaces an option row once its "Type something." entry is selected: a live text field,
/// matching the row's height so the list doesn't jump. Return submits; the row stays focused
/// until it does, same as Claude Code's own inline editing for this entry.
struct FreeTextRow: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil.line").font(.system(size: 10)).foregroundColor(Theme.amber)
                .frame(width: 16)
            TextField("Type your answer…", text: $text, onCommit: onSubmit)
                .textFieldStyle(.plain)
                .font(Typo.option).foregroundColor(Theme.textPrimary)
                .focused(focused)
        }
        .padding(.horizontal, 6)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.amber.opacity(0.4), lineWidth: 1))
    }
}

struct OptionButtonStyle: ButtonStyle {
    let kind: OptionKind

    func makeBody(configuration: Configuration) -> some View {
        OptionRowBody(configuration: configuration, kind: kind)
    }

    private struct OptionRowBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: OptionKind
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 5)
            configuration.label
                .foregroundColor(foreground)
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(border, lineWidth: kind == .primary ? 0 : 1))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hover)
                .onHover { hover = $0 }
        }

        private var foreground: Color {
            switch kind {
            case .primary: return Theme.onAccent
            case .ghost: return Theme.textPrimary
            case .destructive: return Theme.danger
            }
        }

        private var fill: Color {
            switch kind {
            case .primary: return hover ? Theme.amber.opacity(0.9) : Theme.amber
            case .ghost, .destructive: return hover ? Color.white.opacity(0.06) : .clear
            }
        }

        private var border: Color {
            guard hover else { return Theme.strong }
            return kind == .destructive ? Theme.danger.opacity(0.4) : Theme.amber.opacity(0.4)
        }
    }
}
