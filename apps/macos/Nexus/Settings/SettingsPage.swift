import AppKit
import SwiftUI

/// Settings on one page: as tall as its sections, up to what fits on the
/// screen, and then it scrolls.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    @State private var maxHeight: CGFloat = NSScreen.main?.visibleFrame.height ?? .infinity

    var body: some View {
        HeightCap(maxHeight: maxHeight) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        content
                    }
                    .padding(Spacing.xxl)
                    // Not a fixed width: a scroll bar that's always shown takes some of it.
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .environment(\.revealSetting, RevealSettingAction { proxy.scrollTo($0, anchor: .bottom) })
            }
        }
        .frame(width: Size.settings)
        .background(Color.background)
        .background(WindowFitter(maxHeight: $maxHeight))
    }
}

/// Scrolls the settings page to the view with this ID.
struct RevealSettingAction {
    var action: (String) -> Void = { _ in }

    func callAsFunction(_ id: String) { action(id) }
}

extension EnvironmentValues {
    @Entry var revealSetting = RevealSettingAction()
}

/// Always takes its content's ideal height, up to a maximum, so a window that
/// sizes to its content never squashes it.
nonisolated struct HeightCap: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Reports how tall the window's content can be, and moves the window up when
/// growing pushes it past the bottom of the screen.
private struct WindowFitter: NSViewRepresentable {
    @Binding var maxHeight: CGFloat

    func makeNSView(context _: Context) -> FitterView {
        FitterView { if maxHeight != $0 { maxHeight = $0 } }
    }

    func updateNSView(_: FitterView, context _: Context) {}

    final class FitterView: NSView {
        private let report: (CGFloat) -> Void

        init(report: @escaping (CGFloat) -> Void) {
            self.report = report
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("Not used from a nib") }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(windowChanged), name: name, object: newWindow)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Not while SwiftUI is still adding this view.
            Task { fit() }
        }

        @objc private func windowChanged(_: Notification) { fit() }

        private func fit() {
            guard let window, let screen = window.screen else { return }
            let titleBar = window.frame.height - window.contentLayoutRect.height
            report(screen.visibleFrame.height - titleBar)
            let origin = SettingsWindow.origin(of: window.frame, in: screen.visibleFrame)
            if origin != window.frame.origin { window.setFrameOrigin(origin) }
        }
    }
}

enum SettingsWindow {
    /// Where to move a window so its bottom edge is on the screen. Its top
    /// edge, with the title bar, wins when both don't fit.
    static func origin(of window: CGRect, in visible: CGRect) -> CGPoint {
        guard window.minY < visible.minY else { return window.origin }
        return CGPoint(x: window.minX, y: min(visible.minY, visible.maxY - window.height))
    }
}
