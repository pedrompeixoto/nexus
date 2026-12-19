import AppKit
import Combine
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

/// What a cat does at one moment.
nonisolated struct CatPose: Equatable, Sendable {
    enum Paws: Equatable, Sendable {
        case resting
        /// Both on the keyboard, or one lifted off it.
        case onKeys, leftLifted, rightLifted
        case waveOut, waveIn
    }

    var paws = Paws.resting
    /// Whether its eyes are open, or the mark next to a waving cat shows.
    var isLit = true
}

/// An agent's cat. Its eyes show the mood. It types while it works, and waves
/// when it needs the user.
struct AgentCat: View {
    let mood: AgentMood
    let session: AgentSession
    var side = Size.sprite

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAppVisible = NSApplication.shared.occlusionState.contains(.visible)

    var body: some View {
        let schedule = CatSchedule(mood: mood, seed: session.sessionID.stableHash, isStill: reduceMotion || !isAppVisible)
        ZStack {
            // Apart from what moves, so a step doesn't redraw all of the cat.
            Canvas { context, size in
                Self.drawBody(in: context.moved(x: 0, y: 0, scale: size.width / 48), mood: mood, collar: session.collar)
            }
            TimelineView(schedule) { timeline in
                Canvas { context, size in
                    Self.drawPose(schedule.pose(at: timeline.date), in: context.moved(x: 0, y: 0, scale: size.width / 48), mood: mood)
                }
            }
        }
        .frame(width: side, height: side)
        // A timeline goes on in a hidden window, so stop it there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeOcclusionStateNotification)) { _ in
            isAppVisible = NSApplication.shared.occlusionState.contains(.visible)
        }
        // The picture is always dark, so its colors are too.
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    static func drawBody(in context: GraphicsContext, mood: AgentMood, collar: Color) {
        context.draw(AgentArt.cat)
        context.fill(AgentArt.collar, collar)
        context.fill(AgentArt.ears, mood.color)
    }

    static func drawPose(_ pose: CatPose, in context: GraphicsContext, mood: AgentMood) {
        switch mood {
        case .working:
            context.fill(AgentArt.workingLids, mood.color.opacity(0.6))
            if pose.isLit {
                context.fill(AgentArt.workingEyes, mood.color)
                context.fill(AgentArt.workingShine, .white)
            }
        case .needsMe:
            context.fill(AgentArt.waitingEyes, mood.color)
            context.fill(AgentArt.waitingShine, .white)
            if pose.isLit { context.fill(AgentArt.waitingMark, mood.color) }
        case .finished:
            context.fill(AgentArt.finishedEyes, mood.color)
        case .idle:
            context.fill(AgentArt.idleEyes, mood.color)
        }
        drawPaws(pose.paws, in: context, color: mood.color)
    }

    private static func drawPaws(_ paws: CatPose.Paws, in context: GraphicsContext, color: Color) {
        switch paws {
        case .resting:
            context.draw(AgentArt.leftPaw)
            context.draw(AgentArt.rightPaw)
        case .onKeys, .leftLifted, .rightLifted:
            context.draw(AgentArt.catKeyboard)
            for (x, isLifted) in [(0, paws == .leftLifted), (AgentArt.typingReach, paws == .rightLifted)] {
                context.moved(x: x, y: isLifted ? AgentArt.typingLift : 0).draw(AgentArt.typingPaw)
            }
        case .waveOut, .waveIn:
            context.draw(AgentArt.rightPaw)
            let reach = paws == .waveOut ? .zero : AgentArt.waveReach
            let paw = context.moved(x: reach.x, y: reach.y)
            paw.draw(AgentArt.wavingPaw)
            paw.fill(AgentArt.wavingPads, color)
            context.draw(paws == .waveOut ? AgentArt.outerArm : AgentArt.innerArm)
        }
    }
}

/// Redraws only when a cat moves, not on every frame.
nonisolated struct CatSchedule: TimelineSchedule {
    /// A mood's poses, and the seconds from the loop's start to each one's end.
    private let loop: [(pose: CatPose, end: Double)]
    /// Where in the loop a session's cat starts, so cats don't move in step.
    private let offset: Double

    init(mood: AgentMood, seed: UInt64 = 0, isStill: Bool = false) {
        var end = 0.0
        let loop = Self.poses(mood).map { pose, seconds in
            end += seconds
            return (pose, end)
        }
        self.loop = isStill ? Array(loop.prefix(1)) : loop
        offset = Double(seed % 100) / 100 * end
    }

    /// Each pose and how long it lasts. A still cat keeps the first one.
    private static func poses(_ mood: AgentMood) -> [(CatPose, Double)] {
        func type(_ pairs: Int) -> [(CatPose, Double)] {
            (0 ..< pairs).flatMap { _ in [(CatPose(paws: .leftLifted), 0.15), (CatPose(paws: .rightLifted), 0.15)] }
        }
        switch mood {
        case .working:
            return [(CatPose(paws: .onKeys), 0.5)] + type(6)
                + [(CatPose(paws: .onKeys, isLit: false), 0.2)] + type(4)
        case .needsMe:
            let wave = [(CatPose(paws: .waveOut), 0.25), (CatPose(paws: .waveIn), 0.25)]
            return wave + wave + wave + [(CatPose(isLit: false), 1)]
        case .finished, .idle:
            return [(CatPose(), 1)]
        }
    }

    func pose(at date: Date) -> CatPose {
        // Entries fall right on the changes, so look just after them.
        let time = (date.timeIntervalSinceReferenceDate + offset + 0.001).truncatingRemainder(dividingBy: loop.last!.end)
        return (loop.first { time < $0.end } ?? loop.last!).pose
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard mode == .normal, loop.count > 1 else { return AnySequence([start]) }
        let loop = loop, period = loop.last!.end, offset = offset
        let first = start.timeIntervalSinceReferenceDate
        return AnySequence {
            var cycle = ((first + offset) / period).rounded(.down)
            var index = 0
            var isFirst = true
            return AnyIterator {
                if isFirst {
                    isFirst = false
                    return start
                }
                while true {
                    let time = cycle * period + loop[index].end - offset
                    index += 1
                    if index == loop.count { (cycle, index) = (cycle + 1, 0) }
                    if time > first { return Date(timeIntervalSinceReferenceDate: time) }
                }
            }
        }
    }
}
