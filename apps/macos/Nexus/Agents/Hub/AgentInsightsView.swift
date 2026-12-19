import SwiftUI

/// Adds up the events apart from the rest of the screen, so that an agent's
/// change of state doesn't do it again. New events do, because the telemetry is
/// observed.
struct AgentInsightsPage: View, Equatable {
    let telemetry: AgentTelemetry
    let filter: AgentFilter
    @Bindable var screen: AgentsScreen
    /// By `AgentSession` key.
    let names: [String: String]

    static func == (a: Self, b: Self) -> Bool {
        a.telemetry === b.telemetry && a.filter == b.filter && a.screen === b.screen && a.names == b.names
    }

    var body: some View {
        let insights = AgentInsights(telemetry.events.lazy.filter(filter.includes)) { names[$0] }
        AgentInsightsView(insights: insights, showsMCP: $screen.showsMCP) { screen.inspected = $0 }
    }
}

private struct AgentInsightsView: View {
    let insights: AgentInsights
    @Binding var showsMCP: Bool
    let inspect: (TelemetryEvent) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                figures
                BarList(title: "Tools", lines: insights.tools, fold: BarFold(isOpen: $showsMCP, shortcut: AgentsScreen.mcpShortcut), value: Self.calls)
                BarList(title: "Tokens by model", lines: insights.models) { "\(AgentFormat.tokens(Int($0.value))) · \(AgentFormat.cost($0.cost))" }
                BarList(title: "Cost by agent", lines: insights.agents) { AgentFormat.cost($0.value) }
                BarList(title: "Cost by skill", lines: insights.skills) { "\(AgentFormat.cost($0.value)) · \(AgentFormat.tokens($0.tokens)) tokens" }
                slowest
            }
            .padding(Spacing.lg)
        }
    }

    private static func calls(_ line: AgentInsights.Line) -> String {
        let count = "\(Int(line.value))" + (line.failed > 0 ? ", \(Int(line.failed)) failed" : "")
        return "\(count) · \(AgentFormat.duration(line.duration / max(1, line.value))) each"
    }

    private var figures: some View {
        let stats = insights.stats
        let cached = stats.inputTokens > 0 ? Double(stats.cachedTokens) / Double(stats.inputTokens) : 0
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: Size.sidebar / 2 + Spacing.xl), spacing: Spacing.md, alignment: .top)], alignment: .leading, spacing: Spacing.md) {
            Figure(title: "Cost", value: AgentFormat.cost(stats.cost), detail: stats.prompts > 0 ? "\(AgentFormat.cost(stats.cost / Double(stats.prompts))) per prompt" : nil)
            Figure(title: "Tokens", value: AgentFormat.tokens(stats.tokens), detail: "\(cached.formatted(.percent.precision(.fractionLength(0)))) of input cached")
            Figure(title: "Model calls", value: "\(stats.modelCalls)", detail: "\(stats.modelErrors) failed")
            Figure(title: "Tool calls", value: "\(stats.toolCalls)", detail: "\(stats.toolFailures) failed")
            Figure(title: "Prompts", value: "\(stats.prompts)", detail: "\(stats.events) events")
        }
    }

    @ViewBuilder private var slowest: some View {
        if !insights.slowest.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Slowest steps")
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(insights.slowest) { event in
                        Button { inspect(event) } label: {
                            HStack(spacing: Spacing.sm) {
                                EventIcon(event: event)
                                Text(event.title).foregroundStyle(Color.textPrimary)
                                Text(event.toolDetail ?? event.agentName ?? "").foregroundStyle(Color.textSecondary)
                                Spacer(minLength: Spacing.sm)
                                Text(AgentFormat.duration(event.duration ?? 0)).foregroundStyle(Color.textSecondary)
                            }
                            .textStyle(.code)
                            .lineLimit(1)
                            .frame(minHeight: Size.control)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show every detail")
                    }
                }
            }
        }
    }
}

private struct Figure: View {
    let title: String
    let value: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
            Text(value)
                .textStyle(.title)
                .foregroundStyle(Color.textPrimary)
            Text(detail ?? " ")
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
        }
        .lineLimit(1)
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.lg)
                .fill(Color.surface)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Opens and closes the lines that have parts.
struct BarFold {
    @Binding var isOpen: Bool
    let shortcut: String
}

struct BarList: View {
    let title: String
    let lines: [AgentInsights.Line]
    var fold: BarFold?
    let value: (AgentInsights.Line) -> String

    var body: some View {
        if !lines.isEmpty {
            let longest = max(lines.map(\.value).max() ?? 0, .leastNonzeroMagnitude)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(title)
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(lines) { line in
                    if let fold, !line.parts.isEmpty {
                        Button { fold.isOpen.toggle() } label: { row(line, longest: longest, fold: fold).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityValue(fold.isOpen ? "Open" : "Closed")
                            .help("\(fold.isOpen ? "Hide" : "Show") each server and its tools (\(fold.shortcut))")
                        if fold.isOpen {
                            ForEach(line.parts) { part in
                                row(part, longest: longest, level: 1)
                                ForEach(part.parts) { row($0, longest: longest, level: 2) }
                            }
                        }
                    } else {
                        row(line, longest: longest)
                    }
                }
            }
        }
    }

    private func row(_ line: AgentInsights.Line, longest: Double, level: Int = 0, fold: BarFold? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.sm) {
                Text(verbatim: line.label)
                    .foregroundStyle(level == 2 ? Color.textSecondary : Color.textPrimary)
                    .truncationMode(.middle)
                if let fold {
                    Image(systemName: "chevron.right")
                        .resizable()
                        .scaledToFit()
                        .frame(width: Size.iconSm, height: Size.iconSm)
                        .rotationEffect(.degrees(fold.isOpen ? 90 : 0))
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityHidden(true)
                    ShortcutHint(fold.shortcut)
                }
                Spacer(minLength: Spacing.sm)
                Text(verbatim: value(line))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize()
            }
            .textStyle(.code)
            .lineLimit(1)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    Color.accent.frame(width: geometry.size.width * (line.value - line.failed) / longest)
                    Color.error.frame(width: geometry.size.width * line.failed / longest)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: Size.bar)
            .background(Color.border)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
            .accessibilityHidden(true)
        }
        .padding(.leading, Spacing.lg * CGFloat(level))
        .accessibilityElement(children: .combine)
    }
}

struct Meter: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(fraction >= 0.8 ? Color.warning : Color.accent)
                .frame(width: geometry.size.width * min(max(fraction, 0), 1))
        }
        .frame(height: Size.meter)
        .background(Color.border)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
