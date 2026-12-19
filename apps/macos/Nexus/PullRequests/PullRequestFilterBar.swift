import SwiftUI

/// The Filter button, the active filters and Clear. Where the filters don't
/// fit, it says how many there are.
struct PullRequestFilterBar: View {
    let filters: PullRequestFilters
    @Binding var showsFilters: Bool
    let toggle: (PullRequestFilters.Option) -> Void
    let clearGroup: (PullRequestFilters.Group) -> Void
    let clear: () -> Void

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Button { showsFilters.toggle() } label: {
                HStack(spacing: Spacing.xs) {
                    Label("Filter", systemImage: "line.3.horizontal.decrease")
                    ShortcutHint("f")
                }
            }
            .buttonStyle(.nexus(.secondary))
            .fixedSize()
            .popover(isPresented: $showsFilters, arrowEdge: .bottom) {
                PullRequestFilterMenu(filters: filters, toggle: toggle, clear: clear) { showsFilters = false }
            }
            if filters.isActive {
                let groups = filters.activeGroups
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.xs) {
                        ForEach(groups) { group in
                            Button { clearGroup(group) } label: {
                                Text("\(filters.summary(of: group)) \(Image(systemName: "xmark"))")
                            }
                            .buttonStyle(.nexus(.secondary, compact: true))
                            .help("Remove the \(group.title) filter")
                            .accessibilityLabel("Remove filter \(filters.summary(of: group))")
                        }
                    }
                    .fixedSize()
                    Text("\(groups.count) \(groups.count == 1 ? "filter" : "filters")")
                        .textStyle(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize()
                        .help(groups.map(filters.summary(of:)).joined(separator: "\n"))
                }
                Button(action: clear) {
                    HStack(spacing: Spacing.xs) {
                        Text("Clear")
                        ShortcutHint("F")
                    }
                }
                .buttonStyle(.nexus(.plain, compact: true))
                .fixedSize()
                .help("Clear all filters (F)")
            }
            Spacer(minLength: 0)
        }
    }
}

struct PullRequestFilterMenu: View {
    let filters: PullRequestFilters
    let toggle: (PullRequestFilters.Option) -> Void
    let clear: () -> Void
    let close: () -> Void

    @State private var cursor = PullRequestFilters.Option.all[0]
    @State private var keys = ListKeys()
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(PullRequestFilters.Group.allCases) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title)
                        .textStyle(.caption, weight: .semibold)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, Spacing.sm)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.options) { option in row(option) }
                }
            }
            HStack(spacing: Spacing.sm) {
                Button(action: clear) {
                    HStack(spacing: Spacing.xs) {
                        Text("Clear")
                        ShortcutHint("F")
                    }
                }
                .buttonStyle(.nexus(.secondary))
                .listButton(action: clear)
                .disabled(!filters.isActive)
                Spacer(minLength: 0)
                Button(action: close) {
                    HStack(spacing: Spacing.xs) {
                        Text("Done")
                        ShortcutHint("esc")
                    }
                }
                .buttonStyle(.nexus(.secondary))
                .listButton(action: close)
            }
        }
        .padding(Spacing.md)
        .frame(width: Size.rowTitle)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down, action: handleKey)
        .onAppear { isFocused = true }
    }

    private func row(_ option: PullRequestFilters.Option) -> some View {
        Toggle(option.title, isOn: Binding { filters.contains(option) } set: { _ in
            cursor = option
            toggle(option)
        })
        .toggleStyle(.checkbox)
        .textStyle(.body)
        .foregroundStyle(Color.textPrimary)
        .padding(.horizontal, Spacing.sm)
        .frame(maxWidth: .infinity, minHeight: Size.control, alignment: .leading)
        .background {
            if option == cursor {
                RoundedRectangle(cornerRadius: Radius.md)
                    .fill(Color.accent.opacity(Opacity.tint))
                    .strokeBorder(Color.accent, lineWidth: isFocused ? Size.focusRing : 0)
            }
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        switch (press.key, press.characters) {
        case (.escape, _), (_, "h"), (_, "f"):
            close()
            return .handled
        case (_, "F"):
            clear()
            return .handled
        case (.space, _):
            toggle(cursor)
            return .handled
        default:
            break
        }
        let key: ListKeys.Key = switch press.key {
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .return: .returnKey
        default: .character(press.characters)
        }
        switch keys.handle(key) {
        case .unhandled: return .ignored
        case .pending: return .handled
        case let .command(command):
            perform(command)
            return .handled
        }
    }

    private func perform(_ command: ListCommand) {
        let options = PullRequestFilters.Option.all
        let index = options.firstIndex(of: cursor) ?? 0
        switch command {
        case .up: cursor = options[max(index - 1, 0)]
        case .down: cursor = options[min(index + 1, options.count - 1)]
        case .first: cursor = options[0]
        case .last: cursor = options[options.count - 1]
        case .open: toggle(cursor)
        case .copy: break
        }
    }
}
