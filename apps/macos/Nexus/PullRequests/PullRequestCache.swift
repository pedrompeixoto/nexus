import Foundation

/// The list as it was last loaded, to show at once on the next launch, even
/// offline. It never holds the token.
nonisolated struct PullRequestSnapshot: Equatable, Codable, Sendable {
    /// Each section's first page is enough to fill the window, and a refresh
    /// loads as far down as the list it replaces.
    static let rowLimit = GitHubPullRequestSearch.pageSize

    var savedAt: Date
    var lists: [PullRequestSection: PullRequestList]
    var statuses: [PullRequest.ID: PullRequestStatus]

    init(savedAt: Date, lists: [PullRequestSection: PullRequestList], statuses: [PullRequest.ID: PullRequestStatus]) {
        self.savedAt = savedAt
        self.lists = lists.mapValues { $0.prefix(Self.rowLimit) }
        let ids = Set(self.lists.values.flatMap { $0.rows.map(\.id) })
        self.statuses = statuses.filter { ids.contains($0.key) }
    }
}

nonisolated protocol PullRequestStoring: Sendable {
    func load(for login: String) -> PullRequestSnapshot?
    func save(_ snapshot: PullRequestSnapshot, for login: String)
}

/// One file per account, so another account's pull requests never show.
nonisolated struct PullRequestCache: PullRequestStoring {
    /// Goes up when the file's format changes, so an old file is ignored.
    static let format = 1

    var folder: URL = Self.defaultFolder

    static var defaultFolder: URL {
        let app = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "Nexus"
        return URL.applicationSupportDirectory
            .appendingPathComponent(app, isDirectory: true)
            .appendingPathComponent("PullRequests", isDirectory: true)
    }

    func file(for login: String) -> URL {
        // Logins are letters, digits and hyphens, but don't trust that for a path.
        let name = login.lowercased().unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? String($0) : "_" }
            .joined()
        return folder.appendingPathComponent("\(name).json")
    }

    func load(for login: String) -> PullRequestSnapshot? {
        guard let data = try? Data(contentsOf: file(for: login)),
              let saved = try? JSONDecoder().decode(SavedFile.self, from: data),
              saved.format == Self.format, saved.login == login.lowercased()
        else { return nil }
        return saved.snapshot
    }

    func save(_ snapshot: PullRequestSnapshot, for login: String) {
        guard let data = try? JSONEncoder().encode(SavedFile(format: Self.format, login: login.lowercased(), snapshot: snapshot)) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(for: login), options: [.atomic])
    }

    private struct SavedFile: Codable {
        let format: Int
        let login: String
        let snapshot: PullRequestSnapshot
    }
}
