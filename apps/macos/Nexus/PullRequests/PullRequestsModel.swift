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

        /// The rows that match the search and the filters.
        fileprivate(set) var rows: [PullRequest] = []
        /// Rows whose status the filters need and that has none yet.
        fileprivate(set) var uncheckedCount = 0
        /// By the search, the filters or both.
        fileprivate(set) var isFiltered = false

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
    /// The rows are the ones saved at `lastUpdated`, and no refresh has
    /// replaced them yet.
    private(set) var isShowingSaved = false
    /// Review and CI status, which load after the rows. A row without one
    /// shows placeholders; a refresh keeps the old one until the new arrives.
    private(set) var statuses: [PullRequest.ID: PullRequestStatus] = [:]
    /// Why the last statuses failed to load. Their rows keep placeholders.
    private(set) var statusError: GitHubError?
    var selection: PullRequest.ID?
    private(set) var filters: PullRequestFilters
    private(set) var query = PullRequestQuery()
    /// What GitHub found for the searches since the last refresh, for pages
    /// that haven't loaded.
    private var found: [PullRequestSection: Found] = [:]
    /// The last search of each section. The view reads the rows many times
    /// for each change, and the search looks at all of them.
    @ObservationIgnored private var searched: [PullRequestSection: Searched] = [:]
    /// Where the list was when its view went away, so going back shows the
    /// same rows. Only the view reads it, when it comes back.
    @ObservationIgnored var place: ScrollPlace.Mark?

    private struct Found {
        let generation: Int
        let rows: [PullRequest]
    }

    private struct Searched {
        let loaded: [PullRequest]
        let found: [PullRequest]
        let query: PullRequestQuery
        let matches: [PullRequest]
    }

    private let loader: any PullRequestLoading
    private let cache: (any PullRequestStoring)?
    private let store: (any SettingsStore)?
    private let now: () -> Date
    /// Goes up with each refresh, so a page asked for before it is dropped.
    private var generation = 0
    /// The account whose pull requests are shown.
    private var account: String?

    /// Without a cache, nothing is saved or shown from a previous launch, and
    /// without a store, no filters are.
    init(
        loader: any PullRequestLoading = GitHubPullRequestSearch(),
        cache: (any PullRequestStoring)? = nil,
        store: (any SettingsStore)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.loader = loader
        self.cache = cache
        self.store = store
        filters = store.map(PullRequestFilters.init(store:)) ?? PullRequestFilters()
        self.now = now
    }

    subscript(section: PullRequestSection) -> SectionState {
        var state = states[section] ?? SectionState()
        let loaded = state.list?.rows ?? []
        state.isFiltered = filters.isActive || query.isActive
        let candidates = query.isActive ? matches(in: section, loaded: loaded, hasMore: state.needsPage) : loaded
        guard filters.isActive else {
            state.rows = candidates
            return state
        }
        for pullRequest in candidates {
            switch filters.matches(pullRequest, statuses[pullRequest.id]) {
            case true?: state.rows.append(pullRequest)
            case false?: break
            case nil: state.uncheckedCount += 1
            }
        }
        return state
    }

    private func matches(in section: PullRequestSection, loaded: [PullRequest], hasMore: Bool) -> [PullRequest] {
        let found = hasMore ? found[section]?.rows ?? [] : []
        if let last = searched[section], last.query == query, last.loaded == loaded, last.found == found { return last.matches }
        let rows = found.isEmpty ? loaded : PullRequestList.sortedByUpdate(PullRequestList.uniqued(loaded + found))
        let matches = rows.filter(query.matches)
        searched[section] = Searched(loaded: loaded, found: found, query: query, matches: matches)
        return matches
    }

    /// Every loaded row, whatever the search and the filters.
    var loadedRows: [PullRequest] { PullRequestSection.allCases.flatMap { states[$0]?.list?.rows ?? [] } }

    /// The rows that match the search and the filters.
    var rows: [PullRequest] { PullRequestSection.allCases.flatMap { self[$0].rows } }

    var hasLoaded: Bool { PullRequestSection.allCases.contains { self[$0].list != nil } }

    /// Every section loaded, and none has a pull request.
    var isEmpty: Bool {
        PullRequestSection.allCases.allSatisfy { self[$0].list?.rows.isEmpty == true && !self[$0].needsPage }
    }

    /// Everything loaded, and the search and the filters leave none of it.
    var hasNoMatches: Bool {
        !isEmpty && PullRequestSection.allCases.allSatisfy {
            let state = self[$0]
            return state.isFiltered && state.rows.isEmpty && state.uncheckedCount == 0 && !state.needsPage
        }
    }

    func toggle(_ option: PullRequestFilters.Option) { setFilters { $0.toggle(option) } }
    func clearFilters(in group: PullRequestFilters.Group) { setFilters { $0.clear(group) } }
    func clearFilters() { setFilters { $0 = PullRequestFilters() } }

    private func setFilters(_ change: (inout PullRequestFilters) -> Void) {
        keepingSelection { change(&filters) }
        if let store { filters.save(to: store) }
    }

    /// Selects the first match, so ↵ opens it.
    func search(for text: String) {
        // A text field also sets its text when it loses focus.
        guard text != query.text else { return }
        query = PullRequestQuery(text)
        if query.isActive || selectedPullRequest == nil { selectFirst() }
    }

    /// Asks GitHub for matches on pages that haven't loaded, so they don't
    /// wait for the pages before them. It only finds whole words, so the pages
    /// still load. They also find these, and say so when they can't load, so
    /// this doesn't.
    func findMatches() async {
        guard let text = query.gitHubText, let account else { return }
        let generation = generation
        guard await loader.login() == account, let token = try? await loader.token() else { return }
        await withTaskGroup { group in
            for section in PullRequestSection.allCases where self[section].needsPage {
                group.addTask { await self.findMatches(text, in: section, token: token, generation: generation) }
            }
        }
    }

    private func findMatches(_ text: String, in section: PullRequestSection, token: String, generation: Int) async {
        guard let matches = try? await loader.matches(text, in: section, token: token) else { return }
        guard generation == self.generation, text == query.gitHubText else { return }
        let before = found[section].flatMap { $0.generation == generation ? $0.rows : nil } ?? []
        keepingSelection { found[section] = Found(generation: generation, rows: PullRequestList.uniqued(matches + before)) }
        let loaded = Set(states[section]?.list?.rows.map(\.id) ?? [])
        await loadStatuses(of: matches.filter { !loaded.contains($0.id) && query.matches($0) }, token: token, generation: generation)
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

    func status(of pullRequest: PullRequest) -> PullRequestStatus? {
        statuses[pullRequest.id]
    }

    func loadIfNeeded() async {
        guard error == nil, PullRequestSection.allCases.contains(where: { self[$0].isPending }) else { return }
        await refresh()
    }

    /// Loads each section again from the top, as far down as it was loaded,
    /// and only then replaces it, so the rows don't go away meanwhile. The
    /// first one, and one after the account changes, first shows the list
    /// saved for the account.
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
        statusError = nil
        let generation = generation
        do {
            // The saved list shows without waiting for the token, since gh can
            // hang on a keychain prompt.
            async let credential = loader.token()
            let account = await loader.login()
            if account != self.account { switchAccount(to: account) }
            let token = try await credential
            async let mine = reload(.mine, token: token, generation: generation)
            async let involved = reload(.involved, token: token, generation: generation)
            let failures = try await [PullRequestSection.mine: mine, .involved: involved].compactMapValues { $0 }
            // A section without rows shows its own failure, unless none has any.
            error = PullRequestSection.allCases
                .filter { !hasLoaded || self[$0].list != nil }
                .compactMap { failures[$0] }
                .first
            if selection == nil { selectFirst() }
            if failures.isEmpty {
                lastUpdated = now()
                isShowingSaved = false
                if !query.isActive { found = [:] }
                let shown = Set((loadedRows + found.values.flatMap(\.rows)).map(\.id))
                statuses = statuses.filter { shown.contains($0.key) }
                save()
            }
            await findMatches()
        } catch {
            // Nil when the view went away mid-load; keep what we had.
            if let failure = Self.gitHubError(error) { self.error = failure }
        }
    }

    /// Call when the account may have changed outside Nexus, so the old one's
    /// rows go without waiting for a refresh.
    func refreshIfAccountChanged() async {
        guard account != nil, let login = await loader.login(), login != account else { return }
        await refresh()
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
            let account = await loader.login()
            let token = try await loader.token()
            guard generation == self.generation else { return }
            // The page would be another account's, below rows that aren't.
            guard account == self.account else { return await refresh() }
            let page = try await loader.page(of: section, from: start, token: token)
            guard generation == self.generation else { return }
            var list = self[section].list
            if list == nil { list = PullRequestList(page) } else { list?.append(page) }
            show(SectionState(list: list), in: section)
            if lastUpdated == nil, PullRequestSection.allCases.allSatisfy({ self[$0].list != nil }) { lastUpdated = now() }
            await loadStatuses(of: page.pullRequests, token: token, generation: generation)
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

    /// Returns why it failed, and then keeps the rows from before. Each
    /// page's statuses load while the next page does, and the rows show
    /// without waiting for them.
    private func reload(_ section: PullRequestSection, token: String, generation: Int) async throws -> GitHubError? {
        let old = self[section].list
        do {
            return try await withThrowingTaskGroup { group in
                var page = try await loader.page(of: section, from: PullRequestPageStart(), token: token)
                var list = PullRequestList(page)
                while true {
                    let rows = page.pullRequests
                    group.addTask { await self.loadStatuses(of: rows, token: token, generation: generation) }
                    guard let next = list.next, !list.reachesEnd(of: old) else { break }
                    page = try await loader.page(of: section, from: next, token: token)
                    list.append(page)
                }
                show(SectionState(list: list), in: section)
                try await group.waitForAll()
                return nil
            }
        } catch {
            guard let failure = Self.gitHubError(error) else { throw error }
            states[section]?.isRefreshing = false
            if old == nil { states[section]?.pageError = failure }
            return failure
        }
    }

    private func loadStatuses(of pullRequests: [PullRequest], token: String, generation: Int) async {
        guard !pullRequests.isEmpty else { return }
        do {
            // Still right for these pull requests, even after a refresh started.
            let loaded = try await loader.statuses(of: pullRequests.map(\.id), token: token)
            keepingSelection { statuses.merge(loaded) { $1 } }
        } catch {
            guard generation == self.generation, let failure = Self.gitHubError(error) else { return }
            statusError = failure
        }
    }

    /// Another account's rows never show, not even while its own load.
    private func switchAccount(to login: String?) {
        account = login
        for section in PullRequestSection.allCases { states[section] = SectionState(isRefreshing: true) }
        statuses = [:]
        found = [:]
        searched = [:]
        selection = nil
        lastUpdated = nil
        isShowingSaved = false
        error = nil
        if let login { showSaved(for: login) }
    }

    private func showSaved(for login: String) {
        guard let saved = cache?.load(for: login) else { return }
        for (section, list) in saved.lists {
            states[section] = SectionState(list: list, isRefreshing: self[section].isRefreshing)
        }
        statuses = saved.statuses
        lastUpdated = saved.savedAt
        isShowingSaved = true
        if selection == nil { selectFirst() }
    }

    private func save() {
        guard let cache, let account else { return }
        let lists = states.compactMapValues(\.list)
        guard lists.count == PullRequestSection.allCases.count else { return }
        cache.save(PullRequestSnapshot(savedAt: lastUpdated ?? now(), lists: lists, statuses: statuses), for: account)
    }

    private func show(_ state: SectionState, in section: PullRequestSection) {
        keepingSelection { states[section] = state }
    }

    /// Selects a row nearby if the change takes the selected one away.
    private func keepingSelection(_ change: () -> Void) {
        let oldOrder = rows.map(\.id)
        change()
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
