import Darwin
import Foundation

/// An agent that watches one of the user's pull requests, kept between launches.
nonisolated struct Babysitter: Identifiable, Equatable, Codable, Sendable {
    enum Status: Equatable, Codable, Sendable {
        /// Making the worktree, and waiting for the terminal to start the session.
        case starting
        case watching
        case failed(ReviewProblem)
    }

    /// One for each worktree, so a new one never reuses the folder of one that was stopped.
    let runID: UUID
    /// The pull request's ID.
    let id: String
    var target: ReviewTarget
    var status: Status = .starting
    var log = BabysitLog()
    /// How many events were handed to the agent.
    var eventCount = 0
    /// The top folder of the user's clone.
    var root: String?
    /// Set once the worktree exists.
    var publishing: Publishing?
    var sessionID: String?
    /// When the terminal was asked to open the session.
    var openedAt: Date?
    /// Nil before it was opened, and from before there was a choice: then it's in Terminal.
    var terminal: TerminalApp?
    /// `claude` itself, once it runs.
    var process: ProcessIdentity?

    struct Publishing: Equatable, Codable, Sendable {
        /// A remote of the clone, or a URL.
        let remote: String
        let branch: String
        /// Where pull requests are fetched from.
        let baseRemote: String
    }

    var isRunning: Bool { status == .starting || status == .watching }

    var problem: ReviewProblem? {
        if case let .failed(problem) = status { problem } else { nil }
    }
}

/// A process that was seen running. macOS reuses process IDs, so this also has
/// the start time, and Nexus never signals another program.
nonisolated struct ProcessIdentity: Equatable, Codable, Sendable {
    let pid: Int32
    let startedAt: Double

    /// Nil unless it runs, as this user.
    init?(pid: Int32) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(),
              info.pbi_status != UInt32(SZOMB)
        else { return nil }
        self.pid = pid
        startedAt = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }

    var isRunning: Bool { ProcessIdentity(pid: pid) == self }

    func signal(_ signal: Int32) {
        if isRunning { kill(pid, signal) }
    }

    /// Asks it to quit, and kills it if it hasn't after `grace`.
    func stop(grace: Duration) async {
        signal(SIGTERM)
        let end = ContinuousClock.now + grace
        while isRunning, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(50))
        }
        signal(SIGKILL)
    }
}
