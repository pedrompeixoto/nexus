import Foundation

/// The newest output of a run. Every piece of output only costs its own length,
/// however long the line it continues is.
nonisolated struct DotfilesLog: Equatable, Sendable {
    static let maxLines = 10_000
    /// In characters. A longer line goes on in the next one.
    static let maxLineLength = 2_000

    struct Line: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case command, output
        }

        let id: Int
        let kind: Kind
        var text: String
        /// The rest of the line before it, which was too long.
        var continuesLine = false
    }

    private(set) var lines: [Line] = []
    /// Lines left out at the start, since only the newest are kept.
    private(set) var droppedLines = 0
    private var decoder = UTF8StreamDecoder()
    private var escapes = EscapeStripper()
    private var lineIsOpen = false
    private var openLineLength = 0
    private var nextID = 0

    var isEmpty: Bool { lines.isEmpty }

    var text: String {
        var text = droppedNotice.map { $0 + "\n" } ?? ""
        for (index, line) in lines.enumerated() {
            if index > 0, !line.continuesLine { text += "\n" }
            text += line.kind == .command ? "$ \(line.text)" : line.text
        }
        return text
    }

    var droppedNotice: String? {
        droppedLines > 0 ? "The first \(droppedLines.formatted()) lines were left out." : nil
    }

    mutating func appendCommand(_ command: String) {
        appendText(decoder.flush())
        closeLine()
        appendLine(.command, command)
        dropOldLines()
    }

    mutating func appendOutput(_ data: Data) {
        appendText(decoder.decode(data))
    }

    private mutating func appendText(_ text: String) {
        guard !text.isEmpty else { return }
        // Progress bars redraw a line with a bare carriage return; showing
        // each redraw as its own line keeps the text readable.
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            if !isLast || !part.isEmpty { appendToLine(part) }
            if !isLast { closeLine() }
        }
        dropOldLines()
    }

    private mutating func appendToLine(_ part: Substring) {
        if !lineIsOpen {
            appendLine(.output, "")
            lineIsOpen = true
        }
        appendVisible(escapes.strip(part))
    }

    private mutating func closeLine() {
        guard lineIsOpen else { return }
        // An escape sequence that the line cuts off is shown as it is.
        appendVisible(escapes.flush())
        lineIsOpen = false
    }

    private mutating func appendVisible(_ text: String) {
        var rest = text[...]
        while !rest.isEmpty {
            if openLineLength >= Self.maxLineLength { appendLine(.output, "", continuesLine: true) }
            let piece = rest.prefix(Self.maxLineLength - openLineLength)
            lines[lines.count - 1].text += piece
            openLineLength += piece.count
            rest = rest[piece.endIndex...]
        }
    }

    private mutating func appendLine(_ kind: Line.Kind, _ text: String, continuesLine: Bool = false) {
        lines.append(Line(id: nextID, kind: kind, text: text, continuesLine: continuesLine))
        nextID += 1
        openLineLength = 0
    }

    /// In bulk, since taking one off the front moves all the others.
    private mutating func dropOldLines() {
        guard lines.count > Self.maxLines + Self.maxLines / 10 else { return }
        let count = lines.count - Self.maxLines
        lines.removeFirst(count)
        droppedLines += count
    }
}

/// Scripts print colors as CSI escape sequences: ESC, `[`, parameters, then a
/// final byte from `@` to `~`. One can arrive in pieces, so this keeps its start
/// until the rest is there.
nonisolated struct EscapeStripper: Equatable, Sendable {
    private var pending: [Unicode.Scalar] = []

    mutating func strip(_ text: Substring) -> String {
        guard !pending.isEmpty || text.unicodeScalars.contains("\u{1B}") else { return String(text) }
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if pending.isEmpty {
                if scalar == "\u{1B}" { pending.append(scalar) } else { result.append(scalar) }
            } else if pending.count == 1, scalar != "[" {
                result.append(contentsOf: pending)
                result.append(scalar)
                pending.removeAll()
            } else if pending.count > 1, (0x40 ... 0x7E).contains(scalar.value) {
                pending.removeAll()
            } else {
                pending.append(scalar)
            }
        }
        return String(result)
    }

    /// The start of a sequence that never ended.
    mutating func flush() -> String {
        defer { pending.removeAll() }
        return String(String.UnicodeScalarView(pending))
    }
}

nonisolated struct UTF8StreamDecoder: Equatable, Sendable {
    private var pending = Data()

    mutating func decode(_ data: Data) -> String {
        var bytes = pending
        bytes.append(data)
        let cut = Self.completeLength(bytes)
        pending = Data(bytes[(bytes.startIndex + cut)...])
        return String(decoding: bytes.prefix(cut), as: UTF8.self)
    }

    mutating func flush() -> String {
        defer { pending = Data() }
        return String(decoding: pending, as: UTF8.self)
    }

    private static func completeLength(_ bytes: Data) -> Int {
        let array = [UInt8](bytes)
        var index = array.count - 1
        while index >= 0, index >= array.count - 4 {
            let byte = array[index]
            if byte & 0b1100_0000 != 0b1000_0000 {
                let length = switch byte {
                case 0b1111_0000...: 4
                case 0b1110_0000...: 3
                case 0b1100_0000...: 2
                default: 1
                }
                return index + length > array.count ? index : array.count
            }
            index -= 1
        }
        return array.count
    }
}
