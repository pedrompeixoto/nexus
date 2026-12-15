import AppKit
import SwiftUI

struct DotfilesSettingsSection: View {
    @Bindable var settings: DotfilesSettings

    var body: some View {
        SettingsSection(title: "Dotfiles") {
            SettingsTextRow(
                label: "Repository URL",
                text: $settings.repositoryURL,
                placeholder: DotfilesValidation.urlExample,
                help: "SSH or HTTPS. Git uses your own Git setup and SSH keys.",
                error: settings.repositoryURLProblem
            )
            SettingsTextRow(
                label: "Folder",
                text: $settings.folder,
                placeholder: DotfilesSettings.defaultFolder,
                help: "Nexus clones the repository here if the folder doesn't exist yet.",
                error: settings.folderProblem
            ) {
                Button("Choose…", action: chooseFolder)
                    .buttonStyle(.nexus(.secondary))
            }
            SettingsTextRow(
                label: "Setup script",
                text: $settings.setupScript,
                placeholder: DotfilesSettings.defaultSetupScript,
                help: "A path inside the repository. It runs in your login shell, from the folder.",
                error: settings.setupScriptProblem
            )
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder for your dotfiles."
        if settings.folderProblem == nil {
            panel.directoryURL = settings.folderURL.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.useFolder(url)
    }
}
