import Foundation
import Testing
@testable import Nexus

struct PullRequestCacheTests {
    private func withCache(_ body: (PullRequestCache) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(PullRequestCache(folder: folder))
    }

    @MainActor private var snapshot: PullRequestSnapshot {
        PullRequestSnapshot(
            savedAt: Date(timeIntervalSince1970: 500),
            lists: [
                .mine: PullRequestList(PullRequestPage(pullRequests: makePullRequests("m", 2), matchCount: 2)),
                .involved: PullRequestList(PullRequestPage(pullRequests: [], matchCount: 0)),
            ],
            statuses: ["m0": PullRequestStatus(review: .approved, checks: .none)]
        )
    }

    @MainActor @Test func savesOneListPerAccount() throws {
        try withCache { cache in
            #expect(cache.load(for: "octocat") == nil)
            cache.save(snapshot, for: "octocat")
            #expect(cache.load(for: "octocat") == snapshot)
            #expect(cache.load(for: "OctoCat") == snapshot)
            #expect(cache.load(for: "hubot") == nil)
        }
    }

    @MainActor @Test func ignoresAFileItCantRead() throws {
        try withCache { cache in
            cache.save(snapshot, for: "octocat")
            let file = cache.file(for: "octocat")
            let saved = try String(contentsOf: file, encoding: .utf8)
            for broken in ["not json", saved.replacingOccurrences(of: "\"format\":1", with: "\"format\":0"), saved.replacingOccurrences(of: "octocat", with: "hubot")] {
                #expect(broken != saved)
                try Data(broken.utf8).write(to: file)
                #expect(cache.load(for: "octocat") == nil)
            }
        }
    }

    @Test func aLoginCantLeaveTheFolder() {
        let cache = PullRequestCache(folder: URL(fileURLWithPath: "/tmp/cache", isDirectory: true))
        #expect(cache.file(for: "../../etc/x").path == "/tmp/cache/______etc_x.json")
    }
}
