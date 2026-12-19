import SwiftUI

/// The path of an SVG picture that's made of straight lines. Reads the
/// commands M, m, H, h, V, v and Z.
nonisolated struct PixelPath: Sendable {
    let path: Path

    init(_ data: String) {
        var path = Path()
        var point = CGPoint.zero
        var start = CGPoint.zero
        var command: Character = "M"
        let scanner = Scanner(string: data)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
        let commands = CharacterSet(charactersIn: "MmHhVvZz")
        reading: while !scanner.isAtEnd {
            if let found = scanner.scanCharacters(from: commands) {
                for close in found.dropLast() where close == "z" || close == "Z" {
                    path.closeSubpath()
                    point = start
                }
                command = found.last!
                if command == "z" || command == "Z" {
                    path.closeSubpath()
                    point = start
                    continue
                }
            }
            guard let value = scanner.scanDouble() else { break }
            switch command {
            case "M", "m":
                guard let y = scanner.scanDouble() else { break reading }
                point = command == "M" ? CGPoint(x: value, y: y) : CGPoint(x: point.x + value, y: point.y + y)
                start = point
                path.move(to: point)
                continue
            case "H": point.x = value
            case "h": point.x += value
            case "V": point.y = value
            case "v": point.y += value
            default: break reading
            }
            path.addLine(to: point)
        }
        self.path = path
    }
}

nonisolated struct PixelLayer: Sendable {
    let color: Color
    let shape: PixelPath

    init(_ color: UInt32, _ data: String) {
        self.color = Color(pixel: color)
        shape = PixelPath(data)
    }
}

nonisolated extension Color {
    /// For pictures only. Everything else takes its colors from the tokens.
    init(pixel: UInt32) {
        self.init(
            .sRGB, red: Double(pixel >> 16 & 0xFF) / 255, green: Double(pixel >> 8 & 0xFF) / 255, blue: Double(pixel & 0xFF) / 255
        )
    }
}

extension GraphicsContext {
    /// Without antialiasing, which would leave seams between the pixels.
    func fill(_ shape: PixelPath, _ color: Color) {
        fill(shape.path, with: .color(color), style: FillStyle(antialiased: false))
    }

    func fill(_ rect: CGRect, _ color: Color) {
        fill(Path(rect), with: .color(color), style: FillStyle(antialiased: false))
    }

    func draw(_ layers: [PixelLayer]) {
        for layer in layers { fill(layer.shape, layer.color) }
    }

    func moved(x: CGFloat, y: CGFloat, scale: CGFloat = 1) -> GraphicsContext {
        var context = self
        context.translateBy(x: x, y: y)
        context.scaleBy(x: scale, y: scale)
        return context
    }
}
