import AppKit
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
nonisolated struct CatPose: Hashable, Sendable {
    enum Paws: Hashable, Sendable {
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

    var body: some View {
        let loop = CatLoop(mood: mood, seed: session.sessionID.stableHash)
        ZStack {
            // Apart from what moves, which is drawn on top of it.
            Canvas { context, size in
                Self.drawBody(in: context.moved(x: 0, y: 0, scale: size.width / 48), mood: mood, collar: session.collar)
            }
            if reduceMotion || loop.isStill {
                CatPoseView(pose: loop.steps[0].pose, mood: mood)
            } else {
                MovingCat(loop: loop, mood: mood, side: side)
            }
        }
        .frame(width: side, height: side)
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

private struct CatPoseView: View {
    let pose: CatPose
    let mood: AgentMood

    var body: some View {
        Canvas { context, size in
            AgentCat.drawPose(pose, in: context.moved(x: 0, y: 0, scale: size.width / 48), mood: mood)
        }
    }
}

/// Plays pictures of a cat's poses with Core Animation. A timeline made SwiftUI
/// update the whole window for every step, which took a full CPU core.
private struct MovingCat: NSViewRepresentable {
    let loop: CatLoop
    let mood: AgentMood
    let side: CGFloat

    func makeNSView(context _: Context) -> MovingCatView { MovingCatView() }

    func updateNSView(_ view: MovingCatView, context: Context) {
        view.show(loop, mood: mood, side: side, scale: context.environment.displayScale)
    }
}

final class MovingCatView: NSView {
    private struct Content: Equatable {
        let loop: CatLoop
        let mood: AgentMood
        let side: CGFloat
        let scale: CGFloat
    }

    private static let animationKey = "poses"
    private var content: Content?

    init() {
        super.init(frame: .zero)
        // Its own layer, which AppKit doesn't draw into.
        layer = CALayer()
        wantsLayer = true
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    /// Clicks go to the desk or the card around it.
    override func hitTest(_: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A layer loses its animations when it leaves its window.
        if window != nil { play() }
    }

    func show(_ loop: CatLoop, mood: AgentMood, side: CGFloat, scale: CGFloat) {
        let content = Content(loop: loop, mood: mood, side: side, scale: scale)
        guard content != self.content else { return }
        self.content = content
        play()
    }

    private func play() {
        guard let layer, let content else { return }
        let images = content.loop.steps.compactMap { CatPictures.image($0.pose, mood: content.mood, side: content.side, scale: content.scale) }
        guard images.count == content.loop.steps.count else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsScale = content.scale
        layer.contents = images.first
        layer.add(content.loop.animation(images), forKey: Self.animationKey)
        CATransaction.commit()
    }
}

/// A picture of each pose, shared by every cat of the same mood and size.
private enum CatPictures {
    private struct Key: Hashable {
        let pose: CatPose
        let mood: AgentMood
        let side: CGFloat
        let scale: CGFloat
    }

    /// Enough for a few sizes. Resizing the window makes new ones all the time.
    private static let maxImages = 64
    private static var images: [Key: CGImage] = [:]

    static func image(_ pose: CatPose, mood: AgentMood, side: CGFloat, scale: CGFloat) -> CGImage? {
        let key = Key(pose: pose, mood: mood, side: side, scale: scale)
        if let image = images[key] { return image }
        let renderer = ImageRenderer(content: CatPoseView(pose: pose, mood: mood).frame(width: side, height: side).environment(\.colorScheme, .dark))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        if images.count >= maxImages { images.removeAll() }
        images[key] = image
        return image
    }
}

/// A mood's poses, over and over.
nonisolated struct CatLoop: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        let pose: CatPose
        /// In seconds from the loop's start.
        let end: Double
    }

    let steps: [Step]
    /// Where in the loop a session's cat starts, so cats don't move in step.
    let offset: Double

    var duration: Double { steps.last!.end }
    var isStill: Bool { steps.count == 1 }

    init(mood: AgentMood, seed: UInt64 = 0) {
        var end = 0.0
        steps = Self.poses(mood).map { pose, seconds in
            end += seconds
            return Step(pose: pose, end: end)
        }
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

    /// Shows one picture for each step.
    func animation(_ images: [CGImage]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = images
        animation.keyTimes = ([0] + steps.map { $0.end / duration }).map { NSNumber(value: $0) }
        animation.calculationMode = .discrete
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // It started when the Mac did, so a cat that's shown again, or at a new
        // size, goes on where it was. Zero would mean now.
        animation.beginTime = 0.001 - offset
        return animation
    }
}
