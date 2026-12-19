import AppKit
import SwiftUI

struct CommandPaletteView: View {
    @Bindable var model: CommandPaletteModel
    var width = Size.palette
    var maxResultsHeight: CGFloat = .infinity
    let onKey: (PaletteKey) -> Void
    let onRun: (PaletteRow) -> Void

    @State private var resultsHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            queryBar
            divider
            results
            divider
            footer
        }
        .frame(width: width)
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.lg)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command palette")
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.border)
            .frame(height: Size.border)
    }

    private var queryBar: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .resizable()
                .scaledToFit()
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            PaletteQueryField(text: $model.query, placeholder: model.placeholder, onKey: onKey)
                .frame(height: TextStyle.headline.lineHeight)
            ShortcutHint("esc")
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Lazy, so a key only costs the rows in view.
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.rows.isEmpty {
                        noResults
                    } else {
                        ForEach(model.groups) { group in
                            Text(group.title)
                                .textStyle(.caption)
                                .foregroundStyle(Color.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.horizontal, Spacing.md)
                                .padding(.top, Spacing.sm)
                                .padding(.bottom, Spacing.xs)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.rows) { row in
                                PaletteRowView(row: row, isSelected: row.id == model.selectedRow?.id) { onRun(row) }
                                    .id(row.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, Spacing.xs)
                .padding(.bottom, Spacing.xs)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultsHeight = $0 }
            }
            .frame(height: min(resultsHeight, maxResultsHeight))
            .onChange(of: model.selectedRow?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private var noResults: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Nothing matches “\(model.query)”")
                .textStyle(.body)
                .foregroundStyle(Color.textPrimary)
            Text(model.actionsTarget == nil
                ? "Check the spelling, or clear the search to see recent items and this screen's actions."
                : "Clear the search to see every action for this item.")
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
            Button {
                model.clearQuery()
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text("Clear search")
                    ShortcutHint("↵")
                }
            }
            .buttonStyle(.nexus(.secondary))
            .focusable(false)
            .padding(.top, Spacing.xs)
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: Spacing.md) {
            footerHint("↑↓", "move")
            footerHint("↵", model.selectedRow?.entry.kind.verb ?? "clear")
            if model.actionsTarget != nil {
                footerHint("tab", "back")
            } else if model.selectedRow?.entry.actions.isEmpty == false {
                footerHint("tab", "actions")
            }
            footerHint("esc", "close")
            Spacer(minLength: 0)
        }
        .textStyle(.caption)
        .foregroundStyle(Color.textSecondary)
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
    }

    private func footerHint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: Spacing.xs) {
            ShortcutHint(keys)
            Text(label)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PaletteRowView: View {
    let row: PaletteRow
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.md) {
                Image(systemName: row.entry.systemImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Size.icon, height: Size.icon)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityHidden(true)
                Text(highlighted(row.entry.title, row.titleMatches))
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Spacing.sm)
                if let detail = row.entry.detail {
                    Text(highlighted(detail, row.detailMatches))
                        .textStyle(.code)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                ForEach(row.hints(isSelected: isSelected), id: \.self) { hint in
                    ShortcutHint(hint)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.md)
                ZStack {
                    if isSelected {
                        shape.fill(Color.accent.opacity(Opacity.tint))
                    }
                    shape.fill(Color.textPrimary.opacity(isHovered ? Opacity.hover : 0))
                }
            }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityLabel([row.entry.title, row.entry.detail, row.entry.shortcut.map { "shortcut \($0)" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func highlighted(_ text: String, _ matches: [Int]) -> AttributedString {
        guard !matches.isEmpty else { return AttributedString(text) }
        let matched = Set(matches)
        var result = AttributedString()
        var run = ""
        var runIsMatched = false
        func endRun() {
            var piece = AttributedString(run)
            if runIsMatched { piece.foregroundColor = Color.accent }
            result += piece
            run = ""
        }
        for (offset, character) in text.enumerated() {
            if matched.contains(offset) != runIsMatched {
                endRun()
                runIsMatched.toggle()
            }
            run.append(character)
        }
        endRun()
        return result
    }
}

/// An AppKit field, because its key bindings deliver ↑ ↓ ⌃p ⌃n ↵ tab and esc
/// as commands before the field acts on them.
struct PaletteQueryField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onKey: (PaletteKey) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> PaletteTextField {
        let field = PaletteTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: TextStyle.headline.size, weight: .regular)
        field.textColor = NSColor(Color.textPrimary)
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: PaletteTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
                .font: field.font as Any,
                .foregroundColor: NSColor(Color.textSecondary),
            ])
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteQueryField

        init(_ parent: PaletteQueryField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let key = PaletteKey(command: selector) else { return false }
            parent.onKey(key)
            return true
        }
    }
}

final class PaletteTextField: NSTextField {}
