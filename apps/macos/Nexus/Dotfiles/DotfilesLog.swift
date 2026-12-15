import Foundation

nonisolated struct DotfilesLog: Equatable, Sendable {
    struct Line: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case command, output
        }

        let id: Int
        let kind: Kind
        var text: String
    }

    private(set) var lines: [Line] = []
    private var decoder = UTF8StreamDecoder()
    private var lineIsOpen = false

    var isEmpty: Bool { lines.isEmpty }

    var text: String {
        lines.map { $0.kind == .command ? "$ \($0.text)" : $0.text }.joined(separator: "\n")
    }

    mutating func appendCommand(_ command: String) {
        appendText(decoder.flush())
        lines.append(Line(id: lines.count, kind: .command, text: command))
        lineIsOpen = false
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
            if index == 0, lineIsOpen, let last = lines.indices.last {
                lines[last].text = Self.strippingEscapes(lines[last].text + part)
            } else if !isLast || !part.isEmpty {
                lines.append(Line(id: lines.count, kind: .output, text: Self.strippingEscapes(String(part))))
            }
        }
        lineIsOpen = !(parts.last?.isEmpty ?? true)
    }

    /// Scripts print colors as CSI escape sequences: ESC, `[`, parameters,
    /// then a final byte from `@` to `~`.
    static func strippingEscapes(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        var result = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        var pending: [Unicode.Scalar] = []
        while let scalar = scalars.next() {
            if pending.isEmpty {
                if scalar == "\u{1B}" { pending = [scalar] } else { result.append(scalar) }
                continue
            }
            pending.append(scalar)
            if pending.count == 2 {
                if scalar != "[" {
                    result.append(contentsOf: pending)
                    pending = []
                }
            } else if (0x40 ... 0x7E).contains(scalar.value) {
                pending = []
            }
        }
        result.append(contentsOf: pending)
        return String(result)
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
