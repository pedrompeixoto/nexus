import Foundation

/// One thing a local review found, with the reply the user can post about it.
nonisolated struct ReviewFinding: Identifiable, Equatable, Codable, Sendable {
    enum Severity: String, Codable, Sendable {
        case important, minor
    }

    enum Status: Equatable, Codable, Sendable {
        case draft
        case skipped
        case posting
        case posted(URL)
    }

    let id: UUID
    /// Relative to the repository.
    var file: String?
    var line: Int?
    var severity: Severity
    var problem: String
    /// As the user edited it. Once it's posted, exactly what was sent.
    var reply: String
    var status = Status.draft
    /// Why the last post failed.
    var postError: String?
    /// The user chose the pull request itself, after its line or file didn't work.
    var commentsOnPullRequest = false

    init(id: UUID = UUID(), file: String? = nil, line: Int? = nil, severity: Severity = .important, problem: String, reply: String) {
        self.id = id
        self.file = file
        self.line = line.flatMap { $0 > 0 ? $0 : nil }
        self.severity = severity
        self.problem = problem
        self.reply = reply
    }

    var location: String? { file.map { file in line.map { "\(file):\($0)" } ?? file } }
    var canPost: Bool { status == .draft && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

// MARK: - Reading the agent's answer

nonisolated extension ReviewFinding {
    /// From `claude -p --output-format json --json-schema`. Nil if it isn't that.
    static func drafts(from output: Data, worktree: String) -> [ReviewFinding]? {
        struct Output: Decodable {
            struct Answer: Decodable { let findings: [Finding] }
            struct Finding: Decodable {
                let file: String?
                let line: Int?
                let severity: Severity
                let problem: String
                let reply: String
            }

            let answer: Answer?

            enum CodingKeys: String, CodingKey { case answer = "structured_output" }
        }
        guard let answer = try? JSONDecoder().decode(Output.self, from: output).answer else { return nil }
        return answer.findings.map {
            ReviewFinding(
                file: relative($0.file, to: worktree), line: $0.line, severity: $0.severity, problem: $0.problem, reply: $0.reply
            )
        }
    }

    /// Whether the agent that drafts the replies says that the review isn't done.
    static func isReviewUnfinished(in output: Data) -> Bool {
        struct Output: Decodable {
            struct Answer: Decodable { let complete: Bool? }
            let answer: Answer?

            enum CodingKeys: String, CodingKey { case answer = "structured_output" }
        }
        return (try? JSONDecoder().decode(Output.self, from: output))?.answer?.complete == false
    }

    /// From the review itself, when there are no drafts: the list that
    /// `/code-review` ends with, or else one draft with the whole text.
    static func drafts(fromReview text: String, worktree: String) -> [ReviewFinding] {
        struct Listed: Decodable {
            let file: String?
            let line: Int?
            let summary: String
            let failureScenario: String?
            let severity: String?

            enum CodingKeys: String, CodingKey {
                case file, line, summary, severity
                case failureScenario = "failure_scenario"
            }
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end,
           let listed = try? JSONDecoder().decode([Listed].self, from: Data(text[start ... end].utf8)) {
            return listed.map {
                ReviewFinding(
                    file: relative($0.file, to: worktree), line: $0.line, severity: $0.severity == "nit" ? .minor : .important,
                    problem: $0.summary, reply: [$0.summary, $0.failureScenario].compactMap { $0 }.joined(separator: "\n\n")
                )
            }
        }
        return text.isEmpty ? [] : [ReviewFinding(problem: "The whole review, because Nexus couldn't split it into findings.", reply: text)]
    }

    private static func relative(_ file: String?, to worktree: String) -> String? {
        guard var file, !file.isEmpty else { return nil }
        if file.hasPrefix(worktree + "/") { file.removeFirst(worktree.count + 1) }
        if file.hasPrefix("./") { file.removeFirst(2) }
        return file
    }
}
