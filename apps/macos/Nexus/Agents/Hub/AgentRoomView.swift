import SwiftUI

/// One desk for each session, with its cat and a screen that shows what its
/// agents are doing.
struct AgentRoomView: View {
    let cards: [AgentCard]
    let selection: String?
    let open: (AgentCard) -> Void

    /// The picture's own units: a row is 240 × 120 and holds three desks.
    private nonisolated enum Unit {
        static let row: CGFloat = 120
        static let pitch: CGFloat = 78
        static let margin: CGFloat = 6
        static let desk: CGFloat = 72
        static let labels: CGFloat = 104
        static let top: CGFloat = 56
        static let minScale: CGFloat = 2.6
    }

    var body: some View {
        GeometryReader { geometry in
            let columns = Self.columns(for: geometry.size.width)
            let units = Unit.margin * (columns == 3 ? 2 : 1) + Unit.pitch * CGFloat(columns)
            let scale = geometry.size.width / units
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(stride(from: 0, to: cards.count, by: columns)), id: \.self) { first in
                        row(Array(cards[first ..< min(first + columns, cards.count)]), scale: scale)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.lg)
                        .strokeBorder(Color.border, lineWidth: Size.border)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Room, with a desk for each session")
    }

    /// As many desks as fit while their screens stay readable.
    nonisolated static func columns(for width: CGFloat) -> Int {
        (1 ... 3).last { width >= (Unit.margin + Unit.pitch * CGFloat($0)) * Unit.minScale } ?? 1
    }

    private func row(_ cards: [AgentCard], scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                context.moved(x: 0, y: 0, scale: scale).draw(AgentArt.room)
            }
            .accessibilityHidden(true)
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                Button { open(card) } label: {
                    Desk(card: card, scale: scale, top: Unit.top, labels: Unit.labels)
                        .frame(width: Unit.desk * scale, height: (Unit.row - Unit.top) * scale)
                }
                .buttonStyle(DeskButtonStyle(isSelected: card.id == selection || card.subagents.contains { $0.id == selection }, color: card.mood.color))
                .focusable(false)
                .accessibilityLabel("\(card.session.displayName), \(card.mood.title)")
                .accessibilityHint("Opens its transcript")
                .offset(x: (Unit.margin + Unit.pitch * CGFloat(index)) * scale, y: Unit.top * scale)
            }
        }
        .frame(height: Unit.row * scale, alignment: .topLeading)
        .clipped()
    }
}

private struct DeskButtonStyle: ButtonStyle {
    let isSelected: Bool
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        Highlighted(configuration: configuration, isSelected: isSelected, color: color)
    }

    private struct Highlighted: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        let color: Color
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .overlay {
                    if isSelected || isHovered {
                        RoundedRectangle(cornerRadius: Radius.md)
                            .strokeBorder(color.opacity(isSelected ? 1 : 0.5), lineWidth: Size.focusRing)
                    }
                }
                .onHover { isHovered = $0 }
        }
    }
}

private struct Desk: View {
    let card: AgentCard
    let scale: CGFloat
    let top: CGFloat
    let labels: CGFloat

    var body: some View {
        Canvas { context, _ in
            draw(in: context)
        }
        .overlay(alignment: .topLeading) {
            // A view of its own, so the desk isn't redrawn when the cat moves.
            AgentCat(mood: card.mood, session: card.session, side: 48 * 0.525 * scale)
                .offset(x: 7 * scale, y: (61 - top) * scale)
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                Text(card.session.displayName)
                    .textStyle(.body, weight: .semibold)
                    .foregroundStyle(Color.textPrimary)
                AgentMoodText(card: card)
            }
            .lineLimit(1)
            .padding(.horizontal, Spacing.sm)
            .padding(.top, (labels - top) * scale)
        }
        .help(card.session.displayName)
    }

    private func draw(in canvas: GraphicsContext) {
        let context = canvas.moved(x: 0, y: -top * scale, scale: scale)
        let color = card.mood.color
        context.draw(AgentArt.chair)
        context.draw(AgentArt.monitor)
        context.fill(CGRect(x: 65.5, y: 83.5, width: 1, height: 0.5), color)
        drawScreen(in: context)
        context.draw(AgentArt.desk)
        if card.mood != .working { context.draw(AgentArt.deskKeyboard) }
        context.fill(CGRect(x: 27, y: 94, width: 16, height: 1.5), color)
    }

    /// The session's own agent on the left, and its subagents beside it.
    private func drawScreen(in context: GraphicsContext) {
        let screen = CGRect(x: 35, y: 63, width: 32, height: 20)
        let mood = card.mood
        let isSplit = !card.subagents.isEmpty
        for (index, width) in (isSplit ? [8, 6, 7] : [13, 10, 12]).enumerated() {
            let color = Color(pixel: [0x8095B3, 0x647D9E, 0x4A6486][index])
            context.fill(CGRect(x: screen.minX + 2, y: screen.minY + 4 * CGFloat(index + 1), width: CGFloat(width), height: 1), color)
        }
        context.fill(CGRect(x: screen.minX + 2, y: screen.minY + 16, width: mood == .idle ? 2 : 5, height: 1), mood.color)
        drawIcon(mood, in: context, x: screen.minX + (isSplit ? 6 : 20), y: screen.minY + (isSplit ? 12 : 7), scale: isSplit ? 0.55 : 1)

        guard isSplit else { return }
        let left = screen.minX + 12
        context.fill(CGRect(x: left - 1.5, y: screen.minY, width: 1, height: screen.height), Color(pixel: 0x3B4E6D))
        let total = card.subagents.count + card.hiddenSubagents
        let shown = card.subagents.prefix(total > 4 ? 3 : 4)
        let height = screen.height / CGFloat(max(2, min(total, 4)))
        for (index, subagent) in shown.enumerated() {
            let y = screen.minY + CGFloat(index) * height
            context.fill(CGRect(x: left, y: y, width: screen.maxX - left, height: height - 1), Color(pixel: 0x101C30))
            context.fill(CGRect(x: left + 1, y: y + 1, width: 1, height: height - 3), subagent.mood.color)
            drawText(subagent.displayName, in: context, x: left + 3, y: y + (height - 1) / 2, width: screen.maxX - left - 4)
        }
        if total > shown.count {
            drawText("+\(total - shown.count) more", in: context, x: left + 3, y: screen.maxY - height / 2 - 0.5, width: screen.maxX - left - 4)
        }
    }

    private func drawIcon(_ mood: AgentMood, in context: GraphicsContext, x: CGFloat, y: CGFloat, scale: CGFloat) {
        switch mood {
        case .needsMe: context.moved(x: x, y: y, scale: scale).fill(AgentArt.questionMark, mood.color)
        case .finished: context.moved(x: x, y: y, scale: scale).fill(AgentArt.checkmark, mood.color)
        case .working, .idle: break
        }
    }

    private func drawText(_ text: String, in context: GraphicsContext, x: CGFloat, y: CGFloat, width: CGFloat) {
        // Part of the picture, so it grows with it.
        let size: CGFloat = 2.6
        let characters = Int(width / (size * 0.62))
        let short = text.count > characters ? text.prefix(characters - 1) + "…" : text
        context.draw(
            Text(verbatim: String(short)).font(.system(size: size, weight: .semibold, design: .monospaced)).foregroundStyle(Color(pixel: 0xE7F2FF)),
            at: CGPoint(x: x, y: y), anchor: .leading
        )
    }
}

/// The mood in words, with how long the agent has worked or how long ago it finished.
struct AgentMoodText: View {
    let card: AgentCard

    var body: some View {
        words
            .textStyle(.caption, weight: .semibold)
            .foregroundStyle(card.mood.color)
    }

    @ViewBuilder private var words: some View {
        switch card.mood {
        case .needsMe:
            Text(card.mood.title)
        case .working:
            WorkingClock(start: card.session.turnStartedAt ?? card.session.startedAt)
        case .finished, .idle:
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                Text(text(at: timeline.date))
            }
        }
    }

    private func text(at now: Date) -> String {
        if card.mood == .idle { return "Idle · " + AgentFormat.ago(card.session.updatedAt, now: now) }
        return "Finished" + (card.session.finishedAt.map { " · " + AgentFormat.ago($0, now: now) } ?? "")
    }
}

/// How long an agent has worked. The system counts, because a timeline that does
/// lays out everything around it again each second.
struct WorkingClock: View {
    let start: Date

    var body: some View {
        Text("Working · \(Text(start, style: .timer))")
            .monospacedDigit()
    }
}
