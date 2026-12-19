import Foundation
import Observation

/// Runs local reviews of pull requests with Claude Code: one at a time per
/// pull request, each in a terminal and in a worktree of its own made from the
/// user's clone.
@Observable
final class ReviewsModel {
    /// How often it looks at the sessions.
    static let tickInterval: Duration = .seconds(2)
    /// How long the terminal gets to start a session.
    static let openTimeout: TimeInterval = 60
    /// How long a stopped agent gets to exit before it's killed.
    static let stopGrace: Duration = .seconds(5)
    /// Then the review is ready without the agent's drafts.
    static let draftTimeout: Duration = .seconds(300)

    /// A problem to show above the list, with what fixes it.
    struct Notice: Equatable {
        let reviewID: String
        let repository: String
        let number: Int
        let problem: ReviewProblem
    }

    private(set) var reviews: [String: Review] = [:]
    private(set) var notice: Notice?
    /// Shared with the babysitters.
    let clones: CloneFolders
    /// Shared with the babysitters.
    let terminals: TerminalSettings

    /// Nil keeps everything in memory, for tests, which can also pass reviews to show.
    @ObservationIgnored let root: URL?
    @ObservationIgnored private let alerts: (any AlertDelivering)?
    @ObservationIgnored private let sessionStatus: @MainActor (_ sessionID: String) -> AgentStatus?
    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let locator: ClaudeLocator
    @ObservationIgnored private let workspace: ReviewWorkspace
    @ObservationIgnored private let openTerminal: @MainActor (URL, TerminalApp) -> Void
    @ObservationIgnored private let showTerminal: @MainActor (TerminalApp) -> Void
    @ObservationIgnored private let now: () -> Date
    /// Pull requests whose folder the user is choosing.
    @ObservationIgnored private var asking: Set<PullRequest.ID> = []
    @ObservationIgnored private var preparing: [UUID: Task<URL?, Never>] = [:]
    /// Reviews whose replies are being written, and the agent that does it.
    @ObservationIgnored private var drafting: Set<UUID> = []
    @ObservationIgnored private var drafters: [UUID: ReviewAgent] = [:]
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]

    /// `sessionStatus` is what the Agents screen knows about a session.
    init(
        root: URL?,
        clones: CloneFolders,
        terminals: TerminalSettings,
        alerts: (any AlertDelivering)? = nil,
        sessionStatus: @escaping @MainActor (_ sessionID: String) -> AgentStatus? = { _ in nil },
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fallbackDirectories: [String]? = nil,
        openTerminal: @escaping @MainActor (URL, TerminalApp) -> Void = { $1.open($0) },
        showTerminal: @escaping @MainActor (TerminalApp) -> Void = { $0.show() },
        now: @escaping () -> Date = Date.init,
        showing reviews: [Review] = []
    ) {
        self.root = root
        self.clones = clones
        self.terminals = terminals
        self.alerts = alerts
        self.sessionStatus = sessionStatus
        self.environment = environment
        locator = ClaudeLocator(environment: environment, fallbackDirectories: fallbackDirectories)
        var gitEnvironment = environment
        gitEnvironment["GIT_TERMINAL_PROMPT"] = "0"
        workspace = ReviewWorkspace(environment: gitEnvironment)
        self.openTerminal = openTerminal
        self.showTerminal = showTerminal
        self.now = now
        self.reviews = loadReviews().merging(reviews.map { ($0.id, $0) }) { $1 }
    }

    static var defaultRoot: URL { AgentPaths.folder.appendingPathComponent("Reviews", isDirectory: true) }

    subscript(pullRequest: PullRequest.ID) -> Review? { reviews[pullRequest] }

    /// Whether Nexus says itself when the session's review is ready.
    func isReviewing(sessionID: String) -> Bool {
        reviews.values.contains { $0.sessionID == sessionID && $0.status == .reviewing }
    }

    // MARK: - Actions

    /// Reviews the pull request's latest commit. A finished or failed review
    /// of it is replaced; a running one is left alone.
    func start(_ pr: PullRequest) {
        let existing = reviews[pr.id]
        if existing?.isRunning == true { return }
        if notice?.reviewID == pr.id { notice = nil }
        var review = Review(
            runID: UUID(), id: pr.id,
            target: ReviewTarget(repository: pr.repository, number: pr.number, url: pr.url, headSHA: ""),
            status: .preparing, startedAt: now()
        )
        guard let claude = locator.claude() else {
            existing.map(discard)
            fail(&review, .claudeMissing)
            return
        }
        guard let path = clones[pr.repository] else {
            // Keeps the old review if no folder is chosen.
            ask(for: review, claude: claude)
            return
        }
        existing.map(discard)
        guard FileManager.default.fileExists(atPath: path) else {
            fail(&review, .folderMissing(path: path))
            return
        }
        begin(review, folder: URL(fileURLWithPath: path, isDirectory: true), claude: claude)
    }

    /// Asks for the repo's clone, then reviews the pull request from it.
    func chooseFolder(for pr: PullRequest) {
        if reviews[pr.id]?.isRunning == true { return }
        guard let claude = locator.claude() else {
            start(pr)
            return
        }
        let review = Review(
            runID: UUID(), id: pr.id,
            target: ReviewTarget(repository: pr.repository, number: pr.number, url: pr.url, headSHA: ""),
            status: .preparing, startedAt: now()
        )
        ask(for: review, claude: claude)
    }

    /// Stops a running review, or removes a finished one. Ends its session and
    /// deletes its worktree.
    func remove(_ id: PullRequest.ID) {
        guard let review = reviews.removeValue(forKey: id) else { return }
        if notice?.reviewID == id { notice = nil }
        save()
        discard(review)
    }

    func perform(_ action: ReviewAction, on pr: PullRequest) {
        switch action {
        case .start, .startAgain: start(pr)
        case .stop, .remove: remove(pr.id)
        case .openSession: openSession(pr.id)
        case .chooseFolder: chooseFolder(for: pr)
        // A screen of its own.
        case .draftReplies: break
        }
    }

    func dismissNotice() {
        notice = nil
    }

    /// Brings the review's session to the front, or opens it again in the chosen
    /// terminal if it was closed.
    func openSession(_ id: PullRequest.ID) {
        // It may have been closed just now.
        if let review = reviews[id] { check(review) }
        guard let review = reviews[id], review.canOpenSession, let worktree = review.worktree else { return }
        if let terminal = review.openTerminal {
            showTerminal(terminal)
            return
        }
        guard FileManager.default.fileExists(atPath: worktree) else {
            notice = Notice(
                reviewID: id, repository: review.target.repository, number: review.target.number,
                problem: .couldNotStart("The review's worktree is gone: \(worktree). Review the pull request again.")
            )
            return
        }
        guard let claude = locator.claude() else {
            notice = Notice(reviewID: id, repository: review.target.repository, number: review.target.number, problem: .claudeMissing)
            return
        }
        open(review, claude: claude)
    }

    /// Nexus is quitting. Sessions go on in their terminal, and a review that's
    /// still being prepared can be retried after the next launch.
    func stopForQuit() {
        for (id, review) in reviews where review.status == .preparing {
            preparing[review.runID]?.cancel()
            reviews[id]?.status = .failed(.interrupted)
            reviews[id]?.finishedAt = now()
        }
        // The next launch drafts the replies again.
        drafters.values.forEach { $0.terminate() }
        drafters = [:]
        drafting = []
        save()
    }

    /// Waits for work in the background, such as removing a worktree.
    func settle() async {
        while let task = pending.values.first ?? preparing.values.first.map({ task in Task { _ = await task.value } }) {
            await task.value
        }
    }

    // MARK: - Watching

    func run() async {
        while !Task.isCancelled {
            tick()
            try? await Task.sleep(for: Self.tickInterval)
        }
    }

    /// Sees which sessions started, ended, or are done with their review.
    func tick() {
        for review in reviews.values where review.openedAt != nil || review.status == .reviewing { check(review) }
    }

    private func check(_ before: Review) {
        var review = before
        let directory = directory(for: review)
        // Nil if it ended before Nexus quit, while the replies were drafted.
        var didEnd = review.openedAt == nil
        var didStart = true
        if didEnd {
            // Nothing left to look at.
        } else if let process = review.process {
            didEnd = !process.isRunning
        } else if FileManager.default.fileExists(atPath: directory.pid.path) {
            // Nil for one too short to be seen running, such as when the folder wasn't trusted.
            review.process = Self.process(in: directory)
            didEnd = review.process == nil
        } else if let openedAt = review.openedAt, now().timeIntervalSince(openedAt) > Self.openTimeout {
            didEnd = true
            didStart = false
            // Nobody would follow a session that starts after this.
            try? FileManager.default.removeItem(at: directory.script)
        }
        let terminal = (review.terminal ?? .terminal).name
        if didEnd { Self.close(&review) }

        guard review.status == .reviewing, !drafting.contains(review.runID) else {
            if review != before { update(review) }
            return
        }
        // After looking at the process, so a turn that ended just before it did isn't missed.
        let turn = ReviewTurn.read(directory.lastTurn) ?? ReviewTurn.read(directory.draftedTurn)
        if let turn, !turn.isWaiting {
            review.needsUser = nil
            update(review)
            draftReplies(review, directory: directory)
        } else if didEnd {
            fail(&review, didStart ? .sessionEnded : .couldNotStart(
                "\(terminal) didn't start the session. Open \(terminal) to see if it's waiting for something, then try again."
            ))
        } else {
            let stopped = ReviewTurn.read(directory.stopped)
            review.needsUser = stopped != nil || review.sessionID.flatMap(sessionStatus) == .needsMe ? true : nil
            if review != before { update(review) }
            // The Agents screen alerts about questions, but not about these.
            if let stopped, before.needsUser != true, let alerts {
                let why = AgentMessage.line(stopped.message) ?? "Claude stopped before the review was done."
                let alert = ReviewAlerts.stopped(review, why: why)
                track { await alerts.deliver([alert]) }
            }
        }
    }

    private static func close(_ review: inout Review) {
        review.openedAt = nil
        review.process = nil
        review.needsUser = nil
    }

    // MARK: - Running

    private func ask(for review: Review, claude: URL) {
        guard asking.insert(review.id).inserted else { return }
        track {
            defer { self.asking.remove(review.id) }
            guard let folder = await self.clones.choose(for: review.target.repository) else { return }
            if self.reviews[review.id]?.isRunning == true { return }
            if let existing = self.reviews[review.id] { self.discard(existing) }
            if self.notice?.reviewID == review.id { self.notice = nil }
            self.begin(review, folder: folder, claude: claude, remember: true)
        }
    }

    private func begin(_ review: Review, folder: URL, claude: URL, remember: Bool = false) {
        reviews[review.id] = review
        save()
        let runID = review.runID
        preparing[runID] = Task {
            let root = await prepare(review, folder: folder, claude: claude, remember: remember)
            preparing[runID] = nil
            return root
        }
    }

    /// Returns the clone's top folder, once known, so a stop can clean up.
    private func prepare(_ review: Review, folder: URL, claude: URL, remember: Bool) async -> URL? {
        var review = review
        let repository = review.target.repository
        guard let root = await workspace.repositoryRoot(of: folder) else {
            if isCurrent(review) { fail(&review, .notARepository(path: folder.path)) }
            return nil
        }
        guard isCurrent(review) else { return root }
        guard let remote = await workspace.remote(for: repository, in: root) else {
            if isCurrent(review) { fail(&review, .notAClone(path: root.path)) }
            return root
        }
        guard isCurrent(review) else { return root }
        let directory = directory(for: review)
        if remember { clones.remember(root, for: repository) }
        review.root = root.path
        review.worktree = directory.worktree.path
        update(review)
        do {
            try directory.create()
            review.target.headSHA = try await workspace.checkOut(
                pullRequest: review.target.number, remote: remote, in: root, to: directory.worktree,
                ref: "refs/nexus/reviews/\(review.runID.uuidString.lowercased())"
            )
        } catch let failure as ReviewWorkspace.Failure {
            if isCurrent(review) { fail(&review, failure.step == .fetch ? .fetchFailed(failure.detail) : .worktreeFailed(failure.detail)) }
            return root
        } catch {
            if isCurrent(review), !isCancellation(error) { fail(&review, .couldNotStart(error.localizedDescription)) }
            return root
        }
        guard isCurrent(review) else { return root }

        let skill = ReviewSkill.find(in: root)
        do {
            try skill?.writePlugin(to: directory.plugin)
        } catch {
            fail(&review, .couldNotStart("Can't write to \(directory.url.path): \(error.localizedDescription)"))
            return root
        }
        review.skill = skill?.command ?? ReviewCommand.defaultSkill
        open(review, claude: claude)
        return root
    }

    /// Opens the review's session in the chosen terminal: a new one, unless it
    /// already got its prompt.
    private func open(_ review: Review, claude: URL) {
        var review = review
        let directory = directory(for: review)
        let manager = FileManager.default
        let isDone = review.status == .ready || drafting.contains(review.runID)
        // One from before reviews ran in a terminal always has a session.
        let resumes = review.sessionID != nil
            && (isDone || review.terminal == nil || manager.fileExists(atPath: directory.started.path))
        let sessionID = resumes ? review.sessionID! : UUID().uuidString.lowercased()
        let command = ReviewCommand(
            claude: claude, pullRequest: review.target, sessionID: sessionID, skill: review.skill ?? ReviewCommand.defaultSkill,
            settingsFile: directory.settings, plugin: manager.fileExists(atPath: directory.plugin.path) ? directory.plugin : nil
        )
        do {
            try directory.create()
            let turns = isDone ? [] : [directory.lastTurn, directory.draftedTurn, directory.stopped]
            for leftover in [directory.pid] + turns { try? manager.removeItem(at: leftover) }
            try ReviewCommand.settings(directory: directory).write(to: directory.settings, options: .atomic)
            try TerminalScript(
                arguments: [claude.path] + (resumes ? command.resumeArguments(isDone: isDone) : command.reviewArguments),
                folder: directory.worktree.path,
                environment: ReviewCommand.environment(environment), base: environment,
                pidFile: directory.pid, extraPath: locator.fallbackDirectories
            ).write(to: directory.script)
        } catch {
            let problem = ReviewProblem.couldNotStart("Can't write to \(directory.url.path): \(error.localizedDescription)")
            if isDone {
                notice = Notice(reviewID: review.id, repository: review.target.repository, number: review.target.number, problem: problem)
            } else {
                fail(&review, problem)
            }
            return
        }
        if notice?.reviewID == review.id { notice = nil }
        let terminal = terminals.current
        review.sessionID = sessionID
        review.terminal = terminal
        review.process = nil
        review.openedAt = now()
        if !isDone {
            review.status = .reviewing
            review.finishedAt = nil
        }
        update(review)
        openTerminal(directory.script, terminal)
    }

    /// Nil unless the session runs. It wrote the file itself, so a process that
    /// started later is another program that got the same ID.
    private static func process(in directory: ReviewDirectory) -> ProcessIdentity? {
        guard let text = try? String(contentsOf: directory.pid, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let written = try? FileManager.default.attributesOfItem(atPath: directory.pid.path)[.modificationDate] as? Date,
              let process = ProcessIdentity(pid: pid), process.startedAt <= written.timeIntervalSince1970 + 1
        else { return nil }
        return process
    }

    /// Has an agent write a reply for each of the review's findings, and then
    /// the review is ready, unless that agent says it isn't done. Without them, the review's own text has to do, so
    /// this never fails a review.
    private func draftReplies(_ review: Review, directory: ReviewDirectory) {
        guard let sessionID = review.sessionID, drafting.insert(review.runID).inserted else { return }
        let runID = review.runID
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.lastTurn.path) {
            try? manager.removeItem(at: directory.draftedTurn)
            try? manager.moveItem(at: directory.lastTurn, to: directory.draftedTurn)
        }
        track {
            let drafts = await self.drafts(runID, sessionID: sessionID, target: review.target, directory: directory)
            // Not if Nexus is quitting, or the review was removed.
            guard self.drafting.remove(runID) != nil else { return }
            self.drafters[runID] = nil
            if let output = drafts, ReviewFinding.isReviewUnfinished(in: output) {
                // Waits for the next turn, which the user has to start.
                try? Data("{}".utf8).write(to: directory.stopped, options: .atomic)
                try? manager.removeItem(at: directory.draftedTurn)
                return
            }
            let findings = drafts.flatMap { ReviewFinding.drafts(from: $0, worktree: directory.worktree.path) }
            self.finish(runID, findings: findings ?? Self.findings(inReviewOf: directory))
        }
    }

    private func drafts(_ runID: UUID, sessionID: String, target: ReviewTarget, directory: ReviewDirectory) async -> Data? {
        guard let claude = locator.claude() else { return nil }
        let command = ReviewCommand(
            claude: claude, pullRequest: target, sessionID: sessionID, skill: ReviewCommand.defaultSkill, settingsFile: directory.settings
        )
        var environment = ReviewCommand.environment(environment)
        environment["PATH"] = locator.path
        guard let agent = try? ReviewAgent.launch(
            claude, arguments: command.draftArguments, prompt: ReviewCommand.draftPrompt, in: directory.worktree,
            environment: environment, output: directory.drafts, log: directory.draftsLog
        ) else { return nil }
        drafters[runID] = agent
        let timeout = Task {
            try await Task.sleep(for: Self.draftTimeout)
            await agent.stop(grace: Self.stopGrace)
        }
        let status = await agent.exitStatus()
        timeout.cancel()
        return status == 0 ? try? Data(contentsOf: directory.drafts) : nil
    }

    private static func findings(inReviewOf directory: ReviewDirectory) -> [ReviewFinding] {
        let text = ReviewTurn.read(directory.draftedTurn)?.message ?? (try? String(contentsOf: directory.oldReview, encoding: .utf8)) ?? ""
        return ReviewFinding.drafts(fromReview: text, worktree: directory.worktree.path)
    }

    /// For a review from before Nexus kept findings.
    func loadFindings(of id: PullRequest.ID) {
        guard var review = reviews[id], review.status == .ready, review.findings == nil else { return }
        review.findings = Self.findings(inReviewOf: directory(for: review))
        update(review)
    }

    /// Does nothing if the review was removed or run again meanwhile.
    func update(_ finding: ReviewFinding.ID, of id: PullRequest.ID, run: UUID, _ change: (inout ReviewFinding) -> Void) {
        guard var review = reviews[id], review.runID == run, let index = review.findings?.firstIndex(where: { $0.id == finding }) else { return }
        change(&review.findings![index])
        if review != reviews[id] { update(review) }
    }

    private func finish(_ runID: UUID, findings: [ReviewFinding]) {
        guard var review = reviews.values.first(where: { $0.runID == runID }), review.status == .reviewing else { return }
        review.finishedAt = now()
        review.status = .ready
        review.findings = findings
        update(review)
        if let alerts {
            let alert = ReviewAlerts.ready(review)
            track { await alerts.deliver([alert]) }
        }
    }

    private func fail(_ review: inout Review, _ problem: ReviewProblem) {
        review.status = .failed(problem)
        review.finishedAt = now()
        Self.close(&review)
        update(review)
        showProblem(of: review.id)
    }

    /// Says again why a review failed.
    func showProblem(of id: PullRequest.ID) {
        guard let review = reviews[id], let problem = review.problem else { return }
        notice = Notice(reviewID: id, repository: review.target.repository, number: review.target.number, problem: problem)
    }

    private func update(_ review: Review) {
        reviews[review.id] = review
        save()
    }

    private func isCurrent(_ review: Review) -> Bool {
        !Task.isCancelled && reviews[review.id]?.runID == review.runID
    }

    /// Stops the review's work and deletes everything it made, in the background.
    private func discard(_ review: Review) {
        let prepare = preparing.removeValue(forKey: review.runID)
        prepare?.cancel()
        drafting.remove(review.runID)
        let drafter = drafters.removeValue(forKey: review.runID)
        let directory = directory(for: review)
        let workspace = workspace
        let knownRoot = review.root.map { URL(fileURLWithPath: $0, isDirectory: true) }
        track {
            let root = await prepare?.value ?? knownRoot
            // The terminal may not have started it yet, and then it shouldn't.
            try? FileManager.default.removeItem(at: directory.script)
            await drafter?.stop(grace: Self.stopGrace)
            if review.openedAt != nil {
                await (review.process ?? Self.process(in: directory))?.stop(grace: Self.stopGrace)
            }
            await workspace.remove(worktree: directory.worktree, from: root)
            try? FileManager.default.removeItem(at: directory.url)
        }
    }

    private func track(_ work: @escaping () async -> Void) {
        let id = UUID()
        pending[id] = Task {
            await work()
            pending[id] = nil
        }
    }

    // MARK: - Files

    /// Without a root, reviews still need a folder for their worktree.
    private func directory(for review: Review) -> ReviewDirectory {
        let name = review.runID.uuidString.lowercased()
        return ReviewDirectory(
            url: root?.appendingPathComponent(name, isDirectory: true)
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("nexus-review-\(name)", isDirectory: true)
        )
    }

    private var reviewsFile: URL? { root?.appendingPathComponent("reviews.json") }

    private func loadReviews() -> [String: Review] {
        guard let file = reviewsFile, let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([Review].self, from: data)
        else { return [:] }
        var reviews: [String: Review] = [:]
        for var review in list {
            // Sessions go on in their terminal without Nexus, but one that wasn't opened yet can't.
            if review.isRunning, review.sessionID == nil || review.terminal == nil { review.status = .failed(.interrupted) }
            for index in (review.findings ?? []).indices where review.findings?[index].status == .posting {
                review.findings?[index].status = .draft
                review.findings?[index].postError = "Nexus quit while it was posting this. Check the pull request first, since the comment may be there."
            }
            reviews[review.id] = review
        }
        return reviews
    }

    private func save() {
        guard let root, let file = reviewsFile else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(reviews.values.sorted { $0.startedAt < $1.startedAt }) else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
    }
}

/// A running `claude -p`. Its answer goes to a file, and so does its log.
nonisolated final class ReviewAgent: Sendable {
    private let handle: ProcessHandle
    private let exit: Task<Int32, Never>

    private init(handle: ProcessHandle, exit: Task<Int32, Never>) {
        self.handle = handle
        self.exit = exit
    }

    /// The prompt goes in on standard input.
    static func launch(
        _ claude: URL, arguments: [String], prompt: String, in folder: URL, environment: [String: String], output: URL, log: URL
    ) throws -> ReviewAgent {
        let process = Process()
        process.executableURL = claude
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment
        let manager = FileManager.default
        manager.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        manager.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let outputFile = try FileHandle(forWritingTo: output)
        let logFile = try FileHandle(forWritingTo: log)
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = outputFile
        process.standardError = logFile
        let (exits, continuation) = AsyncStream.makeStream(of: Int32.self)
        process.terminationHandler = { process in
            continuation.yield(process.terminationStatus)
            continuation.finish()
        }
        defer {
            try? outputFile.close()
            try? logFile.close()
        }
        try process.run()
        let writer = input.fileHandleForWriting
        try? writer.write(contentsOf: Data((prompt + "\n").utf8))
        try? writer.close()
        let exit = Task {
            var iterator = exits.makeAsyncIterator()
            return await iterator.next() ?? -1
        }
        return ReviewAgent(handle: ProcessHandle(process), exit: exit)
    }

    func exitStatus() async -> Int32 {
        await exit.value
    }

    func terminate() {
        handle.terminate()
    }

    /// Asks the agent to stop, and kills it if it hasn't after `grace`.
    func stop(grace: Duration) async {
        handle.terminate()
        let handle = handle
        let killer = Task {
            try await Task.sleep(for: grace)
            handle.kill()
        }
        _ = await exit.value
        killer.cancel()
    }
}
