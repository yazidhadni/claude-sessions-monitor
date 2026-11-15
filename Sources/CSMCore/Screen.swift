import Foundation

/// Minimal VT100/xterm screen model: enough to know what Claude Code's inline TUI
/// currently shows (cursor moves, erase, scroll, deferred wrap). Colors and modes are ignored.
public final class Screen {
    public private(set) var rows: Int
    public private(set) var cols: Int

    private var grid: [[Character]]
    private var cx = 0
    private var cy = 0
    private var wrapPending = false
    private var savedCursor = (0, 0)
    private var scrollTop = 0
    private var scrollBottom: Int

    private enum State {
        case ground
        case escape
        case csi
        case osc          // OSC / DCS / APC / PM payload, until BEL or ESC \
        case oscEscape
        case skipOne      // charset designation: ESC ( B
    }

    private var state = State.ground
    private var csiParams: [UInt8] = []
    private var utf8Buffer: [UInt8] = []
    private var utf8Needed = 0

    private static let wideFiller: Character = "\u{0}"

    public init(rows: Int, cols: Int) {
        self.rows = max(1, rows)
        self.cols = max(1, cols)
        scrollBottom = self.rows - 1
        grid = Array(repeating: Array(repeating: " ", count: self.cols), count: self.rows)
    }

    public func resize(rows newRows: Int, cols newCols: Int) {
        let r = max(1, newRows)
        let c = max(1, newCols)
        var newGrid = Array(repeating: Array(repeating: Character(" "), count: c), count: r)
        // Keep the bottom-most rows: the TUI lives at the bottom of the screen.
        let offset = max(0, rows - r)
        for y in 0..<min(r, rows) {
            for x in 0..<min(c, cols) {
                newGrid[y][x] = grid[y + offset][x]
            }
        }
        grid = newGrid
        rows = r
        cols = c
        cy = min(max(0, cy - offset), r - 1)
        cx = min(cx, c - 1)
        scrollTop = 0
        scrollBottom = r - 1
        wrapPending = false
    }

    /// Visible text, one string per row, trailing spaces trimmed.
    public func lines() -> [String] {
        grid.map { row in
            var s = String()
            for ch in row where ch != Screen.wideFiller { s.append(ch) }
            while s.last == " " { s.removeLast() }
            return s
        }
    }

    public func feed(_ data: Data) {
        data.withUnsafeBytes { raw in
            for b in raw.bindMemory(to: UInt8.self) { feedByte(b) }
        }
    }

    public func feed(_ bytes: UnsafeRawBufferPointer) {
        for b in bytes.bindMemory(to: UInt8.self) { feedByte(b) }
    }

    // MARK: - Parser

    private func feedByte(_ b: UInt8) {
        switch state {
        case .ground:
            ground(b)
        case .escape:
            escape(b)
        case .csi:
            if b >= 0x40 && b <= 0x7E {
                executeCSI(final: b)
                state = .ground
            } else if b == 0x1B {
                state = .escape
            } else {
                csiParams.append(b)
            }
        case .osc:
            if b == 0x07 { state = .ground } else if b == 0x1B { state = .oscEscape }
        case .oscEscape:
            state = b == 0x5C ? .ground : .osc
        case .skipOne:
            state = .ground
        }
    }

    private func ground(_ b: UInt8) {
        if utf8Needed > 0 {
            if b & 0xC0 == 0x80 {
                utf8Buffer.append(b)
                utf8Needed -= 1
                if utf8Needed == 0 {
                    let s = String(decoding: utf8Buffer, as: UTF8.self)
                    utf8Buffer.removeAll(keepingCapacity: true)
                    for scalar in s.unicodeScalars { put(scalar) }
                }
                return
            }
            utf8Buffer.removeAll(keepingCapacity: true)
            utf8Needed = 0
        }
        switch b {
        case 0x1B:
            state = .escape
        case 0x0D:
            cx = 0
            wrapPending = false
        case 0x0A, 0x0B, 0x0C:
            lineFeed()
        case 0x08:
            cx = max(0, cx - 1)
            wrapPending = false
        case 0x09:
            cx = min(cols - 1, (cx / 8 + 1) * 8)
            wrapPending = false
        case 0x00..<0x20, 0x7F:
            break
        case 0x20..<0x7F:
            put(Unicode.Scalar(b))
        case 0xC0..<0xE0:
            utf8Buffer = [b]
            utf8Needed = 1
        case 0xE0..<0xF0:
            utf8Buffer = [b]
            utf8Needed = 2
        case 0xF0..<0xF8:
            utf8Buffer = [b]
            utf8Needed = 3
        default:
            break
        }
    }

    private func escape(_ b: UInt8) {
        state = .ground
        switch b {
        case UInt8(ascii: "["):
            csiParams.removeAll(keepingCapacity: true)
            state = .csi
        case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"), UInt8(ascii: "^"):
            state = .osc
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "*"), UInt8(ascii: "+"):
            state = .skipOne
        case UInt8(ascii: "7"):
            savedCursor = (cx, cy)
        case UInt8(ascii: "8"):
            (cx, cy) = savedCursor
            clampCursor()
        case UInt8(ascii: "D"):
            lineFeed()
        case UInt8(ascii: "E"):
            cx = 0
            lineFeed()
        case UInt8(ascii: "M"):
            reverseIndex()
        case UInt8(ascii: "c"):
            eraseAll()
            cx = 0
            cy = 0
        default:
            break
        }
    }

    private func executeCSI(final: UInt8) {
        let isPrivate = csiParams.first.map { $0 == UInt8(ascii: "?") || $0 == UInt8(ascii: ">") || $0 == UInt8(ascii: "<") || $0 == UInt8(ascii: "=") } ?? false
        let hasIntermediate = csiParams.contains { $0 >= 0x20 && $0 <= 0x2F }
        if isPrivate || hasIntermediate { return }  // modes, kitty keyboard, cursor style: no effect on text
        let params = String(decoding: csiParams, as: UTF8.self)
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0.split(separator: ":").first ?? "") ?? 0 }
        func p(_ i: Int, _ def: Int) -> Int {
            i < params.count && params[i] > 0 ? params[i] : def
        }
        wrapPending = false
        switch final {
        case UInt8(ascii: "A"): cy = max(0, cy - p(0, 1))
        case UInt8(ascii: "B"): cy = min(rows - 1, cy + p(0, 1))
        case UInt8(ascii: "C"): cx = min(cols - 1, cx + p(0, 1))
        case UInt8(ascii: "D"): cx = max(0, cx - p(0, 1))
        case UInt8(ascii: "E"): cy = min(rows - 1, cy + p(0, 1)); cx = 0
        case UInt8(ascii: "F"): cy = max(0, cy - p(0, 1)); cx = 0
        case UInt8(ascii: "G"), UInt8(ascii: "`"): cx = min(cols - 1, p(0, 1) - 1)
        case UInt8(ascii: "d"): cy = min(rows - 1, p(0, 1) - 1)
        case UInt8(ascii: "H"), UInt8(ascii: "f"):
            cy = min(rows - 1, p(0, 1) - 1)
            cx = min(cols - 1, p(1, 1) - 1)
        case UInt8(ascii: "J"): eraseDisplay(params.first ?? 0)
        case UInt8(ascii: "K"): eraseLine(params.first ?? 0)
        case UInt8(ascii: "L"): insertLines(p(0, 1))
        case UInt8(ascii: "M"): deleteLines(p(0, 1))
        case UInt8(ascii: "P"): deleteChars(p(0, 1))
        case UInt8(ascii: "@"): insertChars(p(0, 1))
        case UInt8(ascii: "X"):
            for x in cx..<min(cols, cx + p(0, 1)) { grid[cy][x] = " " }
        case UInt8(ascii: "S"): for _ in 0..<p(0, 1) { scrollUp() }
        case UInt8(ascii: "T"): for _ in 0..<p(0, 1) { scrollDown() }
        case UInt8(ascii: "r"):
            scrollTop = min(rows - 1, p(0, 1) - 1)
            scrollBottom = min(rows - 1, p(1, rows) - 1)
            if scrollTop >= scrollBottom {
                scrollTop = 0
                scrollBottom = rows - 1
            }
            cx = 0
            cy = 0
        case UInt8(ascii: "s"): savedCursor = (cx, cy)
        case UInt8(ascii: "u"): (cx, cy) = savedCursor; clampCursor()
        default: break
        }
    }

    // MARK: - Grid operations

    private func put(_ scalar: Unicode.Scalar) {
        let w = Screen.width(of: scalar)
        if w == 0 { return }
        if wrapPending {
            cx = 0
            lineFeed()
        }
        if w == 2 && cx == cols - 1 {
            grid[cy][cx] = " "
            cx = 0
            lineFeed()
        }
        grid[cy][cx] = Character(scalar)
        if w == 2 && cx + 1 < cols { grid[cy][cx + 1] = Screen.wideFiller }
        let next = cx + w
        if next >= cols {
            cx = cols - 1
            wrapPending = true
        } else {
            cx = next
        }
    }

    private func lineFeed() {
        wrapPending = false
        if cy == scrollBottom {
            scrollUp()
        } else if cy < rows - 1 {
            cy += 1
        }
    }

    private func reverseIndex() {
        wrapPending = false
        if cy == scrollTop {
            scrollDown()
        } else if cy > 0 {
            cy -= 1
        }
    }

    private func blankRow() -> [Character] {
        Array(repeating: " ", count: cols)
    }

    private func scrollUp() {
        grid.remove(at: scrollTop)
        grid.insert(blankRow(), at: scrollBottom)
    }

    private func scrollDown() {
        grid.remove(at: scrollBottom)
        grid.insert(blankRow(), at: scrollTop)
    }

    private func insertLines(_ n: Int) {
        guard cy >= scrollTop && cy <= scrollBottom else { return }
        for _ in 0..<min(n, scrollBottom - cy + 1) {
            grid.remove(at: scrollBottom)
            grid.insert(blankRow(), at: cy)
        }
    }

    private func deleteLines(_ n: Int) {
        guard cy >= scrollTop && cy <= scrollBottom else { return }
        for _ in 0..<min(n, scrollBottom - cy + 1) {
            grid.remove(at: cy)
            grid.insert(blankRow(), at: scrollBottom)
        }
    }

    private func deleteChars(_ n: Int) {
        let count = min(n, cols - cx)
        grid[cy].removeSubrange(cx..<(cx + count))
        grid[cy].append(contentsOf: Array(repeating: " ", count: count))
    }

    private func insertChars(_ n: Int) {
        let count = min(n, cols - cx)
        grid[cy].insert(contentsOf: Array(repeating: " ", count: count), at: cx)
        grid[cy].removeLast(count)
    }

    private func eraseLine(_ mode: Int) {
        switch mode {
        case 0: for x in cx..<cols { grid[cy][x] = " " }
        case 1: for x in 0...cx { grid[cy][x] = " " }
        default: grid[cy] = blankRow()
        }
    }

    private func eraseDisplay(_ mode: Int) {
        switch mode {
        case 0:
            eraseLine(0)
            for y in (cy + 1)..<rows { grid[y] = blankRow() }
        case 1:
            eraseLine(1)
            for y in 0..<cy { grid[y] = blankRow() }
        default:
            eraseAll()
        }
    }

    private func eraseAll() {
        for y in 0..<rows { grid[y] = blankRow() }
    }

    private func clampCursor() {
        cx = min(max(0, cx), cols - 1)
        cy = min(max(0, cy), rows - 1)
        wrapPending = false
    }

    /// Terminal cell width of a scalar (approximation of wcwidth).
    static func width(of s: Unicode.Scalar) -> Int {
        let v = s.value
        switch v {
        case 0x0300...0x036F, 0x200B...0x200F, 0x20D0...0x20FF, 0xFE00...0xFE0F, 0xE0100...0xE01EF:
            return 0
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F680...0x1F6FF, 0x1F900...0x1F9FF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }
}
