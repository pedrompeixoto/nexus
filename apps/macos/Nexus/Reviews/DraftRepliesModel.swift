import Foundation
import Observation

/// The findings of one finished review, and posting the user's replies to
/// them. `ReviewsModel` keeps the findings, so edits outlive this screen.
@Observable
final class DraftRepliesModel {
    let id: PullRequest.ID
    var selection: ReviewFinding.ID?
    /// Nil until GitHub says what can have comments. Nothing is posted before.
    private(set) var changes: ReviewedChanges?
    private(set) var error: GitHubError?
    private(set) var isLoading = false

    @ObservationIgnored private let reviews: ReviewsModel
    @ObservationIgnored private let github: any ReviewCommenting
    /// The last one skipped comes back first.
    @ObservationIgnored private var skipped: [ReviewFinding.ID] = []
    @ObservationIgnored private var posts: [ReviewFinding.ID: Task<Void, Never>] = [:]

    init(reviews: ReviewsModel, id: PullRequest.ID, github: any ReviewCommenting = GitHubReviewComments()) {
        self.reviews = reviews
        self.id = id
        self.github = github
        selectFirstDraft()
    }

    /// When the screen appears, since this can change the review.
    func prepare() {
        reviews.loadFindings(of: id)
        if selected == nil { selectFirstDraft() }
    }

    var review: Review? { reviews[id] }
    var findings: [ReviewFinding] { review?.findings ?? [] }
    /// The one the session would open in.
    var terminal: TerminalApp { review?.openTerminal ?? reviews.terminals.current }
    var selected: ReviewFinding? { findings.first { $0.id == selection } }

    var hasNewCommits: Bool {
        guard let changes, let review else { return false }
        return changes.headSHA != review.target.headSHA
    }

    func place(for finding: ReviewFinding) -> CommentPlace? { changes?.place(for: finding) }

    func load() async {
        guard !isLoading, let target = review?.target else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            changes = try await github.changes(of: target)
            error = nil
        } catch {
            if !isCancellation(error) { self.error = Self.gitHubError(error) }
        }
    }

    func edit(_ finding: ReviewFinding.ID, reply: String) {
        update(finding) { if $0.status == .draft { $0.reply = reply } }
    }

    func post(_ id: ReviewFinding.ID) {
        guard let review, let finding = findings.first(where: { $0.id == id }), finding.canPost, let place = place(for: finding) else { return }
        let body = finding.comment(at: place)
        update(id) {
            $0.status = .posting
            $0.postError = nil
        }
        selectNextDraft(after: id)
        let (runID, github, reviews, pullRequest) = (review.runID, github, reviews, self.id)
        posts[id] = Task {
            let result: Result<URL, any Error>
            do {
                result = .success(try await github.post(body, at: place, of: review.target))
            } catch {
                result = .failure(error)
            }
            reviews.update(id, of: pullRequest, run: runID) { finding in
                switch result {
                case let .success(url):
                    finding.status = .posted(url)
                    finding.reply = body
                case let .failure(error):
                    finding.status = .draft
                    finding.postError = Self.message(for: Self.gitHubError(error))
                }
            }
            posts[id] = nil
        }
    }

    /// For a reply that GitHub didn't take on its line or file, such as after a force-push.
    func postOnPullRequest(_ id: ReviewFinding.ID) {
        update(id) { $0.commentsOnPullRequest = true }
        post(id)
    }

    func toggleSkipped(_ id: ReviewFinding.ID) {
        guard let finding = findings.first(where: { $0.id == id }) else { return }
        switch finding.status {
        case .draft:
            update(id) { $0.status = .skipped }
            skipped.append(id)
            selectNextDraft(after: id)
        case .skipped:
            restore(id)
        case .posting, .posted:
            break
        }
    }

    func undoSkip() {
        while let id = skipped.popLast() {
            guard findings.contains(where: { $0.id == id && $0.status == .skipped }) else { continue }
            return restore(id)
        }
    }

    func moveSelection(by offset: Int) {
        guard !findings.isEmpty else { return }
        let index = findings.firstIndex { $0.id == selection }
        selection = findings[min(max((index ?? -1) + offset, 0), findings.count - 1)].id
    }

    func openSession() { reviews.openSession(id) }

    func settle() async {
        while let post = posts.values.first { await post.value }
    }

    private func restore(_ id: ReviewFinding.ID) {
        update(id) { $0.status = .draft }
        selection = id
    }

    private func selectFirstDraft() {
        selection = (findings.first { $0.status == .draft } ?? findings.first)?.id
    }

    /// The next one to decide on, also from the top again. Stays if there's none.
    private func selectNextDraft(after id: ReviewFinding.ID) {
        guard let index = findings.firstIndex(where: { $0.id == id }) else { return }
        let others = findings[(index + 1)...] + findings[..<index]
        if let next = others.first(where: { $0.status == .draft }) { selection = next.id }
    }

    private func update(_ finding: ReviewFinding.ID, _ change: (inout ReviewFinding) -> Void) {
        guard let review else { return }
        reviews.update(finding, of: id, run: review.runID, change)
    }

    private static func gitHubError(_ error: any Error) -> GitHubError {
        error as? GitHubError ?? .network(error.localizedDescription)
    }

    private static func message(for error: GitHubError) -> String {
        let presentation = GitHubErrorPresentation(error)
        let message = "\(presentation.title). \(presentation.message)"
        return switch error {
        // GitHub may have got it, and only the answer was lost.
        case .network, .unavailable: "\(message) Check the pull request before you post again, since the comment may be there."
        default: message
        }
    }
}
