import AppKit
import Foundation
import Observation

/// Runs local reviews of pull requests with Claude Code: one at a time per
/// pull request, each in a worktree of its own made from the user's clone.
@Observable
final class ReviewsModel {
    static let foldersKey = "reviewFolders"
    /// How long a stopped agent gets to exit before it's killed.
    static let stopGrace: Duration = .seconds(5)

    /// A problem to show above the list, with what fixes it.
    struct Notice: Equatable {
        let reviewID: String
        let repository: String
        let number: Int
        let problem: ReviewProblem
    }

    private(set) var reviews: [String: Review] = [:]
    private(set) var notice: Notice?
    /// Each repository's clone, such as `owner/repo` → its top folder.
    private(set) var folders: [String: String]

    /// Nil keeps everything in memory, for tests, which can also pass reviews to show.
    @ObservationIgnored let root: URL?
    @ObservationIgnored private let store: any SettingsStore
    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let locator: ClaudeLocator
    @ObservationIgnored private let workspace: ReviewWorkspace
    @ObservationIgnored private let chooseFolder: @MainActor (_ repository: String, _ start: URL?) async -> URL?
    @ObservationIgnored private let openTerminal: @MainActor (URL) -> Void
    @ObservationIgnored private let now: () -> Date
    /// Pull requests whose folder the user is choosing.
    @ObservationIgnored private var asking: Set<PullRequest.ID> = []
    @ObservationIgnored private var preparing: [UUID: Task<URL?, Never>] = [:]
    @ObservationIgnored private var agents: [UUID: ReviewAgent] = [:]
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]

    init(
        root: URL?,
        store: any SettingsStore = UserDefaults.standard,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fallbackDirectories: [String]? = nil,
        chooseFolder: @escaping @MainActor (_ repository: String, _ start: URL?) async -> URL? = ReviewsModel.chooseFolderWithPanel,
        openTerminal: @escaping @MainActor (URL) -> Void = ReviewsModel.openInTerminal,
        now: @escaping () -> Date = Date.init,
        showing reviews: [Review] = []
    ) {
        self.root = root
        self.store = store
        self.environment = environment
        locator = ClaudeLocator(environment: environment, fallbackDirectories: fallbackDirectories)
        var gitEnvironment = environment
        gitEnvironment["GIT_TERMINAL_PROMPT"] = "0"
        workspace = ReviewWorkspace(environment: gitEnvironment)
        self.chooseFolder = chooseFolder
        self.openTerminal = openTerminal
        self.now = now
        folders = store.data(forKey: Self.foldersKey)
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        self.reviews = loadReviews().merging(reviews.map { ($0.id, $0) }) { $1 }
    }

    static var defaultRoot: URL { AgentPaths.folder.appendingPathComponent("Reviews", isDirectory: true) }

    subscript(pullRequest: PullRequest.ID) -> Review? { reviews[pullRequest] }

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
        guard let path = folders[pr.repository] else {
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

    /// Stops a running review, or removes a finished one, and deletes its worktree.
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
        }
    }

    func dismissNotice() {
        notice = nil
    }

    /// Opens the agent's session in Terminal, in the review's worktree and
    /// with the same restrictions.
    func openSession(_ id: PullRequest.ID) {
        guard let review = reviews[id], review.canOpenSession, let sessionID = review.sessionID,
              let worktree = review.worktree, let directory = directory(for: review.runID)
        else { return }
        guard let claude = locator.claude() else {
            notice = Notice(reviewID: id, repository: review.target.repository, number: review.target.number, problem: .claudeMissing)
            return
        }
        let command = ReviewCommand(
            claude: claude, pullRequest: review.target, sessionID: sessionID,
            skill: review.skill ?? ReviewCommand.defaultSkill, settingsFile: directory.appendingPathComponent("settings.json"),
            plugin: Self.plugin(in: directory)
        )
        let script = directory.appendingPathComponent("open-in-terminal.command")
        do {
            try writeSettings(to: command.settingsFile)
            try terminalScript(command, worktree: worktree).write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            notice = Notice(
                reviewID: id, repository: review.target.repository, number: review.target.number,
                problem: .couldNotStart("Can't write \(script.path): \(error.localizedDescription)")
            )
            return
        }
        openTerminal(script)
    }

    /// Nexus is quitting: stops the agents, and keeps the worktrees, so the
    /// reviews can be opened or removed after the next launch.
    func stopForQuit() {
        for (id, review) in reviews where review.isRunning {
            preparing[review.runID]?.cancel()
            agents[review.runID]?.terminate()
            reviews[id]?.status = .failed(.interrupted)
            reviews[id]?.finishedAt = now()
        }
        save()
    }

    /// Waits for work in the background, such as removing a worktree.
    func settle() async {
        while let task = pending.values.first ?? preparing.values.first.map({ task in Task { _ = await task.value } }) {
            await task.value
        }
    }

    // MARK: - Running

    private func ask(for review: Review, claude: URL) {
        guard asking.insert(review.id).inserted else { return }
        let start = folders.values.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        track {
            defer { self.asking.remove(review.id) }
            guard let folder = await self.chooseFolder(review.target.repository, start) else { return }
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
        guard isCurrent(review), let directory = directory(for: review.runID) ?? temporaryDirectory(for: review.runID) else {
            return root
        }
        if remember {
            folders[repository] = root.path
            store.set(try? JSONEncoder().encode(folders), forKey: Self.foldersKey)
        }
        let worktree = directory.appendingPathComponent("worktree", isDirectory: true)
        review.root = root.path
        review.worktree = worktree.path
        update(review)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            review.target.headSHA = try await workspace.checkOut(
                pullRequest: review.target.number, remote: remote, in: root, to: worktree,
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
            try skill?.writePlugin(to: directory.appendingPathComponent("plugin", isDirectory: true))
            let command = ReviewCommand(
                claude: claude, pullRequest: review.target, sessionID: UUID().uuidString.lowercased(),
                skill: skill?.command ?? ReviewCommand.defaultSkill,
                settingsFile: directory.appendingPathComponent("settings.json"),
                plugin: Self.plugin(in: directory)
            )
            try writeSettings(to: command.settingsFile)
            let agent = try ReviewAgent.launch(
                command, in: worktree,
                environment: ReviewCommand.environment(environment, path: locator.path),
                output: directory.appendingPathComponent("review.md"),
                log: directory.appendingPathComponent("claude.log")
            )
            agents[review.runID] = agent
            review.sessionID = command.sessionID
            review.skill = command.skill
            review.status = .reviewing
            update(review)
            let runID = review.runID
            track {
                let status = await agent.exitStatus()
                self.finish(runID, status: status, log: directory.appendingPathComponent("claude.log"))
            }
        } catch {
            fail(&review, .couldNotStart("Can't run \(claude.path): \(error.localizedDescription)"))
        }
        return root
    }

    private func finish(_ runID: UUID, status: Int32, log: URL) {
        agents[runID] = nil
        guard var review = reviews.values.first(where: { $0.runID == runID }), review.status == .reviewing else { return }
        review.finishedAt = now()
        if status == 0 {
            review.status = .ready
            update(review)
        } else {
            fail(&review, .agentFailed(status: status, detail: Self.lastLine(of: log)))
        }
    }

    private func fail(_ review: inout Review, _ problem: ReviewProblem) {
        review.status = .failed(problem)
        review.finishedAt = now()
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
        let agent = agents.removeValue(forKey: review.runID)
        let directory = directory(for: review.runID) ?? temporaryDirectory(for: review.runID)
        let workspace = workspace
        let knownRoot = review.root.map { URL(fileURLWithPath: $0, isDirectory: true) }
        track {
            let root = await prepare?.value ?? knownRoot
            await agent?.stop(grace: Self.stopGrace)
            if let directory {
                await workspace.remove(worktree: directory.appendingPathComponent("worktree", isDirectory: true), from: root)
                try? FileManager.default.removeItem(at: directory)
            }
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

    private func directory(for runID: UUID) -> URL? {
        root?.appendingPathComponent(runID.uuidString.lowercased(), isDirectory: true)
    }

    /// Without a root, reviews still need a folder for their worktree.
    private func temporaryDirectory(for runID: UUID) -> URL? {
        FileManager.default.temporaryDirectory.appendingPathComponent("nexus-review-\(runID.uuidString.lowercased())", isDirectory: true)
    }

    private static func plugin(in directory: URL) -> URL? {
        let plugin = directory.appendingPathComponent("plugin", isDirectory: true)
        return FileManager.default.fileExists(atPath: plugin.path) ? plugin : nil
    }

    private var reviewsFile: URL? { root?.appendingPathComponent("reviews.json") }

    private func loadReviews() -> [String: Review] {
        guard let file = reviewsFile, let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([Review].self, from: data)
        else { return [:] }
        var reviews: [String: Review] = [:]
        for var review in list {
            // Nexus quit, or crashed, while it ran.
            if review.isRunning { review.status = .failed(.interrupted) }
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

    private func writeSettings(to file: URL) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try ReviewCommand.settings.write(to: file, options: .atomic)
    }

    private func terminalScript(_ command: ReviewCommand, worktree: String) -> String {
        let agentEnvironment = ReviewCommand.environment(environment, path: locator.path)
        let exports = agentEnvironment.keys.sorted()
            .filter { agentEnvironment[$0] != environment[$0] }
            .map { "export \($0)=\(Self.quoted(agentEnvironment[$0] ?? ""))" }
        let unsets = environment.keys.sorted().filter { agentEnvironment[$0] == nil }.map { "unset \($0)" }
        let arguments = ([command.claude.path] + command.resumeArguments).map(Self.quoted).joined(separator: " ")
        return (["#!/bin/sh", "cd \(Self.quoted(worktree)) || exit 1"] + exports + unsets + ["exec \(arguments)", ""])
            .joined(separator: "\n")
    }

    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func lastLine(of log: URL) -> String? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        let line = text.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return line.map { String($0.trimmingCharacters(in: .whitespaces).prefix(300)) }
    }

    // MARK: - System

    static func chooseFolderWithPanel(repository: String, start: URL?) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = "Choose your local clone of \(repository). Nexus remembers it for the next review."
        panel.prompt = "Choose"
        panel.directoryURL = start
        let response = if let window = NSApp.keyWindow {
            await panel.beginSheetModal(for: window)
        } else {
            panel.runModal()
        }
        return response == .OK ? panel.url : nil
    }

    static func openInTerminal(_ script: URL) {
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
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

    static func launch(_ command: ReviewCommand, in folder: URL, environment: [String: String], output: URL, log: URL) throws -> ReviewAgent {
        let process = Process()
        process.executableURL = command.claude
        process.arguments = command.reviewArguments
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
        try? writer.write(contentsOf: Data((command.prompt + "\n").utf8))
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
