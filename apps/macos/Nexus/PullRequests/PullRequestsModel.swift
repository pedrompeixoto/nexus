import Foundation
import Observation

@Observable
final class PullRequestsModel {
    struct SectionState {
        /// Nil until the first page loads.
        fileprivate(set) var list: PullRequestList?
        /// Loading again from the top. No page loads until that's done.
        fileprivate(set) var isRefreshing = false
        fileprivate(set) var isLoadingPage = false
        /// Why the page after the loaded rows failed.
        fileprivate(set) var pageError: GitHubError?

        var rows: [PullRequest] { list?.rows ?? [] }
        var needsPage: Bool { list?.hasMore ?? true }
        /// The first page neither loaded nor failed yet.
        var isPending: Bool { list == nil && pageError == nil }
    }

    /// How close to a section's end the selection gets before its next page loads.
    static let prefetchDistance = 5

    private var states: [PullRequestSection: SectionState] = [:]
    /// A failed refresh, or a first load that got nothing. A page that fails
    /// sets its section's `pageError` instead.
    private(set) var error: GitHubError?
    private(set) var isRefreshing = false
    private(set) var lastUpdated: Date?
    var selection: PullRequest.ID?
    /// Where the list was when its view went away, so going back shows the
    /// same rows. Only the view reads it, when it comes back.
    @ObservationIgnored var place: ScrollPlace.Mark?

    private let loader: any PullRequestLoading
    private let now: () -> Date
    /// Goes up with each refresh, so a page asked for before it is dropped.
    private var generation = 0

    init(loader: any PullRequestLoading = GitHubPullRequestSearch(), now: @escaping () -> Date = Date.init) {
        self.loader = loader
        self.now = now
    }

    subscript(section: PullRequestSection) -> SectionState {
        states[section] ?? SectionState()
    }

    var rows: [PullRequest] { PullRequestSection.allCases.flatMap { self[$0].rows } }

    var hasLoaded: Bool { PullRequestSection.allCases.contains { self[$0].list != nil } }

    /// Every section loaded, and none has a pull request.
    var isEmpty: Bool {
        PullRequestSection.allCases.allSatisfy { self[$0].list?.rows.isEmpty == true && !self[$0].needsPage }
    }

    var partialErrors: [String] {
        var seen = Set<String>()
        return PullRequestSection.allCases
            .flatMap { self[$0].list?.partialErrors ?? [] }
            .filter { seen.insert($0).inserted }
    }

    var selectedPullRequest: PullRequest? {
        rows.first { $0.id == selection }
    }

    func loadIfNeeded() async {
        guard error == nil, PullRequestSection.allCases.contains(where: { self[$0].isPending }) else { return }
        await refresh()
    }

    /// Loads each section again from the top, as far down as it was loaded,
    /// and only then replaces it, so the rows don't go away meanwhile.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            for section in PullRequestSection.allCases { states[section]?.isRefreshing = false }
        }
        generation += 1
        for section in PullRequestSection.allCases {
            states[section, default: SectionState()].isRefreshing = true
            states[section]?.isLoadingPage = false
            if self[section].list == nil { states[section]?.pageError = nil }
        }
        if !hasLoaded { error = nil }
        do {
            let token = try await loader.token()
            async let mine = reload(.mine, token: token)
            async let involved = reload(.involved, token: token)
            let failures = try await [PullRequestSection.mine: mine, .involved: involved].compactMapValues { $0 }
            // A section without rows shows its own failure, unless none has any.
            error = PullRequestSection.allCases
                .filter { !hasLoaded || self[$0].list != nil }
                .compactMap { failures[$0] }
                .first
            if selection == nil { selectFirst() }
            if failures.isEmpty { lastUpdated = now() }
        } catch {
            // Nil when the view went away mid-load; keep what we had.
            if let failure = Self.gitHubError(error) { self.error = failure }
        }
    }

    /// Loads the section's next page, or its first if that failed. Also
    /// retries a page that failed.
    func loadPage(of section: PullRequestSection) async {
        guard !self[section].isRefreshing, !self[section].isLoadingPage, self[section].needsPage else { return }
        let generation = generation
        states[section, default: SectionState()].isLoadingPage = true
        states[section]?.pageError = nil
        do {
            let start = self[section].list?.next ?? PullRequestPageStart()
            let page = try await loader.page(of: section, from: start, token: loader.token())
            guard generation == self.generation else { return }
            var list = self[section].list
            if list == nil { list = PullRequestList(page) } else { list?.append(page) }
            show(SectionState(list: list), in: section)
            if lastUpdated == nil, PullRequestSection.allCases.allSatisfy({ self[$0].list != nil }) { lastUpdated = now() }
        } catch {
            guard generation == self.generation else { return }
            states[section]?.isLoadingPage = false
            states[section]?.pageError = Self.gitHubError(error)
        }
    }

    /// The section whose next page should load because the selection is near
    /// its end. A page that failed waits for a retry.
    var sectionToPrefetch: PullRequestSection? {
        PullRequestSection.allCases.first { section in
            let state = self[section]
            return state.needsPage && state.pageError == nil
                && state.rows.suffix(Self.prefetchDistance).contains { $0.id == selection }
        }
    }

    func moveSelection(by offset: Int) {
        let rows = rows
        guard !rows.isEmpty else { return }
        guard let index = rows.firstIndex(where: { $0.id == selection }) else {
            selection = (offset >= 0 ? rows.first : rows.last)?.id
            return
        }
        // The next row is still loading, so don't skip ahead to the next section.
        if offset > 0, let section = sectionToPrefetch, self[section].rows.last?.id == selection { return }
        selection = rows[min(max(index + offset, 0), rows.count - 1)].id
    }

    func selectFirst() { selection = rows.first?.id }
    func selectLast() { selection = rows.last?.id }

    static func reconcile(selection: String?, oldOrder: [String], newOrder: [String]) -> String? {
        guard !newOrder.isEmpty else { return nil }
        guard let selection else { return newOrder.first }
        if newOrder.contains(selection) { return selection }
        let oldIndex = oldOrder.firstIndex(of: selection) ?? 0
        return newOrder[min(oldIndex, newOrder.count - 1)]
    }

    /// Returns why it failed, and then keeps the rows from before.
    private func reload(_ section: PullRequestSection, token: String) async throws -> GitHubError? {
        let old = self[section].list
        do {
            var list = try await PullRequestList(loader.page(of: section, from: PullRequestPageStart(), token: token))
            while let next = list.next, !list.reachesEnd(of: old) {
                list.append(try await loader.page(of: section, from: next, token: token))
            }
            show(SectionState(list: list), in: section)
            return nil
        } catch {
            guard let failure = Self.gitHubError(error) else { throw error }
            states[section]?.isRefreshing = false
            if old == nil { states[section]?.pageError = failure }
            return failure
        }
    }

    private func show(_ state: SectionState, in section: PullRequestSection) {
        let oldOrder = rows.map(\.id)
        states[section] = state
        // Until Mine answers, the first row isn't known.
        guard selection != nil || !self[.mine].isPending else { return }
        selection = Self.reconcile(selection: selection, oldOrder: oldOrder, newOrder: rows.map(\.id))
    }

    /// Nil when the load was cancelled.
    private static func gitHubError(_ error: any Error) -> GitHubError? {
        if isCancellation(error) { return nil }
        return error as? GitHubError ?? .api(error.localizedDescription)
    }
}
