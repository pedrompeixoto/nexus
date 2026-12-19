import SwiftUI

extension Badge {
    /// What a pull request's babysitter is doing.
    init(_ state: BabysitState, iconOnly: Bool = false) {
        let (label, variant, systemImage, detail): (String, Variant, String, String?) = switch state {
        case .starting: ("Starting", .neutral, "hourglass", "Starting the babysitter")
        case .watching: ("Watching", .neutral, "binoculars", "Babysitter watching")
        case .needsMe: ("Needs me", .warning, "hand.raised", "Babysitter needs me")
        case let .cannotCheck(error): ("Can't check", .warning, "wifi.exclamationmark", "Babysitter can't check: \(error.babysitterMessage)")
        case let .stopped(problem): ("Stopped", .error, "exclamationmark.triangle", "Babysitter stopped: \(problem.title(for: .babysitter))")
        }
        self.init(label: label, variant: variant, systemImage: systemImage, accessibilityLabel: detail, iconOnly: iconOnly)
    }

    static func widestBabysitBadges(iconOnly: Bool) -> some View {
        ZStack {
            ForEach(["hourglass", "binoculars", "hand.raised", "wifi.exclamationmark", "exclamationmark.triangle"], id: \.self) { image in
                Badge(label: "Can't check", systemImage: image, iconOnly: iconOnly)
            }
        }
    }
}

/// Why a babysitter stopped, with what fixes it.
struct BabysitNoticeBanner: View {
    let notice: BabysitterModel.Notice
    /// The fixes on offer, the best one first. Empty if the pull request left the list.
    let actions: [BabysitAction]
    let perform: (BabysitAction) -> Void
    let dismiss: () -> Void

    var body: some View {
        AgentProblemBanner(
            title: notice.problem.title(for: .babysitter), repository: notice.repository, number: notice.number,
            message: notice.problem.message(repository: notice.repository, for: .babysitter),
            needsClaude: notice.problem.fix == .installClaude,
            fixes: actions.filter { $0 != .remove }.map { action in
                .init(title: action == .chooseFolder ? "Choose folder…" : "Babysit again", systemImage: action.systemImage) { perform(action) }
            },
            dismiss: dismiss
        )
    }
}
