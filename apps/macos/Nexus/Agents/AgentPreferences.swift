import Foundation
import Observation

@Observable
final class AgentPreferences {
    static let linearWorkspaceKey = "linearWorkspace"

    /// What the user typed; `linearWorkspace` is the slug read from it.
    var linearWorkspaceInput: String {
        didSet {
            if let slug = Self.workspaceSlug(from: linearWorkspaceInput) {
                linearWorkspace = slug
                store.set(slug, forKey: Self.linearWorkspaceKey)
            }
        }
    }

    private(set) var linearWorkspace: String

    @ObservationIgnored private let store: any SettingsStore

    init(store: any SettingsStore = UserDefaults.standard) {
        self.store = store
        let saved = store.string(forKey: Self.linearWorkspaceKey).flatMap(Self.workspaceSlug(from:)) ?? ""
        linearWorkspace = saved
        linearWorkspaceInput = saved
    }

    var isWorkspaceInputValid: Bool { Self.workspaceSlug(from: linearWorkspaceInput) != nil }

    func issueURL(_ issue: IssueReference) -> URL? {
        issue.url(workspace: linearWorkspace)
    }

    /// Accepts a workspace's URL key, such as `acme`, or any linear.app link
    /// in that workspace. An empty input clears the workspace.
    static func workspaceSlug(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://", "linear.app/"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        let slug = text.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard slug.count <= 64, slug.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return slug
    }
}
