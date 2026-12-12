import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// Renders the Pull requests view's states off-screen, in dark and light
/// mode, to PNGs for a visual review. Skipped unless NEXUS_RENDER_DIR names a
/// folder outside the repo. From apps/macos:
///
///     TEST_RUNNER_NEXUS_RENDER_DIR=/some/folder xcodebuild -project Nexus.xcodeproj \
///         -scheme Nexus -derivedDataPath build test -only-testing:NexusTests/RenderSnapshots
@MainActor
@Suite(.enabled(if: RenderOutput.directory != nil, "Set NEXUS_RENDER_DIR to render the views"))
struct RenderSnapshots {
    static let windowSize = CGSize(width: 1000, height: 700)
    static let scale: CGFloat = 2

    @Test func renderStates() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await renderAll(to: folder)
    }
}

enum RenderOutput {
    /// The folder from NEXUS_RENDER_DIR, unless it's inside the repo.
    nonisolated static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["NEXUS_RENDER_DIR"], !path.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: path).standardizedFileURL
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // NexusTests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // apps
            .deletingLastPathComponent() // repo
            .standardizedFileURL
        guard !(folder.path + "/").hasPrefix(repo.path + "/") else { return nil }
        return folder
    }
}

extension RenderSnapshots {
    private func renderAll(to folder: URL) async throws {
        let states: [(String, [Result<PullRequestLoad, GitHubError>], String?)] = [
            ("loaded", [.success(Fixtures.load)], Fixtures.selectedID),
            ("empty", [.success(PullRequestLoad(sections: PullRequestSections(mine: [], involved: [], reviewRequested: [])))], nil),
            ("gh-missing", [.failure(.ghNotInstalled)], nil),
            ("logged-out", [.failure(.notLoggedIn)], nil),
            ("gh-timed-out", [.failure(.ghTimedOut)], nil),
            ("network-error", [.failure(.network("The Internet connection appears to be offline."))], nil),
            ("api-error", [.failure(.api("GitHub returned HTTP 502: Server Error"))], nil),
            ("refresh-failed", [.success(Fixtures.load), .failure(.network("The request timed out."))], Fixtures.selectedID),
            ("partial-results", [.success(PullRequestLoad(sections: Fixtures.sections, partialErrors: [
                "Resource protected by organization SAML enforcement. You must grant your OAuth token access to this organization.",
            ]))], Fixtures.selectedID),
        ]

        for (name, results, selection) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let model = PullRequestsModel(loader: FakeLoader(results))
                for _ in results { await model.refresh() }
                if let selection { model.selection = selection }
                let png = try await render(AppShell(pullRequests: model), appearance: appearance)
                try png.write(to: folder.appendingPathComponent("\(name)-\(mode).png"))
            }
        }
    }

    private func render(_ view: some View, appearance: NSAppearance.Name) async throws -> Data {
        let frame = CGRect(origin: .zero, size: Self.windowSize)
        let window = NSWindow(
            contentRect: frame.offsetBy(dx: -30000, dy: -30000),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: view)
        host.frame = frame
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        // Let SwiftUI lay out, run onAppear and take focus.
        for _ in 0 ..< 10 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(Self.windowSize.width * Self.scale),
            pixelsHigh: Int(Self.windowSize.height * Self.scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = Self.windowSize
        var png: Data?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
            png = rep.representation(using: .png, properties: [:])
        }
        return try #require(png)
    }
}

private enum Fixtures {
    static let now = Date()

    static func pr(
        _ id: String, _ number: Int, _ title: String, repo: String, author: String, draft: Bool = false,
        review: ReviewStatus, checks: CheckStatus, ago: TimeInterval
    ) -> PullRequest {
        PullRequest(
            id: id,
            number: number,
            title: title,
            url: URL(string: "https://github.com/\(repo)/pull/\(number)")!,
            repository: repo,
            author: author,
            isDraft: draft,
            review: review,
            checks: checks,
            updatedAt: now.addingTimeInterval(-ago)
        )
    }

    static let selectedID = "m2"

    static let sections = PullRequestSections(
        mine: [
            pr("m1", 3, "Add rate limiting to the public search endpoint", repo: "octo-org/api", author: "you",
               review: .approved, checks: .passing, ago: 60 * 12),
            pr("m2", 418, "Refactor the session store so background refresh tokens survive app relaunches, keychain migrations and every supported platform's sandbox rules",
               repo: "acme/platform-api", author: "you", review: .changesRequested, checks: .failing, ago: 60 * 60 * 3),
            pr("m3", 57, "Sketch the settings screen", repo: "octo-org/desktop", author: "you", draft: true,
               review: .none, checks: .none, ago: 60 * 60 * 26),
        ],
        involved: [
            pr("i1", 1204, "Bump swift-format to 602.0 and fix new lint findings", repo: "acme/ios-app", author: "maria-dev",
               review: .reviewRequired, checks: .pending, ago: 60 * 5),
            pr("i2", 88, "Fix flaky checkout test on CI", repo: "acme/web", author: "jlee",
               review: .approved, checks: .passing, ago: 60 * 60 * 30),
        ],
        reviewRequested: []
    )

    static let load = PullRequestLoad(sections: sections)
}
