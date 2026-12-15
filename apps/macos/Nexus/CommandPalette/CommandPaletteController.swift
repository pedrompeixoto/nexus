import AppKit
import SwiftUI

enum CommandPaletteTrigger {
    static func opens(characters: String?, modifiers: NSEvent.ModifierFlags, textHasFocus: Bool) -> Bool {
        characters == ":" && modifiers.isDisjoint(with: [.command, .control, .option]) && !textHasFocus
    }

    static func isTextInput(_ responder: NSResponder?) -> Bool {
        responder is NSText
    }
}

/// Shows the palette in a child panel of its window. The window keeps its
/// first responder while the panel is key, so closing the panel puts focus
/// back where it was, and the window server draws the panel's shadow.
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private static let all = NSHashTable<CommandPaletteController>.weakObjects()

    let registry: PaletteRegistry
    var currentScreen: () -> SidebarItem? = { nil }
    var navigate: (SidebarItem) -> Void = { _ in }

    private(set) weak var window: NSWindow?
    private(set) var model: CommandPaletteModel?
    private var panel: PalettePanel?
    private var keyMonitor: Any?

    init(registry: PaletteRegistry) {
        self.registry = registry
        super.init()
        Self.all.add(self)
    }

    var isOpen: Bool { panel != nil }

    /// ⌘K comes from the menu, which belongs to no window, so it opens the
    /// palette of the frontmost Nexus window, even from the Settings window.
    static func toggleInFrontWindow() {
        let attached = all.allObjects.filter { $0.window != nil }
        if let open = attached.first(where: \.isOpen) {
            open.close()
            return
        }
        let order = NSApp.orderedWindows
        let rank = { (controller: CommandPaletteController) in
            controller.window.flatMap { order.firstIndex(of: $0) } ?? .max
        }
        guard let target = attached.first(where: { $0.window?.isKeyWindow == true }) ?? attached.min(by: { rank($0) < rank($1) })
        else { return }
        target.window?.makeKeyAndOrderFront(nil)
        target.open()
    }

    func attach(to window: NSWindow?) {
        guard window !== self.window else { return }
        close(restoringFocus: false)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        self.window = window
        guard window != nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // nil swallows the key, so it isn't also typed into the palette.
            return handleKeyDown(event)
        }
    }

    func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, !isOpen,
              CommandPaletteTrigger.opens(
                  characters: event.characters,
                  modifiers: event.modifierFlags,
                  textHasFocus: CommandPaletteTrigger.isTextInput(window.firstResponder)
              )
        else { return event }
        open()
        return nil
    }

    func open() {
        guard let window, panel == nil else { return }
        let model = CommandPaletteModel(catalog: registry.catalog(currentScreen: currentScreen(), navigate: navigate))
        let panel = PalettePanel()
        panel.delegate = self
        panel.appearance = window.effectiveAppearance
        let host = NSHostingView(rootView: CommandPaletteView(
            model: model,
            width: Self.width(in: window),
            maxResultsHeight: Self.maxResultsHeight(in: window),
            onKey: { [weak self] in self?.handle($0) },
            onRun: { [weak self] row in self?.run(row) }
        )
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] in self?.place(size: $0) })
        host.sizingOptions = []
        panel.contentView = host
        self.model = model
        self.panel = panel
        place(size: host.fittingSize)
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(Self.queryField(in: host))
    }

    func close(restoringFocus: Bool = true) {
        guard let panel else { return }
        self.panel = nil
        model = nil
        panel.delegate = nil
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
        if restoringFocus {
            window?.makeKeyAndOrderFront(nil)
        }
    }

    func handle(_ key: PaletteKey) {
        guard let model else { return }
        switch model.handle(key) {
        case .handled: break
        case .close: close()
        case let .run(run): perform(run)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        close(restoringFocus: false)
    }

    static func frame(for size: CGSize, in window: NSWindow) -> NSRect {
        let top = window.frame.minY + window.contentLayoutRect.maxY - Spacing.xxl
        return NSRect(x: window.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }

    static func width(in window: NSWindow) -> CGFloat {
        width(forContentWidth: window.contentLayoutRect.width)
    }

    static func width(forContentWidth contentWidth: CGFloat) -> CGFloat {
        max(min(Size.palette, contentWidth - 2 * Spacing.lg), 0)
    }

    static func maxResultsHeight(in window: NSWindow) -> CGFloat {
        window.contentLayoutRect.height / 2
    }

    private static func queryField(in view: NSView) -> PaletteTextField? {
        if let field = view as? PaletteTextField { return field }
        return view.subviews.lazy.compactMap(queryField(in:)).first
    }

    private func run(_ row: PaletteRow) {
        guard let model, case let .run(run) = model.run(row) else { return }
        perform(run)
    }

    private func perform(_ run: PaletteRun) {
        close()
        if let id = run.recentID {
            registry.recents.add(id)
        }
        run.perform()
    }

    private func place(size: CGSize) {
        guard let window, let panel, size.width > 0, size.height > 0 else { return }
        panel.setFrame(Self.frame(for: size, in: window), display: true)
        panel.invalidateShadow()
    }
}

private final class PalettePanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        setAccessibilitySubrole(.dialog)
        setAccessibilityLabel("Command palette")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

extension View {
    func commandPalette(_ registry: PaletteRegistry, selection: Binding<SidebarItem?>) -> some View {
        environment(\.paletteRegistry, registry)
            .background(CommandPaletteHost(registry: registry, selection: selection))
    }
}

private struct CommandPaletteHost: NSViewRepresentable {
    let registry: PaletteRegistry
    let selection: Binding<SidebarItem?>

    func makeCoordinator() -> CommandPaletteController {
        CommandPaletteController(registry: registry)
    }

    func makeNSView(context: Context) -> HostView {
        let view = HostView()
        view.controller = context.coordinator
        return view
    }

    func updateNSView(_ view: HostView, context: Context) {
        let selection = selection
        context.coordinator.currentScreen = { selection.wrappedValue }
        context.coordinator.navigate = { selection.wrappedValue = $0 }
    }

    final class HostView: NSView {
        var controller: CommandPaletteController?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            controller?.attach(to: window)
        }
    }
}
