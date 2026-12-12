import SwiftUI

extension View {
    func focusRing(_ isVisible: Bool, radius: CGFloat) -> some View {
        overlay {
            if isVisible {
                RoundedRectangle(cornerRadius: radius + Size.focusGap + Size.focusRing / 2)
                    .strokeBorder(Color.accent, lineWidth: Size.focusRing)
                    .padding(-(Size.focusGap + Size.focusRing))
                    .allowsHitTesting(false)
            }
        }
    }
}

struct ShortcutHint: View {
    let keys: String
    var onAccent = false

    init(_ keys: String, onAccent: Bool = false) {
        self.keys = keys
        self.onAccent = onAccent
    }

    var body: some View {
        Text(keys)
            .textStyle(.code)
            .lineLimit(1)
            .foregroundStyle(onAccent ? Color.onAccent : Color.textSecondary)
            .padding(.horizontal, Spacing.xs)
            .frame(minWidth: Size.badge, minHeight: Size.badge, maxHeight: Size.badge)
            .background {
                if !onAccent {
                    RoundedRectangle(cornerRadius: Radius.sm)
                        .fill(Color.background)
                        .strokeBorder(Color.border, lineWidth: Size.border)
                }
            }
            .accessibilityLabel(Text("Shortcut \(keys)"))
    }
}

struct Badge: View {
    enum Variant {
        case neutral, accent, success, warning, error
    }

    let label: String
    var variant: Variant = .neutral
    var systemImage: String?
    var monospaced = false

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Size.iconSm, height: Size.iconSm)
                    .accessibilityHidden(true)
            }
            Text(label)
                .textStyle(monospaced ? .code : .caption, weight: .semibold)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(labelColor)
        .padding(.horizontal, Spacing.sm)
        .frame(height: Size.badge)
        .background(Capsule().fill(fill))
        .accessibilityElement(children: .combine)
    }

    private var labelColor: Color {
        switch variant {
        case .neutral: Color.textSecondary
        case .accent: Color.accent
        case .success: Color.success
        case .warning: Color.warning
        case .error: Color.error
        }
    }

    /// Opaque, so a badge looks the same on any background, including a selected row.
    private var fill: Color {
        switch variant {
        case .neutral: Color.border
        default: Color.surface.mix(with: labelColor, by: Opacity.tint)
        }
    }
}

struct NexusButtonStyle: ButtonStyle {
    enum Variant {
        case primary, secondary, destructive, plain
    }

    var variant: Variant
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        NexusButton(configuration: configuration, variant: variant, compact: compact)
    }
}

extension ButtonStyle where Self == NexusButtonStyle {
    static func nexus(_ variant: NexusButtonStyle.Variant, compact: Bool = false) -> NexusButtonStyle {
        NexusButtonStyle(variant: variant, compact: compact)
    }
}

private struct NexusButton: View {
    let configuration: ButtonStyleConfiguration
    let variant: NexusButtonStyle.Variant
    let compact: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .textStyle(compact ? .caption : .body, weight: .semibold)
            .lineLimit(1)
            .foregroundStyle(content)
            .labelStyle(NexusButtonLabelStyle())
            .padding(.horizontal, compact ? Spacing.sm : Spacing.md)
            .frame(height: compact ? Size.badge : Size.control)
            .background(background)
            .overlay(overlay)
            .contentShape(RoundedRectangle(cornerRadius: Radius.md))
            .focusRing(isFocused && isEnabled, radius: Radius.md)
            .opacity(isEnabled ? 1 : Opacity.disabled)
            .onHover { isHovered = $0 }
    }

    private var content: Color {
        switch variant {
        case .primary: Color.onAccent
        case .secondary: Color.textPrimary
        case .destructive: Color.error
        case .plain: Color.accent
        }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md)
        switch variant {
        case .primary:
            shape.fill(Color.accent)
        case .secondary, .destructive:
            shape.fill(Color.surface).strokeBorder(Color.borderStrong, lineWidth: Size.border)
        case .plain:
            Color.clear
        }
    }

    @ViewBuilder private var overlay: some View {
        if isEnabled {
            let strength = configuration.isPressed ? Opacity.pressed : (isHovered ? Opacity.hover : 0)
            RoundedRectangle(cornerRadius: Radius.md)
                .fill(content.opacity(strength))
                .allowsHitTesting(false)
        }
    }
}

private struct NexusButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.xs) {
            configuration.icon
                .frame(width: Size.icon, height: Size.icon)
            configuration.title
        }
    }
}

struct CodeBlock: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .textStyle(.code)
            .foregroundStyle(Color.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.md)
            .background {
                RoundedRectangle(cornerRadius: Radius.md)
                    .fill(Color.background)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
    }
}

struct NexusTextField: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var monospaced = false
    var isInvalid = false

    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(Color.textSecondary))
            .textFieldStyle(.plain)
            .labelsHidden()
            .textStyle(monospaced ? .code : .body)
            .foregroundStyle(Color.textPrimary)
            .focused($isFocused)
            .padding(.horizontal, Spacing.md)
            .frame(height: Size.control)
            .background {
                RoundedRectangle(cornerRadius: Radius.md)
                    .fill(Color.surface)
                    .strokeBorder(borderColor, lineWidth: Size.border)
            }
            .focusRing(isFocused && isEnabled, radius: Radius.md)
            .opacity(isEnabled ? 1 : Opacity.disabled)
    }

    private var borderColor: Color {
        if isInvalid { return Color.error }
        return isFocused ? Color.accent : Color.borderStrong
    }
}
