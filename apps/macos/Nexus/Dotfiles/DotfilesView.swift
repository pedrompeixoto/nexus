import AppKit
import SwiftUI

struct DotfilesView: View {
    let model: DotfilesModel

    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Color.border)
                .frame(height: Size.border)
            if let config = model.settings.config {
                content(config)
            } else {
                DotfilesSettingsNeeded(settings: model.settings) { openSettings() }
            }
        }
        .focusedSceneValue(\.setUpDotfiles, model.canRun ? ViewAction(perform: model.start) : nil)
        .paletteSource(DotfilesPalette.source(model))
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            Text("Dotfiles")
                .textStyle(.title)
                .foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if model.isRunning {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Running")
            }
            Spacer(minLength: Spacing.md)
            status
            if model.settings.config != nil {
                Button(action: model.start) {
                    HStack(spacing: Spacing.xs) {
                        Label("Set up dotfiles", systemImage: "play")
                        ShortcutHint("⌘↵", onAccent: true)
                    }
                }
                .buttonStyle(.nexus(.primary))
                .disabled(!model.canRun)
                .help("Set up dotfiles (⌘↵)")
            }
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.lg)
    }

    @ViewBuilder private var status: some View {
        Group {
            if model.isRunning {
                Text("Running…")
            } else if let lastRun = model.lastRun {
                TimelineView(.everyMinute) { _ in
                    Text("Last run \(lastRun.finishedAt, format: .relative(presentation: .named))")
                }
            }
        }
        .textStyle(.caption)
        .foregroundStyle(Color.textSecondary)
    }

    private func content(_ config: DotfilesConfig) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            if let lastRun = model.lastRun, !model.isRunning {
                DotfilesResultBanner(
                    presentation: DotfilesResultPresentation(run: lastRun, config: config),
                    finishedAt: lastRun.finishedAt,
                    openSettings: { openSettings() },
                    showFolder: { NSWorkspace.shared.activateFileViewerSelecting([config.folder]) }
                )
            }
            DotfilesSteps(model: model, config: config) { openSettings() }
            DotfilesOutput(model: model)
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension DotfilesStep {
    func title(_ mode: DotfilesSyncMode?) -> String {
        switch self {
        case .check: "Check the folder"
        case .sync:
            switch mode {
            case .clone: "Clone the repository"
            case .pull: "Pull the latest changes"
            case nil: "Clone or pull the repository"
            }
        case .script: "Run the setup script"
        }
    }

    var systemImage: String {
        switch self {
        case .check: "folder"
        case .sync: "arrow.down.circle"
        case .script: "terminal"
        }
    }
}

private struct DotfilesSettingsNeeded: View {
    let settings: DotfilesSettings
    let openSettings: () -> Void

    var body: some View {
        StateMessage(systemImage: "gearshape", title: title, message: message) {
            EmptyView()
        } actions: {
            Button(action: openSettings) {
                HStack(spacing: Spacing.xs) {
                    Text("Open Settings")
                    ShortcutHint("⌘,", onAccent: true)
                }
            }
            .buttonStyle(.nexus(.primary))
            .help("Open Settings (⌘,)")
        }
    }

    private var title: String {
        settings.hasRepositoryURL ? "Fix the dotfiles settings" : "Set your dotfiles repository"
    }

    private var message: String {
        if !settings.hasRepositoryURL {
            return "Add its URL in Settings. Then Set up dotfiles clones or pulls it into \(settings.folder) and runs \(settings.setupScript)."
        }
        return settings.problem ?? ""
    }
}

private struct DotfilesSteps: View {
    let model: DotfilesModel
    let config: DotfilesConfig
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text("Steps")
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Spacing.sm)
                Button(action: openSettings) {
                    HStack(spacing: Spacing.xs) {
                        Text("Edit settings")
                        ShortcutHint("⌘,")
                    }
                }
                .buttonStyle(.nexus(.plain))
                .help("Edit settings (⌘,)")
            }
            VStack(spacing: 0) {
                row(.check, detail: config.displayFolder)
                divider
                row(.sync, detail: config.repositoryURL)
                divider
                row(.script, detail: config.setupScript)
            }
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.border)
            .frame(height: Size.border)
            .padding(.leading, Spacing.md + Size.icon + Spacing.md)
    }

    private func row(_ step: DotfilesStep, detail: String) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: step.systemImage)
                .frame(width: Size.icon, height: Size.icon)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(step.title(model.syncMode))
                    .textStyle(.body)
                    .foregroundStyle(Color.textPrimary)
                Text(verbatim: detail)
                    .textStyle(.code)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let status = model.steps[step] {
                StepBadge(status: status)
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
    }
}

private struct StepBadge: View {
    let status: DotfilesStepStatus

    var body: some View {
        switch status {
        case .waiting: Badge(label: "Waiting")
        case .running: Badge(label: "Running", variant: .accent, systemImage: "arrow.triangle.2.circlepath")
        case .done: Badge(label: "Done", variant: .success, systemImage: "checkmark")
        case .failed: Badge(label: "Failed", variant: .error, systemImage: "xmark")
        case .notRun: Badge(label: "Not run")
        }
    }
}

private struct DotfilesOutput: View {
    let model: DotfilesModel
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text("Output")
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Spacing.sm)
                if !model.log.isEmpty {
                    Button(action: copy) {
                        Label(copied ? "Copied" : "Copy output", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.nexus(.plain))
                }
            }
            Group {
                if model.log.isEmpty {
                    Text(placeholder)
                        .textStyle(.body)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
                } else {
                    lines
                        .frame(maxHeight: .infinity)
                }
            }
            .background(Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.lg)
                    .strokeBorder(Color.border, lineWidth: Size.border)
            }
        }
    }

    private var placeholder: String {
        model.lastRun == nil
            ? "Output from Git and the setup script shows here while it runs."
            : "The last run's output isn't kept after Nexus quits."
    }

    private var lines: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let notice = model.log.droppedNotice {
                        Text(notice)
                            .textStyle(.caption)
                            .foregroundStyle(Color.textSecondary)
                            .padding(.bottom, Spacing.sm)
                    }
                    ForEach(model.log.lines) { line in
                        Text(verbatim: line.kind == .command ? "$ \(line.text)" : line.text.isEmpty ? " " : line.text)
                            .textStyle(.code)
                            .foregroundStyle(line.kind == .command ? Color.textSecondary : Color.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .textSelection(.enabled)
                .padding(Spacing.md)
            }
            .onChange(of: model.log.lines.last?.id) { _, _ in
                if let last = model.log.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onAppear {
                if let last = model.log.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .accessibilityLabel("Output")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.log.text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
