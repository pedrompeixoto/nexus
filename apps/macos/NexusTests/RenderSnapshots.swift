import AppKit
import SwiftUI
import Testing
@testable import Nexus

/// xcodebuild passes `TEST_RUNNER_NEXUS_RENDER_DIR` to the tests as
/// `NEXUS_RENDER_DIR`. The command is in apps/macos/README.md.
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

    @Test func renderSettings() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, NotificationPermission, GitHubError?)] = [
            ("allowed", .allowed, nil),
            ("denied", .denied, nil),
            ("not-asked", .notDetermined, nil),
            ("banners-off", .bannersOff, nil),
            ("github-error", .allowed, .notLoggedIn),
        ]
        for (name, permission, error) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let settings = AlertSettings(store: MemoryStore())
                let notifier = Notifier(settings: settings, center: FakeBannerCenter(permission), speaker: FakeSpeaker(), beep: {})
                await notifier.refreshPermission()
                let watcher = CommentWatcher(
                    notifier: notifier,
                    tokenProvider: CountingTokenProvider(failure: error),
                    client: GitHubClient(transport: FakeTransport(json: "[]"))
                )
                await watcher.check()
                // The render window has a full-size content view; a Settings window's title bar sits above its content.
                let view = SettingsView(alertSettings: settings, notifier: notifier, commentWatcher: watcher).ignoresSafeArea()
                let png = try await render(view, appearance: appearance, size: nil)
                try png.write(to: folder.appendingPathComponent("settings-\(name)-\(mode).png"))
            }
        }
    }
}

extension RenderSnapshots {
    @Test func renderCommandPalette() async throws {
        let folder = try #require(RenderOutput.directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let states: [(String, (CommandPaletteModel) -> Void)] = [
            ("empty", { _ in }),
            ("typing", { $0.query = "ref" }),
            ("no-results", { $0.query = "kubernetes" }),
            ("item-actions", { model in
                model.query = "418"
                _ = model.handle(.tab)
            }),
        ]
        for (name, apply) in states {
            for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let pullRequests = PullRequestsModel(loader: FakeLoader([.success(Fixtures.load)]))
                await pullRequests.refresh()
                pullRequests.selection = Fixtures.selectedID
                let recents = RecentItems(store: MemoryStore())
                recents.add("pull-request/i1")
                recents.add("pull-request/m2")
                let registry = PaletteRegistry(recents: recents)
                let png = try await render(AppShell(pullRequests: pullRequests, palette: registry), appearance: appearance) { window in
                    let model = CommandPaletteModel(catalog: registry.catalog(currentScreen: .pullRequests, navigate: { _ in }))
                    apply(model)
                    let palette = NSHostingView(rootView: CommandPaletteView(
                        model: model,
                        width: CommandPaletteController.width(in: window),
                        maxResultsHeight: CommandPaletteController.maxResultsHeight(in: window),
                        onKey: { _ in },
                        onRun: { _ in }
                    ).fixedSize())
                    return palette
                }
                try png.write(to: folder.appendingPathComponent("palette-\(name)-\(mode).png"))
            }
        }
    }
}

enum RenderOutput {
    nonisolated static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["NEXUS_RENDER_DIR"], !path.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: path).standardizedFileURL
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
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

    /// The command palette's panel gets its shadow from the window server, so
    /// an overlay is drawn without it.
    private func render(
        _ view: some View,
        appearance: NSAppearance.Name,
        size: CGSize? = windowSize,
        overlay: ((NSWindow) -> NSView)? = nil
    ) async throws -> Data {
        let probe = NSHostingView(rootView: view)
        let size = size ?? probe.fittingSize
        let frame = CGRect(origin: .zero, size: size)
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

        for _ in 0 ..< 10 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        var overlaid: (view: NSView, rect: CGRect)?
        if let overlay {
            let view = overlay(window)
            host.addSubview(view)
            for _ in 0 ..< 10 {
                let rect = CommandPaletteController.frame(for: view.fittingSize, in: window)
                    .offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
                view.frame = host.convert(rect, from: nil)
                overlaid = (view, rect)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
        }

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * Self.scale),
            pixelsHigh: Int(size.height * Self.scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = size
        var png: Data?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
            // Subviews of a hosting view aren't in its cached display, so the
            // overlay is drawn on top separately.
            if let (view, rect) = overlaid, let layer = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: layer)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                layer.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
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
