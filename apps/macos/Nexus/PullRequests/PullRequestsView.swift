import AppKit
import SwiftUI

struct PullRequestsView: View {
    let model: PullRequestsModel
    let reviews: ReviewsModel
    let babysitters: BabysitterModel
    let showDraftReplies: (PullRequest.ID) -> Void

    @Environment(\.paletteRegistry) private var palette
    /// The list, or the message in its place when nothing matches.
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var listHasFocus = false
    @State private var keys = ListKeys()
    @State private var copiedLink = false
    @State private var showsFilters = false
    @State private var confirmation: Confirmation?
    @State private var scrollPosition = ScrollPosition()
    @State private var place: ScrollPlace
    /// A row to scroll to that isn't laid out yet, so its place isn't known.
    @State private var rowToReveal: PullRequest.ID?

    /// Before a finished review or a babysitter's proposal goes, since that can't be undone.
    private struct Confirmation {
        let title: String
        var message = "This deletes the finished review, its draft replies and its worktree, and closes its session. Your clone and comments on GitHub aren't touched."
        let button: String
        let confirm: () -> Void
    }

    init(
        model: PullRequestsModel, reviews: ReviewsModel, babysitters: BabysitterModel,
        showDraftReplies: @escaping (PullRequest.ID) -> Void = { _ in }
    ) {
        self.showDraftReplies = showDraftReplies
        self.model = model
        self.reviews = reviews
        self.babysitters = babysitters
        _place = State(initialValue: ScrollPlace(returningTo: model.place))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.hasLoaded { searchBar }
            Rectangle()
                .fill(Color.border)
                .frame(height: Size.border)
            content
        }
        .task { await model.loadIfNeeded() }
        .task(id: model.query.gitHubText) {
            guard model.query.isActive, (try? await Task.sleep(for: Self.searchDelay)) != nil else { return }
            await model.findMatches()
        }
        .focusedSceneValue(\.refresh, ViewAction(perform: refresh))
        .focusedSceneValue(\.copyLink, model.selectedPullRequest.map { pr in ViewAction { copyLink(pr) } })
        .paletteSource("pullRequests", screen: .pullRequests, actions: {
            PullRequestPalette.actions(
                selected: model.selectedPullRequest,
                failedPages: PullRequestSection.allCases.filter { model[$0].pageError != nil },
                refresh: refresh,
                retryPage: loadPage,
                open: open,
                copyLink: copyLink
            ) + PullRequestPalette.searchActions(
                isSearching: model.query.isActive, focus: { searchFocused = true }, clear: { model.search(for: "") }
            ) + PullRequestPalette.filterActions(
                model.filters, show: { showsFilters = true }, toggle: model.toggle, clear: { model.clearFilters() }
            ) + reviewActions + babysitActions
        })
        .confirmationDialog(
            confirmation?.title ?? "",
            isPresented: Binding { confirmation != nil } set: { if !$0 { confirmation = nil } },
            presenting: confirmation
        ) { confirmation in
            Button(confirmation.button, role: .destructive, action: confirmation.confirm)
        } message: { confirmation in
            Text(confirmation.message)
        }
        .onChange(of: showsFilters) { _, shows in
            if !shows { listFocused = true }
        }
    }

    private var reviewActions: [PaletteEntry] {
        let selected = model.selectedPullRequest
        let listed = Set(model.loadedRows.map(\.id))
        return ReviewPalette.actions(selected: selected, review: selected.flatMap { reviews[$0.id] }, terminal: reviews.terminals.current) { action in
            selected.map { review($0, action) }
        } + ReviewPalette.otherReviews(
            reviews.reviews.values.filter { !listed.contains($0.id) && $0.id != selected?.id },
            terminal: reviews.terminals.current,
            draftReplies: { showDraftReplies($0.id) },
            open: { reviews.openSession($0.id) },
            remove: { review in
                remove("\(review.target.repository)#\(review.target.number)", asks: ReviewAction.remove.asks(for: review)) {
                    reviews.remove(review.id)
                }
            }
        )
    }

    private var babysitActions: [PaletteEntry] {
        let selected = model.selectedPullRequest.flatMap { canBabysit($0) ? $0 : nil }
        let listed = Set(model.loadedRows.map(\.id))
        return BabysitPalette.actions(
            selected: selected, state: selected.flatMap { babysitters.state(of: $0.id) },
            terminal: selected.map { babysitters.terminal(of: $0.id) } ?? .terminal
        ) { action in
            selected.map { babysit($0, action) }
        } + BabysitPalette.others(babysitters.babysitters.values.filter { !listed.contains($0.id) && $0.id != selected?.id }) { babysitter in
            stopBabysitting(babysitter.id, "\(babysitter.target.repository)#\(babysitter.target.number)", .stop)
        }
    }

    /// Only the user's own, since the babysitter pushes to the branch.
    private func canBabysit(_ pr: PullRequest) -> Bool {
        model[.mine].rows.contains { $0.id == pr.id }
    }

    private func babysit(_ pr: PullRequest, _ action: BabysitAction) {
        if action == .stop {
            stopBabysitting(pr.id, pr.reference, action)
        } else {
            babysitters.perform(action, on: pr)
        }
    }

    private func stopBabysitting(_ id: PullRequest.ID, _ reference: String, _ action: BabysitAction) {
        guard action.asks(for: babysitters.state(of: id)) else { return babysitters.stop(id) }
        confirmation = Confirmation(
            title: "Stop babysitting \(reference)?", message: "The session waits for your answer. Stopping it drops what it proposed.",
            button: "Stop Babysitting"
        ) { babysitters.stop(id) }
    }

    @ViewBuilder private var babysitNotice: some View {
        if let notice = babysitters.notice {
            let pr = (model.loadedRows + model.rows).first { $0.id == notice.id }
            BabysitNoticeBanner(
                notice: notice,
                actions: pr == nil ? [] : BabysitAction.available(for: babysitters.state(of: notice.id)),
                perform: { action in pr.map { babysit($0, action) } },
                dismiss: babysitters.dismissNotice
            )
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.lg)
        }
    }

    private func review(_ pr: PullRequest, _ action: ReviewAction) {
        if action == .draftReplies { return showDraftReplies(pr.id) }
        guard action.asks(for: reviews[pr.id]) else { return reviews.perform(action, on: pr) }
        if action == .remove {
            remove(pr.reference, asks: true) { reviews.perform(action, on: pr) }
        } else {
            confirmation = Confirmation(title: "Review \(pr.reference) again?", button: "Review Again") { reviews.perform(action, on: pr) }
        }
    }

    private func remove(_ reference: String, asks: Bool, confirm: @escaping () -> Void) {
        guard asks else { return confirm() }
        confirmation = Confirmation(title: "Remove the review of \(reference)?", button: "Remove Review", confirm: confirm)
    }

    @ViewBuilder private var reviewNotice: some View {
        if let notice = reviews.notice {
            let pr = (model.loadedRows + model.rows).first { $0.id == notice.reviewID }
            ReviewNoticeBanner(
                notice: notice,
                actions: pr == nil ? [] : ReviewAction.available(for: reviews[notice.reviewID]),
                review: reviews[notice.reviewID],
                terminal: reviews.terminals.current,
                perform: { action in pr.map { review($0, action) } },
                dismiss: reviews.dismissNotice
            )
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.lg)
        }
    }

    /// How long typing pauses before GitHub is searched.
    private static let searchDelay = Duration.milliseconds(300)

    private var searchBar: some View {
        HStack(spacing: Spacing.sm) {
            NexusSearchField(
                label: "Search pull requests",
                text: Binding { model.query.text } set: { model.search(for: $0) },
                isFocused: $searchFocused,
                perform: perform,
                leave: { listFocused = true }
            )
            .frame(maxWidth: Size.rowTitle)
            .layoutPriority(1)
            PullRequestFilterBar(
                filters: model.filters, showsFilters: $showsFilters, toggle: model.toggle,
                clearGroup: { model.clearFilters(in: $0) }, clear: { model.clearFilters() }
            )
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.bottom, Spacing.lg)
    }

    private var header: some View {
        PullRequestsHeader(
            showsProgress: model.isRefreshing && model.hasLoaded,
            canRefresh: !model.isRefreshing,
            lastUpdated: model.lastUpdated,
            isShowingSaved: model.isShowingSaved,
            copiedLink: copiedLink,
            refresh: refresh
        )
    }

    @ViewBuilder private var content: some View {
        if model.hasLoaded {
            VStack(spacing: 0) {
                if let error = model.error ?? model.statusError {
                    GitHubErrorBanner(error: error, retry: refresh)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.top, Spacing.lg)
                }
                reviewNotice
                babysitNotice
                if let message = model.partialErrors.first {
                    PartialResultsNotice(message: message)
                        .padding(.horizontal, Spacing.xxl)
                        .padding(.top, Spacing.lg)
                }
                if model.isEmpty {
                    EmptyPullRequestsState(refresh: refresh)
                } else {
                    // One view has focus for both. Handing it from one to the
                    // other can fail, and then no key works.
                    VStack(spacing: 0) {
                        if model.hasNoMatches {
                            NoMatchingPullRequestsState(
                                query: model.query, filters: model.filters,
                                clearSearch: { model.search(for: "") }, clearFilters: { model.clearFilters() }
                            )
                        } else {
                            list
                        }
                    }
                    .focusable()
                    .focused($listFocused)
                    .focusEffectDisabled()
                    .onKeyPress(phases: .down, action: handleKey)
                    .onAppear { if !searchFocused { listFocused = true } }
                }
            }
        } else if let error = model.error {
            GitHubErrorState(error: error, retry: refresh)
        } else {
            VStack(spacing: Spacing.md) {
                ProgressView()
                Text("Loading pull requests…")
                    .textStyle(.body)
                    .foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private struct Shown: Equatable {
        let query: PullRequestQuery
        let sections: ScrollPlace.Sections
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PullRequestRowsMinWidth()
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        section(.mine, proxy: proxy)
                        section(.involved, proxy: proxy)
                    }
                }
                .padding(Spacing.xxl)
                .coordinateSpace(.named(PullRequestSectionView.listSpace))
                .readsListFocus($listHasFocus)
            }
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: ClosedRange<CGFloat>.self) { geometry in
                geometry.visibleRect.minY ... max(geometry.visibleRect.minY, geometry.visibleRect.maxY)
            } action: { _, visible in
                place.visible = visible
            }
            .onChange(of: Shown(query: model.query, sections: sections)) { old, new in
                if new.query.isActive, new.query != old.query {
                    // A new search starts at its first match, which is selected.
                    if let offset = place.goToTop() { scrollPosition.scrollTo(y: offset) }
                } else if let offset = place.sectionsWillChange(from: old.sections, to: new.sections) {
                    scrollPosition.scrollTo(y: offset)
                }
            }
            .onChange(of: rowToReveal) { _, row in
                guard let row else { return }
                proxy.scrollTo(row)
                rowToReveal = nil
            }
            .onDisappear { model.place = place.mark(in: sections) }
        }
    }

    private var sections: ScrollPlace.Sections {
        Dictionary(uniqueKeysWithValues: PullRequestSection.allCases.map { section in
            let state = model[section]
            let pageRow: ScrollPlace.Section.PageRow? = if !state.needsPage {
                nil
            } else if let error = state.pageError {
                .failed(error)
            } else {
                .loading
            }
            return (section, ScrollPlace.Section(rows: state.rows, pageRow: pageRow))
        })
    }

    private func section(_ section: PullRequestSection, proxy: ScrollViewProxy) -> some View {
        PullRequestSectionView(
            section: section,
            state: model[section],
            statuses: model.statuses,
            statusesFailed: model.statusError != nil,
            selection: model.selection,
            listHasFocus: listHasFocus,
            onOpen: { pr in
                model.selection = pr.id
                listFocused = true
                open(pr)
            },
            onCopy: copyLink,
            reviews: reviews.reviews,
            reviewTerminal: reviews.terminals.current,
            onReview: { pr, action in
                model.selection = pr.id
                review(pr, action)
            },
            babysitters: babysitters,
            onBabysit: section == .mine ? { pr, action in
                model.selection = pr.id
                babysit(pr, action)
            } : nil,
            onLoadPage: { loadPage(of: section) },
            onPageRowMoved: { old, new in
                place.pageRowMoved(of: section, to: new)
                // An error is taller than the progress it replaces. If all of
                // that was on screen, show all of the error.
                if new.height > old.height, place.shows(old) { proxy.scrollTo(pageRowID(of: section)) }
            },
            onRowsMoved: { rows, frame in
                if let offset = place.rowsMoved(of: section, rows: rows, to: frame) { scrollPosition.scrollTo(y: offset) }
            }
        )
    }

    private func refresh() {
        Task { await model.refresh() }
    }

    private func loadPage(of section: PullRequestSection) {
        Task { await model.loadPage(of: section) }
    }

    private func open(_ pr: PullRequest) {
        palette?.recents.add(pr.paletteID)
        NSWorkspace.shared.open(pr.url)
    }

    private func copyLink(_ pr: PullRequest) {
        PullRequestPalette.copyToPasteboard(pr.url.absoluteString)
        copiedLink = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedLink = false
        }
    }

    private func handleSearchKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        switch (press.key, press.characters) {
        case (_, "/"): searchFocused = true
        case (.escape, _) where model.query.isActive, (_, "h") where model.query.isActive: model.search(for: "")
        case (_, "f"): showsFilters = true
        case (_, "F"): model.clearFilters()
        default: return .ignored
        }
        return .handled
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        if handleSearchKey(press) == .handled { return .handled }
        if model.hasNoMatches { return .ignored }
        if let pr = model.selectedPullRequest, let action = ReviewAction.action(for: press.characters, review: reviews[pr.id]) {
            review(pr, action)
            return .handled
        }
        if let pr = model.selectedPullRequest, canBabysit(pr),
           let action = BabysitAction.action(for: press.characters, state: babysitters.state(of: pr.id)) {
            babysit(pr, action)
            return .handled
        }
        // Then a button in the list has focus, and ↵ is for that.
        if press.key == .return, !listHasFocus { return .ignored }
        let key: ListKeys.Key = switch press.key {
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .return: .returnKey
        default: .character(press.characters)
        }
        switch keys.handle(key) {
        case .unhandled:
            return .ignored
        case .pending:
            return .handled
        case let .command(command):
            perform(command)
            return .handled
        }
    }

    private func perform(_ command: ListCommand) {
        switch command {
        case .up: model.moveSelection(by: -1)
        case .down: model.moveSelection(by: 1)
        case .first: model.selectFirst()
        case .last: model.selectLast()
        case .open:
            model.selectedPullRequest.map(open)
            return
        case .copy:
            model.selectedPullRequest.map(copyLink)
            return
        }
        if let section = model.sectionToPrefetch { loadPage(of: section) }
        guard let selection = model.selection else { return }
        // Below the last loaded row, this also shows that more is loading, or why not.
        switch place.show(selection, in: sections) {
        case .inView: break
        case let .scroll(offset): scrollPosition.scrollTo(y: offset)
        case .unknown: rowToReveal = selection
        }
    }

    private func pageRowID(of section: PullRequestSection) -> PullRequestSectionView.PageRowID {
        PullRequestSectionView.PageRowID(section: section, start: model[section].list?.next)
    }
}

/// The title, the status and Refresh on one line, or the status under the
/// title when they don't fit, so Refresh is never cut off.
struct PullRequestsHeader: View {
    enum Form: CaseIterable {
        case oneLine, stacked
    }

    let showsProgress: Bool
    let canRefresh: Bool
    let lastUpdated: Date?
    let isShowingSaved: Bool
    let copiedLink: Bool
    let refresh: () -> Void
    /// Nil for the first form that fits.
    var form: Form?

    var body: some View {
        Group {
            if let form {
                content(form)
            } else {
                ViewThatFits(in: .horizontal) {
                    content(.oneLine)
                    content(.stacked)
                }
            }
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.lg)
    }

    private func content(_ form: Form) -> some View {
        HStack(spacing: Spacing.md) {
            switch form {
            case .oneLine:
                title
                Spacer(minLength: Spacing.md)
                status(alignment: .trailing)
            case .stacked:
                VStack(alignment: .leading, spacing: 0) {
                    title
                    status(alignment: .leading)
                }
                Spacer(minLength: Spacing.md)
            }
            refreshButton
        }
    }

    /// The progress keeps its place while it's hidden, so the header doesn't
    /// change form when a refresh starts.
    private var title: some View {
        HStack(spacing: Spacing.md) {
            Text("Pull requests")
                .textStyle(.title)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            ZStack {
                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Refreshing")
                }
            }
            .frame(width: Size.icon, height: Size.icon)
        }
    }

    /// As wide as its widest text, so the header doesn't change form when a
    /// link is copied.
    private func status(alignment: Alignment) -> some View {
        ZStack(alignment: alignment) {
            Text("Link copied")
                .opacity(copiedLink ? 1 : 0)
                .accessibilityHidden(!copiedLink)
            if let lastUpdated {
                TimelineView(.everyMinute) { _ in
                    if isShowingSaved {
                        Text("Saved list, updated \(lastUpdated, format: .relative(presentation: .named))")
                    } else {
                        Text("Updated \(lastUpdated, format: .relative(presentation: .named))")
                    }
                }
                .help(lastUpdated.formatted(date: .abbreviated, time: .shortened))
                .opacity(copiedLink ? 0 : 1)
                .accessibilityHidden(copiedLink)
            }
        }
        .textStyle(.caption)
        .foregroundStyle(Color.textSecondary)
        .lineLimit(1)
    }

    private var refreshButton: some View {
        Button(action: refresh) {
            HStack(spacing: Spacing.xs) {
                Label("Refresh", systemImage: "arrow.clockwise")
                ShortcutHint("⌘R")
            }
        }
        .buttonStyle(.nexus(.secondary))
        .disabled(!canRefresh)
        .help("Refresh (⌘R)")
        .fixedSize()
        .layoutPriority(1)
    }
}

private struct PullRequestSectionView: View {
    nonisolated static let listSpace = "pullRequests"

    /// A new one for each page, so a page row that's still in view after a
    /// short page loads the next.
    struct PageRowID: Hashable {
        let section: PullRequestSection
        let start: PullRequestPageStart?
    }

    let section: PullRequestSection
    let state: PullRequestsModel.SectionState
    let statuses: [PullRequest.ID: PullRequestStatus]
    let statusesFailed: Bool
    let selection: PullRequest.ID?
    let listHasFocus: Bool
    let onOpen: (PullRequest) -> Void
    let onCopy: (PullRequest) -> Void
    let reviews: [PullRequest.ID: Review]
    let reviewTerminal: TerminalApp
    let onReview: (PullRequest, ReviewAction) -> Void
    let babysitters: BabysitterModel
    let onBabysit: ((PullRequest, BabysitAction) -> Void)?
    let onLoadPage: () -> Void
    let onPageRowMoved: (_ old: CGRect, _ new: CGRect) -> Void
    let onRowsMoved: ([PullRequest], CGRect) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text(section.title)
                    .textStyle(.headline)
                    .foregroundStyle(Color.textPrimary)
                if let label = state.countLabel {
                    Badge(label: label, monospaced: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                if state.rows.isEmpty, state.uncheckedCount == 0, !state.needsPage {
                    Text(state.isFiltered && state.list?.rows.isEmpty == false ? "No matches." : section.emptyText)
                        .textStyle(.body)
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
                }
                rows
                if state.uncheckedCount > 0, !state.needsPage {
                    if !state.rows.isEmpty { divider }
                    UncheckedRow(count: state.uncheckedCount, failed: statusesFailed)
                }
                if state.needsPage {
                    if !state.rows.isEmpty { divider }
                    PullRequestPageRow(state: state, load: onLoadPage)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.listSpace)) } action: { onPageRowMoved($0, $1) }
                        .id(PageRowID(section: section, start: state.list?.next))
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

    /// Lazy, so a new page only costs the rows that come into view. A lazy
    /// stack guesses where the other rows are from the ones it lays out, so
    /// only rows go in it, all with the same height.
    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(state.rows.enumerated()), id: \.element.id) { index, pr in
                VStack(spacing: 0) {
                    divider.opacity(index > 0 ? 1 : 0)
                    PullRequestRow(
                        pullRequest: pr,
                        status: statuses[pr.id],
                        spokenAge: pr.updatedAt.formatted(.relative(presentation: .named)),
                        isSelected: pr.id == selection,
                        showsFocus: listHasFocus && pr.id == selection,
                        open: { onOpen(pr) },
                        copy: { onCopy(pr) },
                        review: reviews[pr.id],
                        reviewTerminal: reviewTerminal,
                        onReview: { onReview(pr, $0) },
                        babysitter: babysitters.state(of: pr.id),
                        babysitterTerminal: babysitters.terminal(of: pr.id),
                        onBabysit: onBabysit.map { onBabysit in { onBabysit(pr, $0) } }
                    )
                    .equatable()
                }
                .id(pr.id)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.listSpace)) } action: { onRowsMoved(state.rows, $0) }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.border)
            .frame(height: Size.border)
            .padding(.leading, Spacing.md + Size.icon + Spacing.md)
    }
}

/// Pull requests the filters leave out until their review and CI status loads.
private struct UncheckedRow: View {
    let count: Int
    let failed: Bool

    var body: some View {
        let pullRequests = "\(count) pull \(count == 1 ? "request" : "requests")"
        HStack(spacing: Spacing.md) {
            ZStack {
                if failed {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Color.warning)
                        .accessibilityHidden(true)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: Size.icon, height: Size.icon)
            Text(failed ? "Couldn't check \(pullRequests) against the filters." : "Checking \(pullRequests)…")
                .textStyle(.caption)
                .foregroundStyle(Color.textSecondary)
        }
        .padding(.horizontal, Spacing.md)
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension PullRequestsModel.SectionState {
    /// Filtered, the total isn't known until everything loaded.
    var countLabel: String? {
        guard let list else { return nil }
        guard isFiltered else { return list.countLabel }
        return needsPage || uncheckedCount > 0 ? "\(rows.count) so far" : "\(rows.count)"
    }
}

extension PullRequestSection {
    var title: String {
        switch self {
        case .mine: "Mine"
        case .involved: "Involved"
        }
    }

    fileprivate var emptyText: String {
        switch self {
        case .mine: "You have no open pull requests."
        case .involved: "No open pull requests by other people involve you."
        }
    }
}

extension PullRequestList {
    nonisolated var countLabel: String { hasMore ? "\(rows.count) of \(total)" : "\(rows.count)" }
}
