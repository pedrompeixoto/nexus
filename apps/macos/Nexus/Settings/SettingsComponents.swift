import SwiftUI

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .textStyle(.headline)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Group(subviews: content) { rows in
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle()
                                .fill(Color.border)
                                .frame(height: Size.border)
                                .padding(.leading, Spacing.md)
                        }
                        row
                    }
                }
            }
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct SettingsRow<Subtitle: View, Control: View>: View {
    let title: String
    @ViewBuilder let subtitle: Subtitle
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                subtitle
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .contain)
    }
}

extension SettingsRow where Subtitle == Text {
    init(_ title: String, subtitle: String, @ViewBuilder control: () -> Control) {
        self.init(title: title, subtitle: { Text(subtitle) }, control: control)
    }
}

struct SettingsTextRow<Trailing: View>: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var help: String
    var error: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        NexusTextField(label: label, text: $text, placeholder: placeholder, monospaced: true, help: help, error: error) {
            trailing
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
    }
}

extension SettingsTextRow where Trailing == EmptyView {
    init(label: String, text: Binding<String>, placeholder: String = "", help: String, error: String?) {
        self.init(label: label, text: text, placeholder: placeholder, help: help, error: error) { EmptyView() }
    }
}

struct SettingsStatus: View {
    enum Tone {
        case neutral, success, warning
    }

    let tone: Tone
    let systemImage: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            Text(text)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch tone {
        case .neutral: Color.textSecondary
        case .success: Color.success
        case .warning: Color.warning
        }
    }
}
