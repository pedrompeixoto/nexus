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
        /// Stands in for a status that's still loading.
        case placeholder
    }

    let label: String
    var variant: Variant = .neutral
    var systemImage: String?
    var monospaced = false
    /// For a label that doesn't say it all, such as a placeholder's.
    var accessibilityLabel: String?

    var spokenLabel: String { accessibilityLabel ?? label }
    /// Drops the label, for a row too narrow for it. Only a badge with an
    /// icon drops it; the label is then its accessible name and tooltip.
    var iconOnly = false

    private var isIconOnly: Bool { iconOnly && systemImage != nil }

    var body: some View {
        if isIconOnly {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(spokenLabel))
                .help(spokenLabel)
        } else {
            content
                .accessibilityElement(children: .combine)
                .accessibilityLabel(spokenLabel, isEnabled: accessibilityLabel != nil)
        }
    }

    private var content: some View {
        HStack(spacing: Spacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Size.iconSm, height: Size.iconSm)
                    .accessibilityHidden(true)
            }
            if !isIconOnly {
                Text(label)
                    .textStyle(monospaced ? .code : .caption, weight: .semibold)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundStyle(labelColor)
        .padding(.horizontal, Spacing.sm)
        .frame(height: Size.badge)
        .background {
            Capsule()
                .fill(fill)
                .strokeBorder(variant == .placeholder ? Color.border : .clear, lineWidth: Size.border)
        }
    }

    private var labelColor: Color {
        switch variant {
        case .neutral, .placeholder: Color.textSecondary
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
        case .placeholder: Color.surface
        default: Color.surface.mix(with: labelColor, by: Opacity.tint)
        }
    }
}

extension View {
    /// For a button inside a list that takes focus itself. There, `isFocused`
    /// is about the list, so the button's ring follows its own focus. ↵ runs
    /// it, if the list ignores ↵ while it doesn't have focus itself.
    func listButton(action: @escaping () -> Void) -> some View {
        modifier(ListButtonModifier(action: action))
    }

    /// For the content of a list that takes focus itself. The list's own
    /// `FocusState` is also true when a button inside the list has focus; this
    /// is true only for the list.
    func readsListFocus(_ listHasFocus: Binding<Bool>) -> some View {
        modifier(ListFocusReader(listHasFocus: listHasFocus))
    }
}

private struct ListFocusReader: ViewModifier {
    @Binding var listHasFocus: Bool
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.onChange(of: isFocused, initial: true) { listHasFocus = isFocused }
    }
}

private struct ListButtonModifier: ViewModifier {
    let action: () -> Void
    @FocusState private var hasFocus: Bool

    func body(content: Content) -> some View {
        content
            .focused($hasFocus)
            .onKeyPress(.return) {
                action()
                return .handled
            }
            .environment(\.hasOwnFocus, hasFocus)
    }
}

private extension EnvironmentValues {
    @Entry var hasOwnFocus: Bool?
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
    @Environment(\.hasOwnFocus) private var hasOwnFocus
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
            .focusRing((hasOwnFocus ?? isFocused) && isEnabled, radius: Radius.md)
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

struct StateMessage<Detail: View, Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder let detail: Detail
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: systemImage)
                .textStyle(.title)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            Text(title)
                .textStyle(.headline)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .textStyle(.body)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
            detail
            HStack(spacing: Spacing.sm) {
                actions
            }
            .padding(.top, Spacing.sm)
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NexusTextField<Trailing: View>: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var monospaced = false
    var help: String?
    var error: String?
    @ViewBuilder var trailing: Trailing

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            HStack(spacing: Spacing.sm) {
                field
                trailing
            }
            if let message = error ?? help {
                Text(message)
                    .textStyle(.caption)
                    .foregroundStyle(error == nil ? Color.textSecondary : Color.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var field: some View {
        TextField(label, text: $text, prompt: placeholderText)
            .textFieldStyle(.plain)
            .textStyle(monospaced ? .code : .body)
            .foregroundStyle(Color.textPrimary)
            .autocorrectionDisabled()
            .focused($isFocused)
            .onExitCommand { isFocused = false }
            .padding(.horizontal, Spacing.md)
            .frame(height: Size.control)
            .background {
                RoundedRectangle(cornerRadius: Radius.md)
                    .fill(Color.surface)
                    .strokeBorder(borderColor, lineWidth: Size.border)
            }
            .focusRing(isFocused && isEnabled, radius: Radius.md)
            .opacity(isEnabled ? 1 : Opacity.disabled)
            .accessibilityHint(error ?? help ?? "")
    }

    private var placeholderText: Text {
        Text(placeholder)
            .font(.system(size: TextStyle.body.size, weight: TextStyle.body.weight))
            .foregroundStyle(Color.textSecondary)
    }

    private var borderColor: Color {
        if isFocused { return Color.accent }
        return error == nil ? Color.borderStrong : Color.error
    }
}

/// Text of more than a line, such as a comment. It's as high as its text. esc
/// leaves it.
struct NexusTextEditor<ID: Hashable>: View {
    let label: String
    @Binding var text: String
    var help: String?
    let focus: FocusState<ID?>.Binding
    let id: ID
    let leave: () -> Void

    private static var minLines: Int { 3 }
    /// What the platform's text view adds on each side of a line.
    private static var linePadding: CGFloat { NSTextContainer().lineFragmentPadding }

    private var isFocused: Bool { focus.wrappedValue == id }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            // The editor takes any height it gets, so the same text sets it. The
            // space keeps a last line that's still empty.
            ZStack(alignment: .topLeading) {
                Text(" ").lineLimit(Self.minLines, reservesSpace: true)
                Text(text + " ").fixedSize(horizontal: false, vertical: true)
            }
            .textStyle(.body)
            .padding(.horizontal, Self.linePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .overlay {
                TextEditor(text: $text)
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .focused(focus, equals: id)
                    .onKeyPress(.escape) {
                        leave()
                        return .handled
                    }
                    .accessibilityLabel(label)
                    .accessibilityHint(help ?? "")
            }
            .padding(.horizontal, Spacing.md - Self.linePadding)
            .padding(.vertical, Spacing.sm)
            .background {
                RoundedRectangle(cornerRadius: Radius.md)
                    .fill(Color.surface)
                    .strokeBorder(isFocused ? Color.accent : Color.borderStrong, lineWidth: Size.border)
            }
            .focusRing(isFocused, radius: Radius.md)
            if let help {
                Text(help)
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Filters the list below it as the user types. The list's keys work from the
/// field: ↑ ↓ ⌃p ⌃n and ↵. esc leaves it and keeps the text.
struct NexusSearchField: View {
    let label: String
    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    let perform: (ListCommand) -> Void
    let leave: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.textSecondary)
                .frame(width: Size.icon, height: Size.icon)
                .accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(label).foregroundStyle(Color.textSecondary))
                .textFieldStyle(.plain)
                .textStyle(.body)
                .foregroundStyle(Color.textPrimary)
                .autocorrectionDisabled()
                .focused(isFocused)
                .onKeyPress(phases: [.down, .repeat], action: handleKey)
                .onSubmit { perform(.open) }
                .onExitCommand(perform: leave)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark")
                        .frame(width: Size.icon, height: Size.icon)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.textSecondary)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            } else if !isFocused.wrappedValue {
                ShortcutHint("/")
            }
        }
        .padding(.leading, Spacing.sm)
        .padding(.trailing, Spacing.xs)
        .frame(height: Size.control)
        .background {
            RoundedRectangle(cornerRadius: Radius.md)
                .fill(Color.surface)
                .strokeBorder(isFocused.wrappedValue ? Color.accent : Color.borderStrong, lineWidth: Size.border)
        }
        .focusRing(isFocused.wrappedValue, radius: Radius.md)
        .contentShape(Rectangle())
        .onTapGesture { isFocused.wrappedValue = true }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let isControl = press.modifiers.contains(.control)
        switch press.key {
        case .upArrow: perform(.up)
        case .downArrow: perform(.down)
        case "p" where isControl: perform(.up)
        case "n" where isControl: perform(.down)
        default: return .ignored
        }
        return .handled
    }
}

extension NexusTextField where Trailing == EmptyView {
    init(label: String, text: Binding<String>, placeholder: String = "", monospaced: Bool = false, help: String? = nil, error: String? = nil) {
        self.init(label: label, text: text, placeholder: placeholder, monospaced: monospaced, help: help, error: error) { EmptyView() }
    }
}
