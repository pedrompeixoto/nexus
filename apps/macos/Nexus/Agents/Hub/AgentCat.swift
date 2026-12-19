import SwiftUI

extension AgentMood {
    var title: String {
        switch self {
        case .needsMe: "Needs you"
        case .working: "Working"
        case .finished: "Finished"
        case .idle: "Idle"
        }
    }

    var systemImage: String {
        switch self {
        case .needsMe: "hand.raised"
        case .working: "bolt"
        case .finished: "checkmark.circle"
        case .idle: "moon.zzz"
        }
    }

    var color: Color {
        switch self {
        case .needsMe: Color.warning
        case .working: Color.accent
        case .finished: Color.success
        case .idle: Color.textSecondary
        }
    }
}

extension AgentSession {
    var collar: Color {
        Color(pixel: AgentArt.collars[Int(sessionID.stableHash % UInt64(AgentArt.collars.count))])
    }
}

/// An agent's cat. Its eyes show the mood.
struct AgentCat: View {
    let mood: AgentMood
    let collar: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(CatSchedule(mood: reduceMotion ? .idle : mood)) { timeline in
            Canvas { context, size in
                Self.draw(
                    in: context.moved(x: 0, y: 0, scale: size.width / 48), mood: mood, collar: collar,
                    isLit: reduceMotion || CatSchedule.isLit(mood, at: timeline.date)
                )
            }
        }
        .frame(width: Size.sprite, height: Size.sprite)
        // The picture is always dark, so its colors are too.
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    static func draw(in context: GraphicsContext, mood: AgentMood, collar: Color, isLit: Bool) {
        context.draw(AgentArt.cat)
        context.fill(AgentArt.collar, collar)
        context.fill(AgentArt.ears, mood.color)
        switch mood {
        case .working:
            context.fill(AgentArt.workingLids, mood.color.opacity(0.6))
            if isLit {
                context.fill(AgentArt.workingEyes, mood.color)
                context.fill(AgentArt.workingShine, .white)
            }
        case .needsMe:
            context.fill(AgentArt.waitingEyes, mood.color)
            context.fill(AgentArt.waitingShine, .white)
            if isLit { context.fill(AgentArt.waitingMark, mood.color) }
        case .finished:
            context.fill(AgentArt.finishedEyes, mood.color)
        case .idle:
            context.fill(AgentArt.idleEyes, mood.color)
        }
    }
}

/// Redraws only when a cat blinks, not on every frame.
nonisolated struct CatSchedule: TimelineSchedule {
    let mood: AgentMood

    /// How long it's lit, then not, in seconds.
    private static func pattern(_ mood: AgentMood) -> (lit: Double, unlit: Double)? {
        switch mood {
        case .working: (4, 0.2)
        case .needsMe: (0.8, 0.8)
        case .finished, .idle: nil
        }
    }

    static func isLit(_ mood: AgentMood, at date: Date) -> Bool {
        guard let pattern = pattern(mood) else { return true }
        // Entries fall right on the changes, so look just after them.
        return (date.timeIntervalSinceReferenceDate + 0.001).truncatingRemainder(dividingBy: pattern.lit + pattern.unlit) < pattern.lit
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard mode == .normal, let pattern = Self.pattern(mood) else { return AnySequence([start]) }
        let period = pattern.lit + pattern.unlit
        let cycle = (start.timeIntervalSinceReferenceDate / period).rounded(.down)
        return AnySequence {
            var next: (index: Double, isLit: Bool) = (cycle, true)
            var isFirst = true
            return AnyIterator {
                if isFirst {
                    isFirst = false
                    return start
                }
                while true {
                    let time = next.index * period + (next.isLit ? pattern.lit : period)
                    next = next.isLit ? (next.index, false) : (next.index + 1, true)
                    if time > start.timeIntervalSinceReferenceDate { return Date(timeIntervalSinceReferenceDate: time) }
                }
            }
        }
    }
}
