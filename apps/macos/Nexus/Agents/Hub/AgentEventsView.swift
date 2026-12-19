import SwiftUI

/// Every event as it arrived, newest first.
struct AgentEventsView: View, Equatable {
    static let maxRows = 500

    let telemetry: AgentTelemetry
    let filter: AgentFilter
    @Bindable var screen: AgentsScreen
    /// By `AgentSession` key.
    let names: [String: String]
    @FocusState.Binding var isSearching: Bool
    let leaveSearch: () -> Void

    /// So that an agent's change of state doesn't search every event again.
    /// New events do, because the telemetry is observed.
    static func == (a: Self, b: Self) -> Bool {
        a.telemetry === b.telemetry && a.filter == b.filter && a.screen === b.screen && a.names == b.names
    }

    var body: some View {
        let found = EventSearch(screen.search).filter(telemetry.events.lazy.filter(filter.includes)) { names[$0] }
        let counts = Dictionary(grouping: found, by: \.group).mapValues(\.count)
        let rows = found.filter { !screen.hiddenGroups.contains($0.group) }
        VStack(alignment: .leading, spacing: Spacing.sm) {
            searchField
            filters(counts)
            if rows.isEmpty {
                empty
            } else {
                list(rows)
            }
        }
        .padding([.horizontal, .top], Spacing.lg)
    }

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            TextField("Search any detail", text: $screen.search)
                .textFieldStyle(.roundedBorder)
                .focused($isSearching)
                .onExitCommand(perform: leaveSearch)
                .accessibilityLabel("Search events")
            ShortcutHint("/")
        }
    }

    private func filters(_ counts: [TelemetryGroup: Int]) -> some View {
        FlowRow(spacing: Spacing.xs) {
            ForEach(TelemetryGroup.allCases) { group in
                let isShown = !screen.hiddenGroups.contains(group)
                Button {
                    if isShown { screen.hiddenGroups.insert(group) } else { screen.hiddenGroups.remove(group) }
                } label: {
                    Text("\(Image(systemName: isShown ? "checkmark" : "eye.slash")) \(group.title) \(counts[group] ?? 0)")
                }
                .buttonStyle(.nexus(isShown ? .secondary : .plain, compact: true))
                .help("\(isShown ? "Hide" : "Show") \(group.title.lowercased()) events")
                .accessibilityAddTraits(isShown ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var empty: some View {
        let isFiltered = !screen.search.isEmpty || !screen.hiddenGroups.isEmpty
        StateMessage(
            systemImage: "list.bullet.rectangle", title: isFiltered ? "No matching events" : "No events yet",
            message: isFiltered ? "No event matches the search and the groups shown." : "Events show up here while an agent works."
        ) {
            EmptyView()
        } actions: {
            if isFiltered {
                Button("Clear filters") {
                    screen.search = ""
                    screen.hiddenGroups = []
                }
                .buttonStyle(.nexus(.secondary))
            }
        }
    }

    private func list(_ rows: [TelemetryEvent]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows.suffix(Self.maxRows).reversed()) { event in
                    EventRow(event: event, sessionName: filter == .all ? names[event.sessionKey] ?? AgentSession.nickname(for: event.sessionID) : nil) {
                        screen.inspected = event
                    }
                    Rectangle()
                        .fill(Color.border)
                        .frame(height: Size.border)
                }
                if rows.count > Self.maxRows {
                    Text("Showing the newest \(Self.maxRows) of \(rows.count). Search to find older ones.")
                        .textStyle(.caption)
                        .foregroundStyle(Color.textSecondary)
                        .padding(Spacing.md)
                }
            }
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
            .padding(.bottom, Spacing.lg)
        }
    }
}

/// Like an `HStack` that wraps.
private struct FlowRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let frames = frames(width: proposal.width ?? .infinity, subviews)
        return frames.reduce(CGRect.zero) { $0.union($1) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func frames(width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
            }
            defer {
                origin.x += size.width + spacing
                lineHeight = max(lineHeight, size.height)
            }
            return CGRect(origin: origin, size: size)
        }
    }
}

private struct EventRow: View {
    let event: TelemetryEvent
    let sessionName: String?
    let inspect: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: inspect) {
            HStack(spacing: Spacing.sm) {
                Text(event.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize()
                EventIcon(event: event)
                Text(verbatim: event.name)
                    .foregroundStyle(Color.textPrimary)
                    .layoutPriority(1)
                if let sessionName {
                    Text(verbatim: sessionName)
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: Size.sidebar / 2, alignment: .leading)
                        .help(sessionName)
                }
                if event.agentID != nil, let agent = event.agentName {
                    Text(verbatim: agent)
                        .foregroundStyle(Color.textPrimary)
                }
                Text(verbatim: event.summary)
                    .foregroundStyle(event.failed ? Color.error : Color.textSecondary)
                Spacer(minLength: 0)
            }
            .textStyle(.code)
            .lineLimit(1)
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: Size.row)
            .background(Color.textPrimary.opacity(isHovered ? Opacity.hover : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Show every detail")
    }
}

/// Every attribute of one event.
struct EventInspector: View {
    let event: TelemetryEvent
    let close: () -> Void

    var body: some View {
        let attributes = event.attributes.sorted { $0.key < $1.key }
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(event.title)
                            .textStyle(.headline)
                            .foregroundStyle(Color.textPrimary)
                        Text(event.time, format: .dateTime.hour().minute().second())
                            .textStyle(.caption)
                            .foregroundStyle(Color.textSecondary)
                    }
                    Spacer(minLength: Spacing.sm)
                    Button(action: close) {
                        HStack(spacing: Spacing.xs) {
                            Text("Close")
                            ShortcutHint("esc")
                        }
                    }
                    .buttonStyle(.nexus(.secondary))
                }
                section(attributes.filter { !TelemetryEvent.isBackground($0.key) })
                section(attributes.filter { TelemetryEvent.isBackground($0.key) }, title: "On every event")
            }
            .padding(Spacing.lg)
        }
        .background(Color.surface)
    }

    @ViewBuilder private func section(_ attributes: [(key: String, value: TelemetryValue)], title: String? = nil) -> some View {
        if !attributes.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if let title {
                    Text(title)
                        .textStyle(.caption, weight: .semibold)
                        .foregroundStyle(Color.textSecondary)
                }
                ForEach(attributes, id: \.key) { attribute in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: attribute.key)
                            .foregroundStyle(Color.textSecondary)
                        Text(verbatim: attribute.value.text)
                            .foregroundStyle(Color.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .textStyle(.code)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
