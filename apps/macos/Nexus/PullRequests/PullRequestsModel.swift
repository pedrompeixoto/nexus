import Foundation
import Observation

/// The state of the Pull requests view: the loaded sections, the last error,
/// and the selected row. Lives as long as the window, so switching views and
/// refreshing keep the place.
@Observable
final class PullRequestsModel {
    /// The last loaded sections. `nil` until the first load succeeds; kept
    /// when a later refresh fails.
    private(set) var sections: PullRequestSections?
    /// Why the last load failed, or `nil` if it succeeded.
    private(set) var error: GitHubError?
    /// GitHub's messages from the last successful load for results it left
    /// out, such as repos of an organization that enforces SAML.
    private(set) var partialErrors: [String] = []
    private(set) var isLoading = false
    private(set) var lastUpdated: Date?
    var selection: PullRequest.ID?

    private let loader: any PullRequestLoading
    private let now: () -> Date

    init(loader: any PullRequestLoading = GitHubPullRequestSearch(), now: @escaping () -> Date = Date.init) {
        self.loader = loader
        self.now = now
    }

    var rows: [PullRequest] { sections?.all ?? [] }

    var selectedPullRequest: PullRequest? {
        rows.first { $0.id == selection }
    }

    /// Loads the first time the view opens.
    func loadIfNeeded() async {
        guard sections == nil, error == nil else { return }
        await refresh()
    }

    /// Reloads both sections. Does nothing while a load is running.
    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await loader.load()
            let oldOrder = rows.map(\.id)
            sections = loaded.sections
            partialErrors = loaded.partialErrors
            selection = Self.reconcile(selection: selection, oldOrder: oldOrder, newOrder: loaded.sections.all.map(\.id))
            error = nil
            lastUpdated = now()
        } catch let failure as GitHubError {
            error = failure
        } catch is CancellationError {
            // The view went away mid-load; keep what we had.
        } catch {
            self.error = .api(error.localizedDescription)
        }
    }

    // MARK: Selection

    func moveSelection(by offset: Int) {
        guard !rows.isEmpty else { return }
        guard let index = rows.firstIndex(where: { $0.id == selection }) else {
            selection = (offset >= 0 ? rows.first : rows.last)?.id
            return
        }
        selection = rows[min(max(index + offset, 0), rows.count - 1)].id
    }

    func selectFirst() { selection = rows.first?.id }
    func selectLast() { selection = rows.last?.id }

    /// Keeps the selected PR selected after a reload. If it's gone, selects
    /// the row now at its old position, so the place in the list stays put.
    /// With no selection, selects the first row, so ↵ always does something.
    static func reconcile(selection: String?, oldOrder: [String], newOrder: [String]) -> String? {
        guard !newOrder.isEmpty else { return nil }
        guard let selection else { return newOrder.first }
        if newOrder.contains(selection) { return selection }
        let oldIndex = oldOrder.firstIndex(of: selection) ?? 0
        return newOrder[min(oldIndex, newOrder.count - 1)]
    }
}
