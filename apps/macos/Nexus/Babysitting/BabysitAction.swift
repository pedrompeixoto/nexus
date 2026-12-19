import Foundation

/// What the user sees of a babysitter.
nonisolated enum BabysitState: Equatable, Sendable {
    case starting
    case watching
    /// The session asked something, such as whether to push a fix.
    case needsMe
    /// The session runs, but hears of nothing new.
    case cannotCheck(GitHubError)
    case stopped(ReviewProblem)
}

/// What can be done with a pull request's babysitter.
nonisolated enum BabysitAction: Hashable, Sendable {
    case start
    case startAgain
    /// Brings the terminal, with the session, to the front.
    case show
    case stop
    case chooseFolder
    /// The same as stop, for one that isn't running.
    case remove

    /// Everything on offer, the most useful first.
    static func available(for state: BabysitState?) -> [BabysitAction] {
        switch state {
        case nil: [.start]
        case .starting: [.stop]
        case .watching, .cannotCheck: [.stop, .show]
        case .needsMe: [.show, .stop]
        case let .stopped(problem): problem.fix == .chooseFolder ? [.chooseFolder, .startAgain, .remove] : [.startAgain, .remove]
        }
    }

    /// The single-key shortcuts of the list: b and B.
    static func action(for key: String, state: BabysitState?) -> BabysitAction? {
        let candidates: [BabysitAction] = switch key {
        case "b": [.start, .startAgain, .show]
        case "B": [.stop, .remove]
        default: []
        }
        return candidates.first(where: available(for: state).contains)
    }

    /// A proposal that waits for an answer is lost with the session.
    func asks(for state: BabysitState?) -> Bool { self == .stop && state == .needsMe }

    /// `terminal` is the one the session is in.
    func title(in terminal: TerminalApp) -> String {
        switch self {
        case .start: "Babysit with Claude"
        case .startAgain: "Babysit Again"
        case .show: "Show Babysitter in \(terminal.name)"
        case .stop: "Stop Babysitting"
        case .chooseFolder: "Choose Local Folder and Babysit…"
        case .remove: "Remove Babysitter"
        }
    }

    var systemImage: String {
        switch self {
        case .start: "binoculars"
        case .startAgain: "arrow.clockwise"
        case .show: "text.bubble"
        case .stop: "stop.fill"
        case .chooseFolder: "folder"
        case .remove: "trash"
        }
    }

    var shortcut: String? {
        switch self {
        case .start, .startAgain, .show: "b"
        case .stop, .remove: "B"
        case .chooseFolder: nil
        }
    }
}

enum BabysitPalette {
    static func actions(
        selected: PullRequest?, state: BabysitState?, terminal: TerminalApp, perform: @escaping (BabysitAction) -> Void
    ) -> [PaletteEntry] {
        guard let selected else { return [] }
        return BabysitAction.available(for: state).map { action in
            .action(
                "pull-requests/babysit-\(action)", title: action.title(in: terminal), detail: selected.reference,
                systemImage: action.systemImage, shortcut: action.shortcut
            ) { perform(action) }
        }
    }

    /// Babysitters of pull requests that aren't in the list, such as another
    /// account's. Only here can they be stopped.
    static func others(_ babysitters: [Babysitter], stop: @escaping (Babysitter) -> Void) -> [PaletteEntry] {
        babysitters.sorted { $0.id < $1.id }.map { babysitter in
            let action: BabysitAction = babysitter.isRunning ? .stop : .remove
            return .action(
                "babysitters/\(babysitter.id)/stop", title: action.title(in: babysitter.terminal ?? .terminal),
                detail: "\(babysitter.target.repository)#\(babysitter.target.number)", systemImage: action.systemImage
            ) { stop(babysitter) }
        }
    }
}
