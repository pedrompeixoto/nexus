import AppKit
import SwiftUI

/// One of the design system's five text styles (`font.style.*`). The values
/// live in `Tokens.generated.swift`; apply a style with `.textStyle(_:)`.
nonisolated struct TextStyle: Sendable {
    let size: CGFloat
    let lineHeight: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    /// The platform text style this style scales with when the user changes
    /// the text size.
    let scalesWith: Font.TextStyle
}

extension View {
    /// Sets the font and line height of a design system text style. Pass a
    /// weight to override the style's own, as components such as buttons and
    /// badges do.
    func textStyle(_ style: TextStyle, weight: Font.Weight? = nil) -> some View {
        modifier(TextStyleModifier(style: style, weight: weight ?? style.weight))
    }
}

private struct TextStyleModifier: ViewModifier {
    let style: TextStyle
    let weight: Font.Weight
    @ScaledMetric private var size: CGFloat
    @ScaledMetric private var lineHeight: CGFloat

    init(style: TextStyle, weight: Font.Weight) {
        self.style = style
        self.weight = weight
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.scalesWith)
        _lineHeight = ScaledMetric(wrappedValue: style.lineHeight, relativeTo: style.scalesWith)
    }

    func body(content: Content) -> some View {
        // Grow each line from the font's own height to the style's line
        // height: half the difference above and below, the rest between lines.
        let extra = max(0, lineHeight - naturalLineHeight)
        content
            .font(.system(size: size, weight: weight, design: style.design))
            .lineSpacing(extra)
            .padding(.vertical, extra / 2)
    }

    private var naturalLineHeight: CGFloat {
        let font = style.design == .monospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight.nsWeight)
            : NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
        return ceil(font.ascender - font.descender + font.leading)
    }
}

private extension Font.Weight {
    var nsWeight: NSFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}
