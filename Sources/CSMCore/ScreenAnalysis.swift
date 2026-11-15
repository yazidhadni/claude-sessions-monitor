import Foundation

/// Claude Code permission modes. Raw values match the hooks' `permission_mode`.
public enum PermissionMode: String, Codable, CaseIterable {
    case manual = "default"
    case acceptEdits
    case plan
    case auto
    case bypassPermissions
    case dontAsk

    public init?(hookValue: String) {
        if hookValue == "manual" {
            self = .manual
        } else {
            self.init(rawValue: hookValue)
        }
    }

    public var label: String {
        switch self {
        case .manual: return "Manual"
        case .acceptEdits: return "Accept edits"
        case .plan: return "Plan"
        case .auto: return "Auto"
        case .bypassPermissions: return "Bypass"
        case .dontAsk: return "Don't ask"
        }
    }

    /// Footer text Claude Code shows for each mode (captured from v2.1.309).
    static let footerPatterns: [(String, PermissionMode)] = [
        ("manual mode on", .manual),
        ("accept edits on", .acceptEdits),
        ("plan mode on", .plan),
        ("auto mode on", .auto),
        ("bypass permissions on", .bypassPermissions),
    ]
}

public struct MenuOption: Codable, Equatable {
    public var number: Int
    public var label: String

    public init(number: Int, label: String) {
        self.number = number
        self.label = label
    }
}

/// A numbered choice Claude Code is waiting on (permission prompt, plan approval, question).
public struct PromptMenu: Codable, Equatable {
    public var title: String
    public var options: [MenuOption]
    public var selected: Int?
    public var context: [String]

    public init(title: String, options: [MenuOption], selected: Int?, context: [String]) {
        self.title = title
        self.options = options
        self.selected = selected
        self.context = context
    }
}

/// What the screen currently shows, as far as the monitor cares.
public struct ScreenState: Codable, Equatable {
    public var mode: PermissionMode?
    public var menu: PromptMenu?
    /// Text typed in the input box; nil when no input box is visible.
    public var inputText: String?

    public var inputEmpty: Bool { inputText?.isEmpty == true }

    public init(mode: PermissionMode? = nil, menu: PromptMenu? = nil, inputText: String? = nil) {
        self.mode = mode
        self.menu = menu
        self.inputText = inputText
    }
}

public enum ScreenAnalysis {
    public static func analyze(_ lines: [String]) -> ScreenState {
        let rules = lines.indices.filter { isRule(lines[$0]) }
        let input = inputBox(lines, rules: rules)
        return ScreenState(
            mode: mode(lines, after: rules.last),
            menu: input == nil ? menu(lines) : nil,
            inputText: input
        )
    }

    /// Solid horizontal rule framing the input box: "────────".
    static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count >= 20 && t.allSatisfy { $0 == "─" }
    }

    /// Mode indicator lives in the footer, below the input box's bottom rule.
    /// Only that area is searched so conversation text can't be mistaken for it.
    static func mode(_ lines: [String], after rule: Int?) -> PermissionMode? {
        let start = rule.map { $0 + 1 } ?? max(0, lines.count - 6)
        guard start < lines.count else { return nil }
        for line in lines[start...] {
            let lower = line.lowercased()
            for (pattern, mode) in PermissionMode.footerPatterns where lower.contains(pattern) {
                return mode
            }
        }
        return nil
    }

    /// Input box = a "❯" prompt line between two rules (the last such pair on screen).
    static func inputBox(_ lines: [String], rules: [Int]) -> String? {
        guard rules.count >= 2 else { return nil }
        for i in stride(from: rules.count - 1, through: 1, by: -1) {
            let top = rules[i - 1]
            let bottom = rules[i]
            guard bottom - top >= 2 else { continue }
            let body = lines[(top + 1)..<bottom]
            guard let first = body.first?.trimmingCharacters(in: .whitespaces), first.hasPrefix("❯") else { continue }
            // A numbered "❯ 1." line is a menu cursor, not the prompt.
            if optionMatch(first) != nil { continue }
            var text = body.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
            text.removeFirst()  // "❯"
            return stripHints(text).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// Remove chips Claude draws inside the input box that are not typed text (e.g. "[⧉ 1 line selected]").
    static func stripHints(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[⧉[^\]]*\]"#, with: "", options: .regularExpression)
    }

    static let footerHints = ["esc to cancel", "enter to select", "to navigate", "enter to confirm"]

    /// Numbered menu near the bottom, confirmed by a key-hint footer line below it.
    static func menu(_ lines: [String]) -> PromptMenu? {
        guard let hintIndex = lines.lastIndex(where: { line in
            let l = line.lowercased()
            return footerHints.contains { l.contains($0) }
        }) else { return nil }

        var options: [MenuOption] = []
        var selected: Int?
        var firstOptionIndex = hintIndex
        var i = hintIndex - 1
        var gap = 0
        while i >= 0 {
            let line = lines[i]
            if let (number, label, isSelected) = optionMatch(line) {
                options.insert(MenuOption(number: number, label: label), at: 0)
                if isSelected { selected = number }
                firstOptionIndex = i
                gap = 0
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty || (!options.isEmpty && gap < 2 && isContinuation(line)) {
                // Blank line, or a wrapped option label.
                gap += 1
                if gap > 3 { break }
            } else {
                break
            }
            i -= 1
        }
        guard options.count >= 2, options.first?.number == 1,
              options.map(\.number) == Array(1...options.count)
        else { return nil }

        var title = ""
        var context: [String] = []
        var j = firstOptionIndex - 1
        while j >= 0 && context.count < 8 {
            let t = lines[j].trimmingCharacters(in: .whitespaces)
            if isRule(lines[j]) {
                // Solid rule = top of the prompt box.
                if !title.isEmpty { break }
            } else if !t.isEmpty && t.allSatisfy({ $0 == "╌" }) {
                // Dashed rules frame the command preview inside the box.
            } else if !t.isEmpty {
                if title.isEmpty { title = t } else { context.insert(t, at: 0) }
            }
            j -= 1
        }
        return PromptMenu(title: title, options: options, selected: selected, context: context)
    }

    static func isContinuation(_ line: String) -> Bool {
        line.hasPrefix("     ")
    }

    /// "❯ 1. Yes" / "  2. No" → (number, label, selected)
    static func optionMatch(_ line: String) -> (Int, String, Bool)? {
        var t = Substring(line.trimmingCharacters(in: .whitespaces))
        var isSelected = false
        if t.hasPrefix("❯") {
            isSelected = true
            t = t.dropFirst().drop(while: { $0 == " " })
        }
        let digits = t.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count <= 2, let number = Int(digits) else { return nil }
        let rest = t.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        let label = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { return nil }
        return (number, label, isSelected)
    }
}
