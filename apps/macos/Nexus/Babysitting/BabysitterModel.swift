import Foundation
import Observation

/// Babysits pull requests: checks GitHub for failed checks and new comments,
/// and hands them to a Claude Code session in a terminal, one per pull request,
/// each in a worktree of its own. Nexus decides what's new, so nothing is
/// raised twice; the session proposes, and asks before it publishes.
@Observable
final class BabysitterModel {
    static let checkInterval: TimeInterval = 60
    /// How often it looks whether the sessions still run.
    static let tickInterval: Duration = .seconds(2)
    /// How long the terminal gets to start a session.
    static let openTimeout: TimeInterval = 60
    /// A single failed check is often just the network, such as after sleep.
    static let failuresToShow = 2

    struct Notice: Equatable {
        let id: PullRequest.ID
        let repository: String
        let number: Int
        let problem: ReviewProblem
    }

    private(set) var babysitters: [PullRequest.ID: Babysitter] = [:]
    private(set) var notice: Notice?
    /// Why GitHub couldn't be checked, for each babysitter it fails for now.
    private var checkFailures: [PullRequest.ID: (count: Int, error: GitHubError)] = [:]

    /// Nil keeps the list in memory, for tests, which can also pass babysitters to show.
    @ObservationIgnored let root: URL?
    @ObservationIgnored private let clones: CloneFolders
    @ObservationIgnored private let terminals: TerminalSettings
    @ObservationIgnored private let loader: any PullRequestActivityLoading
    @ObservationIgnored private let sessionStatus: @MainActor (_ sessionID: String) -> AgentStatus?
    @ObservationIgnored private let installHook: @MainActor () throws -> String
    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let locator: ClaudeLocator
    @ObservationIgnored private let workspace: ReviewWorkspace
    @ObservationIgnored private let openTerminal: @MainActor (URL, TerminalApp) -> Void
    @ObservationIgnored private let showTerminal: @MainActor (TerminalApp) -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var asking: Set<PullRequest.ID> = []
    @ObservationIgnored private var checking: Set<UUID> = []
    @ObservationIgnored private var lastChecks: [UUID: Date] = [:]
    @ObservationIgnored private var preparing: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]

    /// `sessionStatus` is what the Agents screen knows about a session, and
    /// `installHook` returns the hook command that tells it.
    init(
        root: URL?,
        clones: CloneFolders,
        terminals: TerminalSettings,
        loader: any PullRequestActivityLoading = GitHubPullRequestActivity(),
        sessionStatus: @escaping @MainActor (_ sessionID: String) -> AgentStatus?,
        installHook: @escaping @MainActor () throws -> String = BabysitterModel.installHook,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fallbackDirectories: [String]? = nil,
        openTerminal: @escaping @MainActor (URL, TerminalApp) -> Void = { $1.open($0) },
        showTerminal: @escaping @MainActor (TerminalApp) -> Void = { $0.show() },
        now: @escaping () -> Date = Date.init,
        showing babysitters: [Babysitter] = []
    ) {
        self.root = root
        self.clones = clones
        self.terminals = terminals
        self.loader = loader
        self.sessionStatus = sessionStatus
        self.installHook = installHook
        self.environment = environment
        locator = ClaudeLocator(environment: environment, fallbackDirectories: fallbackDirectories)
        var gitEnvironment = environment
        gitEnvironment["GIT_TERMINAL_PROMPT"] = "0"
        workspace = ReviewWorkspace(environment: gitEnvironment)
        self.openTerminal = openTerminal
        self.showTerminal = showTerminal
        self.now = now
        self.babysitters = load().merging(babysitters.map { ($0.id, $0) }) { $1 }
    }

    static var defaultRoot: URL { AgentPaths.folder.appendingPathComponent("Babysitters", isDirectory: true) }

    static func installHook() throws -> String {
        try HookHelperInstaller(bundled: AgentPaths.bundledHelper, installed: AgentPaths.helper).install()
        return ClaudeCodeHooks(settingsURL: ClaudeCodeHooks.defaultSettingsURL, helperURL: AgentPaths.helper).command
    }

    func owns(sessionID: String) -> Bool {
        babysitters.values.contains { $0.sessionID == sessionID }
    }

    func state(of id: PullRequest.ID) -> BabysitState? {
        guard let babysitter = babysitters[id] else { return nil }
        switch babysitter.status {
        case .starting: return .starting
        case let .failed(problem): return .stopped(problem)
        case .watching:
            if let sessionID = babysitter.sessionID, sessionStatus(sessionID) == .needsMe { return .needsMe }
            if let failure = checkFailures[id], failure.count >= Self.failuresToShow { return .cannotCheck(failure.error) }
            return .watching
        }
    }

    /// The terminal its session is in, which may not be the one chosen now.
    func terminal(of id: PullRequest.ID) -> TerminalApp { babysitters[id]?.terminal ?? .terminal }

    // MARK: - Actions

    /// Starts babysitting, or goes on with a session that ended. Does nothing
    /// while one runs.
    func start(_ pr: PullRequest) {
        let existing = babysitters[pr.id]
        if existing?.isRunning == true { return }
        if notice?.id == pr.id { notice = nil }
        var babysitter = Babysitter(
            runID: UUID(), id: pr.id, target: ReviewTarget(repository: pr.repository, number: pr.number, url: pr.url, headSHA: "")
        )
        babysitter.log = existing?.log ?? babysitter.log
        guard let claude = locator.claude() else {
            if var existing {
                fail(&existing, .claudeMissing)
            } else {
                fail(&babysitter, .claudeMissing)
            }
            return
        }
        if let existing, canContinue(existing) {
            open(existing, claude: claude)
            return
        }
        guard let path = clones[pr.repository] else {
            ask(for: babysitter, claude: claude)
            return
        }
        existing.map(discard)
        guard FileManager.default.fileExists(atPath: path) else {
            fail(&babysitter, .folderMissing(path: path))
            return
        }
        begin(babysitter, folder: URL(fileURLWithPath: path, isDirectory: true), claude: claude)
    }

    /// Asks for the repo's clone, then babysits from it.
    func chooseFolder(for pr: PullRequest) {
        let existing = babysitters[pr.id]
        if existing?.isRunning == true { return }
        guard let claude = locator.claude() else {
            start(pr)
            return
        }
        var babysitter = Babysitter(
            runID: UUID(), id: pr.id, target: ReviewTarget(repository: pr.repository, number: pr.number, url: pr.url, headSHA: "")
        )
        babysitter.log = existing?.log ?? babysitter.log
        ask(for: babysitter, claude: claude)
    }

    /// Ends the session and deletes its worktree.
    func stop(_ id: PullRequest.ID) {
        guard let babysitter = babysitters.removeValue(forKey: id) else { return }
        if notice?.id == id { notice = nil }
        checkFailures[id] = nil
        save()
        discard(babysitter)
    }

    func perform(_ action: BabysitAction, on pr: PullRequest) {
        switch action {
        case .start, .startAgain: start(pr)
        case .stop, .remove: stop(pr.id)
        case .show: showTerminal(terminal(of: pr.id))
        case .chooseFolder: chooseFolder(for: pr)
        }
    }

    func dismissNotice() {
        notice = nil
    }

    func showProblem(of id: PullRequest.ID) {
        guard let babysitter = babysitters[id], let problem = babysitter.problem else { return }
        notice = Notice(id: id, repository: babysitter.target.repository, number: babysitter.target.number, problem: problem)
    }

    /// Waits for work in the background, such as removing a worktree.
    func settle() async {
        while let task = pending.values.first ?? preparing.values.first { await task.value }
    }

    // MARK: - Watching

    func run() async {
        while !Task.isCancelled {
            tick()
            try? await Task.sleep(for: Self.tickInterval)
        }
    }

    /// Sees whether the sessions still run, and checks GitHub for those whose
    /// turn it is. A check can take a while, so nothing waits for it.
    func tick() {
        for var babysitter in babysitters.values where babysitter.isRunning {
            guard let directory = directory(of: babysitter), let openedAt = babysitter.openedAt else { continue }
            if babysitter.process == nil {
                // Read once: the session can write it at any time, so a second look may not agree with the first.
                if let pid = Self.processID(in: directory) {
                    guard let process = ProcessIdentity(pid: pid) else {
                        // Too short to be seen running, such as when the folder wasn't trusted.
                        fail(&babysitter, .sessionEnded)
                        continue
                    }
                    babysitter.process = process
                    babysitter.status = .watching
                    update(babysitter)
                } else if now().timeIntervalSince(openedAt) > Self.openTimeout {
                    let name = terminal(of: babysitter.id).name
                    fail(&babysitter, .couldNotStart("\(name) didn't start the session. Open \(name) to see if it's waiting for something, then try again."))
                    continue
                }
            } else if babysitter.process?.isRunning != true {
                fail(&babysitter, .sessionEnded)
                continue
            }
            let last = lastChecks[babysitter.runID] ?? .distantPast
            if babysitter.status == .watching, now().timeIntervalSince(last) >= Self.checkInterval {
                track { await self.check(babysitter.id) }
            }
        }
    }

    /// Looks for something new on GitHub, and hands it to the agent.
    func check(_ id: PullRequest.ID) async {
        guard let babysitter = babysitters[id], babysitter.status == .watching, checking.insert(babysitter.runID).inserted else { return }
        let runID = babysitter.runID
        lastChecks[runID] = now()
        defer { checking.remove(runID) }
        do {
            let activity = try await loader.activity(of: babysitter.target.number, in: babysitter.target.repository)
            guard var current = babysitters[id], current.runID == runID, current.isRunning else { return }
            checkFailures[id] = nil
            guard activity.isOpen else {
                stop(id)
                return
            }
            let before = current
            guard let event = current.log.event(for: activity) else {
                if current != before { update(current) }
                return
            }
            // Saved first: if Nexus quits in between, an event is lost, not raised twice.
            current.eventCount += 1
            update(current)
            do {
                try directory(of: current)?.add(event, number: current.eventCount)
            } catch {
                update(before)
                throw GitHubError.api("Can't write the event: \(error.localizedDescription)")
            }
        } catch {
            guard !isCancellation(error), babysitters[id]?.runID == runID else { return }
            checkFailures[id] = ((checkFailures[id]?.count ?? 0) + 1, error as? GitHubError ?? .api(error.localizedDescription))
        }
    }

    // MARK: - Starting

    private func ask(for babysitter: Babysitter, claude: URL) {
        guard asking.insert(babysitter.id).inserted else { return }
        track {
            defer { self.asking.remove(babysitter.id) }
            guard let folder = await self.clones.choose(for: babysitter.target.repository) else { return }
            if self.babysitters[babysitter.id]?.isRunning == true { return }
            if let existing = self.babysitters[babysitter.id] { self.discard(existing) }
            if self.notice?.id == babysitter.id { self.notice = nil }
            self.begin(babysitter, folder: folder, claude: claude, remember: true)
        }
    }

    private func begin(_ babysitter: Babysitter, folder: URL, claude: URL, remember: Bool = false) {
        update(babysitter)
        let runID = babysitter.runID
        preparing[runID] = Task {
            await prepare(babysitter, folder: folder, claude: claude, remember: remember)
            preparing[runID] = nil
        }
    }

    private func prepare(_ babysitter: Babysitter, folder: URL, claude: URL, remember: Bool) async {
        var babysitter = babysitter
        let target = babysitter.target
        guard let directory = directory(of: babysitter) else { return }
        guard let root = await workspace.repositoryRoot(of: folder) else {
            if isCurrent(babysitter) { fail(&babysitter, .notARepository(path: folder.path)) }
            return
        }
        guard let remote = await workspace.remote(for: target.repository, in: root) else {
            if isCurrent(babysitter) { fail(&babysitter, .notAClone(path: root.path)) }
            return
        }
        guard isCurrent(babysitter) else { return }
        if remember { clones.remember(root, for: target.repository) }
        babysitter.root = root.path
        update(babysitter)
        do {
            let activity = try await loader.activity(of: target.number, in: target.repository)
            guard let headRepository = activity.headRepository else {
                throw GitHubError.api("The pull request's fork is gone, so a fix can't be pushed.")
            }
            // The fork's own remote, for the same sign-in as the user's pushes.
            let pushRemote = await workspace.remote(for: headRepository, in: root) ?? "https://github.com/\(headRepository).git"
            try directory.create()
            babysitter.target.headSHA = try await workspace.checkOut(
                pullRequest: target.number, remote: remote, in: root, to: directory.worktree,
                ref: "refs/nexus/babysitters/\(babysitter.runID.uuidString.lowercased())"
            )
            babysitter.publishing = Babysitter.Publishing(remote: pushRemote, branch: activity.branch, baseRemote: remote)
        } catch let failure as ReviewWorkspace.Failure {
            if isCurrent(babysitter) { fail(&babysitter, failure.step == .fetch ? .fetchFailed(failure.detail) : .worktreeFailed(failure.detail)) }
            return
        } catch {
            if isCurrent(babysitter), !isCancellation(error) {
                fail(&babysitter, .couldNotStart((error as? GitHubError)?.babysitterMessage ?? error.localizedDescription))
            }
            return
        }
        guard isCurrent(babysitter) else { return }
        open(babysitter, claude: claude)
    }

    /// Only if its worktree is still there. Otherwise it starts over, and
    /// keeps its log.
    private func canContinue(_ babysitter: Babysitter) -> Bool {
        guard babysitter.publishing != nil, babysitter.root.map(FileManager.default.fileExists) == true,
              let directory = directory(of: babysitter)
        else { return false }
        return FileManager.default.fileExists(atPath: directory.worktree.path)
    }

    /// Opens the session in the chosen terminal: the same one if it got to finish a turn.
    private func open(_ babysitter: Babysitter, claude: URL) {
        var babysitter = babysitter
        guard let directory = directory(of: babysitter), let publishing = babysitter.publishing else { return }
        let manager = FileManager.default
        let resumes = babysitter.sessionID != nil && manager.fileExists(atPath: directory.started.path)
        let sessionID = resumes ? babysitter.sessionID! : UUID().uuidString.lowercased()
        let command = BabysitCommand(
            claude: claude, target: babysitter.target, sessionID: sessionID, directory: directory, resumes: resumes,
            pushRemote: publishing.remote, branch: publishing.branch
        )
        do {
            for leftover in [directory.pid, directory.waiting] { try? manager.removeItem(at: leftover) }
            try directory.create()
            try directory.writeCommands(pullRequest: babysitter.target.number, remote: publishing.baseRemote)
            try BabysitCommand.settings(directory: directory, hook: installHook()).write(to: directory.settings, options: .atomic)
            try TerminalScript(
                arguments: [claude.path] + command.arguments, folder: directory.worktree.path,
                environment: BabysitCommand.environment(environment, path: locator.path, directory: directory), base: environment,
                pidFile: directory.pid
            ).write(to: directory.script)
        } catch {
            fail(&babysitter, .couldNotStart("Can't write to \(directory.url.path): \(error.localizedDescription)"))
            return
        }
        babysitter.sessionID = sessionID
        babysitter.process = nil
        let terminal = terminals.current
        babysitter.terminal = terminal
        babysitter.openedAt = now()
        babysitter.status = .starting
        update(babysitter)
        openTerminal(directory.script, terminal)
    }

    private func fail(_ babysitter: inout Babysitter, _ problem: ReviewProblem) {
        babysitter.status = .failed(problem)
        babysitter.process = nil
        checkFailures[babysitter.id] = nil
        update(babysitter)
        showProblem(of: babysitter.id)
    }

    private func update(_ babysitter: Babysitter) {
        babysitters[babysitter.id] = babysitter
        save()
    }

    private func isCurrent(_ babysitter: Babysitter) -> Bool {
        !Task.isCancelled && babysitters[babysitter.id]?.runID == babysitter.runID
    }

    /// Ends the session and deletes everything the babysitter made, in the background.
    private func discard(_ babysitter: Babysitter) {
        let prepare = preparing.removeValue(forKey: babysitter.runID)
        prepare?.cancel()
        lastChecks[babysitter.runID] = nil
        guard let directory = directory(of: babysitter) else { return }
        let workspace = workspace
        let root = babysitter.root.map { URL(fileURLWithPath: $0, isDirectory: true) }
        track {
            await prepare?.value
            // The terminal may not have started it yet, and then it shouldn't.
            try? FileManager.default.removeItem(at: directory.script)
            await (babysitter.process ?? Self.processID(in: directory).flatMap(ProcessIdentity.init(pid:)))?.stop(grace: ReviewsModel.stopGrace)
            await workspace.remove(worktree: directory.worktree, from: root)
            try? FileManager.default.removeItem(at: directory.url)
        }
    }

    /// Nil until the session starts.
    private static func processID(in directory: BabysitDirectory) -> Int32? {
        (try? String(contentsOf: directory.pid, encoding: .utf8))
            .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func track(_ work: @escaping () async -> Void) {
        let id = UUID()
        pending[id] = Task {
            await work()
            pending[id] = nil
        }
    }

    // MARK: - Files

    private func directory(of babysitter: Babysitter) -> BabysitDirectory? {
        root.map { BabysitDirectory(url: $0.appendingPathComponent(babysitter.runID.uuidString.lowercased(), isDirectory: true)) }
    }

    private var file: URL? { root?.appendingPathComponent("babysitters.json") }

    private func load() -> [PullRequest.ID: Babysitter] {
        guard let file, let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Babysitter].self, from: data) else {
            return [:]
        }
        return Dictionary(list.map { babysitter in
            var babysitter = babysitter
            // Sessions go on in their terminal without Nexus, but one that wasn't opened yet can't.
            if babysitter.isRunning, babysitter.openedAt == nil { babysitter.status = .failed(.interrupted) }
            return (babysitter.id, babysitter)
        }) { $1 }
    }

    private func save() {
        guard let root, let file else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(babysitters.values.sorted { $0.id < $1.id }) else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
    }
}

nonisolated extension GitHubError {
    var babysitterMessage: String {
        switch self {
        case .ghNotInstalled: "Nexus can't check GitHub, because the GitHub CLI isn't installed."
        case .notLoggedIn: "Nexus can't check GitHub, because the GitHub CLI isn't signed in. Run gh auth login in Terminal."
        case .ghTimedOut: "Nexus can't check GitHub, because the GitHub CLI didn't answer."
        case let .network(detail): "Nexus can't reach GitHub: \(detail)"
        case let .unavailable(status): "GitHub is having problems (HTTP \(status))."
        case let .api(detail): detail
        }
    }
}
