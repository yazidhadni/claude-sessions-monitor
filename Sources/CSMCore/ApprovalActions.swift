/// Buttons offered on an approval notification, built from the prompt on screen.
public struct ApprovalAction: Equatable {
    public enum Kind: Equatable {
        case button
        /// "Type something.": a reply field; the text goes through the menu's free-text entry.
        case reply
    }

    public var option: Int
    public var title: String
    public var kind: Kind
    public var destructive: Bool

    public var identifier: String { "opt-\(option)" }

    public init(option: Int, title: String, kind: Kind, destructive: Bool) {
        self.option = option
        self.title = title
        self.kind = kind
        self.destructive = destructive
    }
}

public enum ApprovalActions {
    public static let maxActions = 4
    public static let maxTitle = 32

    /// One action per option, at most `maxActions`: the first options plus always the last one
    /// (usually "No" / "Cancel"), so refusing is always possible from the notification.
    public static func forMenu(_ menu: PromptMenu) -> [ApprovalAction] {
        var options = menu.options
        if options.count > maxActions {
            options = Array(options.prefix(maxActions - 1)) + [options[options.count - 1]]
        }
        return options.map { option in
            if option.isFreeTextEntry {
                return ApprovalAction(option: option.number, title: "Reply…", kind: .reply, destructive: false)
            }
            return ApprovalAction(option: option.number, title: shorten(option.label), kind: .button,
                                  destructive: isRefusal(option.label))
        }
    }

    static func isRefusal(_ label: String) -> Bool {
        let l = label.lowercased()
        return l == "no" || l.hasPrefix("no,") || l.hasPrefix("no ") || l == "cancel"
    }

    static func shorten(_ label: String) -> String {
        guard label.count > maxTitle else { return label }
        return String(label.prefix(maxTitle - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
