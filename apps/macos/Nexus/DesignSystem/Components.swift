import SwiftUI

// The design system's custom components (DESIGN.md, Components): button,
// badge and shortcut hint, plus the shared focus ring. Every value comes from
// Tokens.generated.swift.

// MARK: - Focus ring

extension View {
    /// Draws the design system's focus ring outside the view when `isVisible`.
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

// MARK: - Shortcut hint

/// Shows the keyboard shortcut for an action, such as `⌘R`.
struct ShortcutHint: View {
    let keys: String
    /// Inside a primary button the hint has no fill or border.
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

// MARK: - Badge

/// A status or count pill. Pair its color with a word or an icon.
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

    /// Tinted fills are opaque: the color mixed over `surface`.
    private var fill: Color {
        switch variant {
        case .neutral: Color.border
        default: Color.surface.mix(with: labelColor, by: Opacity.tint)
        }
    }
}

// MARK: - Button

/// The design system's button. Use it with `.buttonStyle(.nexus(.secondary))`.
struct NexusButtonStyle: ButtonStyle {
    enum Variant {
        case primary, secondary, destructive, plain
    }

    var variant: Variant
    /// The compact size, for row actions only. Not for primary buttons.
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

    /// The hover and pressed overlays of the content color.
    @ViewBuilder private var overlay: some View {
        if isEnabled {
            let strength = configuration.isPressed ? Opacity.pressed : (isHovered ? Opacity.hover : 0)
            RoundedRectangle(cornerRadius: Radius.md)
                .fill(content.opacity(strength))
                .allowsHitTesting(false)
        }
    }
}

/// Puts a button's icon `space.xs` from its label, at `size.icon`.
private struct NexusButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.xs) {
            configuration.icon
                .frame(width: Size.icon, height: Size.icon)
            configuration.title
        }
    }
}
