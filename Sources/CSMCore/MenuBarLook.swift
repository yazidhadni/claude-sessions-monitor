/// What the single top-bar icon shows. Needs-you wins over working; nothing else is ever added
/// to the top bar.
public enum MenuBarLook: Equatable {
    case quiet
    case working(Int)
    case needsYou(Int)

    public init(approvals: Int, working: Int) {
        if approvals > 0 {
            self = .needsYou(approvals)
        } else if working > 0 {
            self = .working(working)
        } else {
            self = .quiet
        }
    }

    /// Text after the symbol ("" when quiet).
    public var count: String {
        switch self {
        case .quiet: return ""
        case .working(let n), .needsYou(let n): return " \(n)"
        }
    }

    public var accessibilityDescription: String {
        switch self {
        case .quiet: return "Claude sessions: all quiet"
        case .working(let n): return "\(n) Claude session\(n == 1 ? "" : "s") working"
        case .needsYou(let n): return "\(n) Claude session\(n == 1 ? " needs" : "s need") you"
        }
    }
}
