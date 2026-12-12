import SwiftUI

struct DotfilesResultPresentation: Equatable {
    enum Tone: Equatable {
        case success, warning, error
    }

    enum Action: Equatable {
        case openSettings, showFolder
    }

    let tone: Tone
    let systemImage: String
    let title: String
    let message: String
    let summary: String
    let action: Action?

    init(run: DotfilesRun, config: DotfilesConfig) {
        let folder = config.displayFolder
        let script = config.setupScript
        switch run.outcome {
        case .succeeded:
            tone = .success
            systemImage = "checkmark.circle"
            title = "Dotfiles set up"
            message = run.syncMode == .clone
                ? "Cloned the repository into \(folder) and ran \(script)."
                : "Pulled the latest changes into \(folder) and ran \(script)."
            summary = "Succeeded"
            action = nil
            return
        case let .failed(step, failure):
            let stepTitle = step.title(run.syncMode)
            summary = if let code = failure.exitCode {
                "\(stepTitle): failed with exit status \(code)"
            } else if case .couldNotStart = failure {
                "\(stepTitle): failed"
            } else {
                "\(stepTitle): stopped"
            }
            let stopped = "Nexus stopped before running \(script)."
            switch failure {
            case .notARepository:
                tone = .warning
                systemImage = "folder.badge.questionmark"
                title = "\(folder) isn't a Git repository"
                message = "\(stopped) Move the folder away so Nexus can clone into it, or choose another folder in Settings."
                action = .showFolder
            case let .insideAnotherRepository(topLevel):
                tone = .warning
                systemImage = "folder.badge.questionmark"
                title = "\(folder) isn't a Git repository"
                message = "\(stopped) It's a folder inside the repository at \(topLevel). Choose another folder in Settings."
                action = .openSettings
            case .noOrigin:
                tone = .warning
                systemImage = "questionmark.folder"
                title = "The repository in \(folder) has no origin remote"
                message = "\(stopped) Nexus pulls only when origin is the URL in Settings. Add it with git remote add origin, then try again."
                action = .showFolder
            case let .remoteMismatch(actual):
                tone = .warning
                systemImage = "arrow.triangle.branch"
                title = "\(folder) holds a different repository"
                message = "\(stopped) Its origin is \(actual), not the URL in Settings. Change the URL or the folder in Settings."
                action = .openSettings
            case let .uncommittedChanges(count):
                tone = .warning
                systemImage = "pencil.circle"
                title = "\(folder) has uncommitted changes"
                let files = count == 1 ? "1 file has" : "\(count) files have"
                message = "\(stopped) \(files) changes, and Nexus never overwrites local work. Commit or stash them, then try again."
                action = .showFolder
            case let .diverged(ahead, behind):
                tone = .warning
                systemImage = "arrow.triangle.branch"
                title = "Your dotfiles have diverged"
                message = "\(stopped) The branch has \(Self.commits(ahead)) not on the remote, and the remote has \(Self.commits(behind)) not here, so it can't fast-forward. Merge or rebase in Terminal, then try again."
                action = .showFolder
            case .noUpstream:
                tone = .warning
                systemImage = "arrow.triangle.branch"
                title = "The branch doesn't track a remote branch"
                message = "\(stopped) Check out a branch that tracks one, or set it with git branch --set-upstream-to, then try again."
                action = .showFolder
            case let .cloneFailed(code):
                tone = .error
                systemImage = "xmark.octagon"
                title = "Couldn't clone the repository"
                message = "git clone exited with status \(code). Check your network, your SSH key and the URL in Settings, then try again. Git's output is below."
                action = .openSettings
            case let .fetchFailed(code):
                tone = .error
                systemImage = "xmark.octagon"
                title = "Couldn't fetch the latest changes"
                message = "git fetch exited with status \(code). Check your network and your SSH key, then try again. Git's output is below."
                action = nil
            case let .pullFailed(code):
                tone = .error
                systemImage = "xmark.octagon"
                title = "Couldn't fast-forward"
                message = "git merge --ff-only exited with status \(code). Git's output is below."
                action = .showFolder
            case .scriptMissing:
                tone = .warning
                systemImage = "doc.badge.ellipsis"
                title = "\(script) isn't in the repository"
                message = "Nexus looked for it in \(folder). Check the setup script's path in Settings."
                action = .openSettings
            case let .scriptFailed(code):
                tone = .error
                systemImage = "xmark.octagon"
                title = "\(script) failed"
                message = "It exited with status \(code). Its output is below."
                action = nil
            case let .commandFailed(code):
                tone = .error
                systemImage = "xmark.octagon"
                title = "Couldn't check \(folder)"
                message = "\(stopped) Git exited with status \(code). Its output is below."
                action = .showFolder
            case let .couldNotStart(detail):
                tone = .error
                systemImage = "xmark.octagon"
                title = "Couldn't start your login shell"
                message = detail
                action = nil
            }
        }
    }

    private static func commits(_ count: Int) -> String {
        count == 1 ? "1 commit" : "\(count) commits"
    }
}

struct DotfilesResultBanner: View {
    let presentation: DotfilesResultPresentation
    let finishedAt: Date
    let openSettings: () -> Void
    let showFolder: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: presentation.systemImage)
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(presentation.title)
                    .textStyle(.body, weight: .semibold)
                    .foregroundStyle(Color.textPrimary)
                Text(presentation.message)
                    .textStyle(.caption)
                    .foregroundStyle(Color.textSecondary)
                TimelineView(.everyMinute) { _ in
                    Text("\(presentation.summary) · \(finishedAt, format: .relative(presentation: .named))")
                        .textStyle(.caption)
                        .foregroundStyle(color)
                }
            }
            Spacer(minLength: Spacing.md)
            switch presentation.action {
            case .openSettings:
                Button(action: openSettings) {
                    HStack(spacing: Spacing.xs) {
                        Text("Open Settings")
                        ShortcutHint("⌘,")
                    }
                }
                .buttonStyle(.nexus(.secondary))
                .help("Open Settings (⌘,)")
            case .showFolder:
                Button(action: showFolder) {
                    Label("Show in Finder", systemImage: "folder")
                }
                .buttonStyle(.nexus(.secondary))
            case nil:
                EmptyView()
            }
        }
        .padding(Spacing.lg)
        .background {
            RoundedRectangle(cornerRadius: Radius.lg)
                .fill(Color.surface)
                .strokeBorder(Color.border, lineWidth: Size.border)
        }
        .accessibilityElement(children: .contain)
    }

    private var color: Color {
        switch presentation.tone {
        case .success: Color.success
        case .warning: Color.warning
        case .error: Color.error
        }
    }
}
