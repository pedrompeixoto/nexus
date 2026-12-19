import SwiftUI

/// What the user asked, what the agent answered, and the work in between.
struct AgentTranscriptView: View {
    static let page = 20

    let session: AgentSession
    let subagent: AgentSession?
    let telemetry: SessionTelemetry
    /// Nobody selected it, so it's the one the model follows.
    let isFollowing: Bool
    let inspect: (TelemetryEvent) -> Void

    @State private var shown = page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                heading
                if telemetry.turns.count > shown {
                    Button("Show older") { shown += Self.page }
                        .buttonStyle(.nexus(.secondary))
                }
                ForEach(telemetry.turns.suffix(shown)) { turn in
                    TurnView(
                        turn: turn, subagent: subagent?.id, isRunning: turn.id == telemetry.turns.last?.id && session.status == .working,
                        isLast: turn.id == telemetry.turns.last?.id, inspect: inspect
                    )
                    .equatable()
                }
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .id(session.id)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text([session.displayName, subagent?.displayName].compactMap { $0 }.joined(separator: " › "))
                .textStyle(.headline)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text([
                "\(telemetry.stats.prompts) \(telemetry.stats.prompts == 1 ? "prompt" : "prompts")",
                "\(AgentFormat.tokens(telemetry.stats.tokens)) tokens", AgentFormat.cost(telemetry.stats.cost), telemetry.terminal,
                isFollowing ? "Following the most recent session" : nil,
            ].compactMap { $0 }.joined(separator: " · "))
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
        }
    }
}

private struct TurnView: View, Equatable {
    let turn: AgentTurn
    let subagent: String?
    let isRunning: Bool
    let isLast: Bool
    let inspect: (TelemetryEvent) -> Void

    /// So that an event only builds the turn it belongs to again.
    static func == (a: Self, b: Self) -> Bool {
        a.turn == b.turn && a.subagent == b.subagent && a.isRunning == b.isRunning && a.isLast == b.isLast
    }

    /// Nil until the user opens or closes it.
    @State private var isOpen: Bool?

    private var steps: [TelemetryEvent] {
        guard let subagent else { return turn.steps }
        return turn.steps.filter { event in event.agentID.map { AgentSession.key(event.source, $0) } == subagent }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if let prompt = turn.prompt {
                MessageView(role: "You", event: prompt)
            }
            if !turn.steps.isEmpty { work }
            ForEach(turn.replies) { MessageView(role: "Claude", event: $0) }
        }
    }

    private var work: some View {
        let isOpen = isOpen ?? isLast
        return VStack(alignment: .leading, spacing: 0) {
            Button { self.isOpen = !isOpen } label: { summary(isOpen: isOpen) }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        Rectangle()
                            .fill(Color.border)
                            .frame(height: Size.border)
                        StepRow(event: step, start: turn.start) { inspect(step) }
                    }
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

    private func summary(isOpen: Bool) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "chevron.right")
                .resizable()
                .scaledToFit()
                .frame(width: Size.iconSm, height: Size.iconSm)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(isRunning ? "Working · \(AgentFormat.clock(timeline.date.timeIntervalSince(turn.start)))"
                    : "Worked for \(AgentFormat.duration(turn.end.timeIntervalSince(turn.start)))")
                    .monospacedDigit()
            }
            .textStyle(.body, weight: .semibold)
            .foregroundStyle(isRunning ? Color.accent : Color.textPrimary)
            .fixedSize()
            Text(([
                "\(steps.count) \(steps.count == 1 ? "step" : "steps")", "\(AgentFormat.tokens(turn.stats.tokens)) tokens",
                AgentFormat.cost(turn.stats.cost),
            ]).joined(separator: " · "))
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
            Spacer(minLength: 0)
            if turn.stats.toolFailures + turn.stats.modelErrors > 0 {
                Badge(label: "\(turn.stats.toolFailures + turn.stats.modelErrors) failed", variant: .error, systemImage: "xmark")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: Size.row)
        .contentShape(Rectangle())
    }
}

private struct MessageView: View {
    static let collapsedLines = 8

    let role: String
    let event: TelemetryEvent
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Text(role)
                    .textStyle(.caption, weight: .semibold)
                Text(event.time, format: .dateTime.hour().minute())
                    .textStyle(.caption)
            }
            .foregroundStyle(Color.textSecondary)
            if let message = event.message {
                Text(verbatim: message)
                    .textStyle(.body, weight: role == "You" ? .semibold : .regular)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(isExpanded ? nil : Self.collapsedLines)
                    .textSelection(.enabled)
                if message.count > 800 || message.count(where: \.isNewline) >= Self.collapsedLines {
                    Button(isExpanded ? "Show less" : "Show more") { isExpanded.toggle() }
                        .buttonStyle(.nexus(.plain, compact: true))
                }
            } else {
                Text("Claude Code left out the text.")
                    .textStyle(.body)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StepRow: View {
    let event: TelemetryEvent
    let start: Date
    let inspect: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: inspect) {
            HStack(spacing: Spacing.sm) {
                Text("+\(AgentFormat.clock(event.time.timeIntervalSince(start)))")
                    .textStyle(.code)
                    .foregroundStyle(Color.textSecondary)
                EventIcon(event: event)
                if event.agentID != nil, let name = event.agentName {
                    Text(name)
                        .textStyle(.caption, weight: .semibold)
                        .foregroundStyle(Color.textSecondary)
                }
                Text(event.title)
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                    .layoutPriority(1)
                Text(event.summary)
                    .textStyle(.caption)
                    .foregroundStyle(event.failed ? Color.error : Color.textSecondary)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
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

struct EventIcon: View {
    let event: TelemetryEvent

    var body: some View {
        Image(systemName: event.failed ? "xmark.circle" : event.group.systemImage)
            .resizable()
            .scaledToFit()
            .frame(width: Size.iconSm, height: Size.iconSm)
            .foregroundStyle(event.failed ? Color.error : event.kind == .needsInput ? Color.warning : Color.textSecondary)
            .accessibilityLabel(event.failed ? "Failed" : event.group.title)
    }
}
