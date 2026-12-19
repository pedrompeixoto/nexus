import AppKit
import Testing
@testable import Nexus

@MainActor
struct CommandPaletteKeyboardTests {
    @Test func queryFieldCommandsMapToPaletteKeys() {
        #expect(PaletteKey(command: #selector(NSResponder.moveUp(_:))) == .up)
        #expect(PaletteKey(command: #selector(NSResponder.moveDown(_:))) == .down)
        #expect(PaletteKey(command: #selector(NSResponder.insertNewline(_:))) == .run)
        #expect(PaletteKey(command: #selector(NSResponder.insertTab(_:))) == .tab)
        #expect(PaletteKey(command: #selector(NSResponder.insertBacktab(_:))) == .backTab)
        #expect(PaletteKey(command: #selector(NSResponder.cancelOperation(_:))) == .close)
        #expect(PaletteKey(command: #selector(NSResponder.moveLeft(_:))) == nil)
        #expect(PaletteKey(command: #selector(NSResponder.deleteBackward(_:))) == nil)
    }

    @Test func colonOpensOnlyWithoutATextFieldOrModifiers() {
        #expect(CommandPaletteTrigger.opens(characters: ":", modifiers: [.shift], textHasFocus: false))
        #expect(CommandPaletteTrigger.opens(characters: ":", modifiers: [], textHasFocus: false))
        #expect(!CommandPaletteTrigger.opens(characters: ":", modifiers: [.shift], textHasFocus: true))
        #expect(!CommandPaletteTrigger.opens(characters: ":", modifiers: [.command, .shift], textHasFocus: false))
        #expect(!CommandPaletteTrigger.opens(characters: ";", modifiers: [], textHasFocus: false))
        #expect(CommandPaletteTrigger.isTextInput(NSTextView()))
        #expect(!CommandPaletteTrigger.isTextInput(NSView()))
        #expect(!CommandPaletteTrigger.isTextInput(nil))
    }

    @Test func colonOpensThePaletteAndEscClosesItInOnePressRestoringFocus() throws {
        let harness = try Harness()
        let list = FocusableView()
        harness.window.contentView?.addSubview(list)
        harness.window.makeFirstResponder(list)

        #expect(harness.controller.handleKeyDown(harness.key(":", keyCode: 41, modifiers: .shift)) == nil)
        #expect(harness.controller.isOpen)
        #expect(harness.window.firstResponder === list)

        try harness.pressEscape()
        #expect(!harness.controller.isOpen)
        #expect(harness.window.firstResponder === list)
    }

    @Test func colonTypesIntoAFocusedTextField() throws {
        let harness = try Harness()
        let field = NSTextField()
        harness.window.contentView?.addSubview(field)
        harness.window.makeFirstResponder(field)

        let event = harness.key(":", keyCode: 41, modifiers: .shift)
        #expect(harness.controller.handleKeyDown(event) === event)
        #expect(!harness.controller.isOpen)
    }

    /// Sends the key through the app, as typing does, so it passes the key
    /// monitor before any view sees it.
    @Test func colonThatOpensThePaletteIsNotTyped() throws {
        let harness = try Harness()
        let list = FocusableView()
        harness.window.contentView?.addSubview(list)
        harness.window.makeFirstResponder(list)

        NSApp.sendEvent(harness.key(":", keyCode: 41, modifiers: .shift))
        let model = try #require(harness.controller.model)
        #expect(model.query.isEmpty)
        #expect(list.typed.isEmpty)
        harness.controller.close()

        // Any other key still reaches the focused view.
        NSApp.sendEvent(harness.key("j", keyCode: 38))
        #expect(!harness.controller.isOpen)
        #expect(list.typed == ["j"])
    }

    @Test func controlPAndNMoveTheSelectionInTheQueryField() throws {
        let harness = try Harness()
        harness.controller.open()
        let model = try #require(harness.controller.model)
        #expect(model.selectedIndex == 0)

        try harness.type(harness.key("\u{0E}", ignoringModifiers: "n", keyCode: 45, modifiers: .control))
        #expect(model.selectedIndex == 1)
        try harness.type(harness.key("\u{0E}", ignoringModifiers: "n", keyCode: 45, modifiers: .control))
        #expect(model.selectedIndex == 2)
        try harness.type(harness.key("\u{10}", ignoringModifiers: "p", keyCode: 35, modifiers: .control))
        #expect(model.selectedIndex == 1)
        try harness.type(harness.key(String(UnicodeScalar(NSUpArrowFunctionKey)!), keyCode: 126, modifiers: [.numericPad, .function]))
        #expect(model.selectedIndex == 0)
        try harness.type(harness.key(String(UnicodeScalar(NSDownArrowFunctionKey)!), keyCode: 125, modifiers: [.numericPad, .function]))
        #expect(model.selectedIndex == 1)
        harness.controller.close()
    }

    @Test func thePaletteNarrowsToFitANarrowWindow() throws {
        #expect(CommandPaletteController.width(forContentWidth: 900) == Size.palette)
        #expect(CommandPaletteController.width(forContentWidth: Size.palette + 2 * Spacing.lg) == Size.palette)
        #expect(CommandPaletteController.width(forContentWidth: 400) == 400 - 2 * Spacing.lg)

        let wide = try Harness()
        wide.controller.open()
        #expect(wide.window.childWindows?.first?.frame.width == Size.palette)
        wide.controller.close()

        let narrow = try Harness(width: 400)
        narrow.controller.open()
        let panel = try #require(narrow.window.childWindows?.first)
        #expect(panel.frame.width == 400 - 2 * Spacing.lg)
        #expect(panel.frame.minX >= narrow.window.frame.minX)
        #expect(panel.frame.maxX <= narrow.window.frame.maxX)
        narrow.controller.close()
    }

    @Test func typingFiltersAndTabShowsTheItemsActions() throws {
        let harness = try Harness()
        harness.controller.open()
        let model = try #require(harness.controller.model)

        for character in "thing" {
            try harness.type(harness.key(String(character), keyCode: 0))
        }
        #expect(model.query == "thing")
        #expect(model.selectedRow?.entry.title == "Thing one")

        try harness.type(harness.key("\t", keyCode: 48))
        #expect(model.actionsTarget?.title == "Thing one")
        #expect(model.rows.map(\.entry.title) == ["Copy Name"])
        harness.controller.close()
    }

    @Test func theListFitsItsRowsAndShowsTheSelectedOne() async throws {
        let harness = try Harness(extraItems: 200)
        harness.controller.open()
        let model = try #require(harness.controller.model)
        let panel = try #require(harness.window.childWindows?.first)
        func list() throws -> NSScrollView { try #require(panel.contentView?.firstDescendant(NSScrollView.self)) }
        func contentHeight() throws -> CGFloat { try #require(list().documentView).frame.height }

        model.query = "thing one"
        try await waitUntil("one row fits") { try list().frame.height < 3 * Size.row && list().frame.height == contentHeight() }
        #expect(model.rows.count == 1)
        let short = try list().frame.height
        #expect(short > Size.row)

        model.query = "extra"
        let tallest = CommandPaletteController.maxResultsHeight(in: harness.window)
        try await waitUntil("many rows fill the list") { try abs(list().frame.height - tallest) < 1 }
        #expect(model.rows.count > 20)

        while model.selectedIndex < model.rows.count - 1 { _ = model.handle(.down) }
        try await waitUntil("the last row shows") { try list().documentVisibleRect.maxY >= contentHeight() - Size.row / 2 }
        while model.selectedIndex > 0 { _ = model.handle(.up) }
        try await waitUntil("the first row shows") { try list().documentVisibleRect.minY < Size.row }

        model.query = "thing one"
        try await waitUntil("the list shrinks again") { try list().frame.height == short }
        harness.controller.close()
    }

    @Test func returnRunsTheSelectedRowClosesAndRemembersTheItem() throws {
        let harness = try Harness()
        harness.controller.open()
        for character in "thing" {
            try harness.type(harness.key(String(character), keyCode: 0))
        }
        try harness.type(harness.key("\r", keyCode: 36))
        #expect(harness.log.entries == ["open one"])
        #expect(!harness.controller.isOpen)
        #expect(harness.controller.registry.recents.ids == ["thing/one"])
    }

    @Test func escClosesFromTheItemActionsInOnePress() throws {
        let harness = try Harness()
        harness.controller.open()
        for character in "thing" {
            try harness.type(harness.key(String(character), keyCode: 0))
        }
        try harness.type(harness.key("\t", keyCode: 48))
        try harness.pressEscape()
        #expect(!harness.controller.isOpen)
    }
}

@MainActor
private struct Harness {
    let window: NSWindow
    let controller: CommandPaletteController
    let log = Log()

    init(width: CGFloat = 900, extraItems: Int = 0) throws {
        window = NSWindow(
            contentRect: CGRect(x: -30000, y: -30000, width: width, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // On screen first, as in the app. Otherwise opening the palette also shows
        // this window, which takes the focus back when the tests are the active app.
        window.makeKeyAndOrderFront(nil)
        let registry = PaletteRegistry(recents: RecentItems(store: MemoryStore()))
        let log = log
        registry.register(.init(id: "things", screen: .pullRequests, items: {
            [
                .item("thing/one", group: "Things", title: "Thing one", systemImage: "circle", actions: [
                    .action("thing/one/copy", title: "Copy Name", systemImage: "doc.on.doc", shortcut: "⇧⌘C") { log.add("copy one") },
                ]) { log.add("open one") },
            ] + (0 ..< extraItems).map { .item("extra/\($0)", group: "Extras", title: "Extra \($0)", systemImage: "circle") {} }
        }, actions: {
            ["A", "B", "C"].map { name in .action("action/\(name)", title: "Action \(name)", systemImage: "circle") { log.add(name) } }
        }))
        controller = CommandPaletteController(registry: registry)
        controller.currentScreen = { .pullRequests }
        controller.attach(to: window)
    }

    func key(_ characters: String, ignoringModifiers: String? = nil, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: ignoringModifiers ?? characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    /// Sends the key through the query field's own key bindings, as typing does.
    func type(_ event: NSEvent) throws {
        let panel = try #require(window.childWindows?.first)
        let editor = try #require(panel.firstResponder as? NSTextView)
        editor.interpretKeyEvents([event])
    }

    func pressEscape() throws {
        try type(key("\u{1B}", keyCode: 53))
    }
}

@MainActor
private func waitUntil(_ what: Comment, _ condition: () throws -> Bool) async throws {
    for _ in 0 ..< 400 where try !condition() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(try condition(), what)
}

private extension NSView {
    func firstDescendant<View: NSView>(_: View.Type) -> View? {
        for view in subviews {
            if let found = view as? View ?? view.firstDescendant(View.self) { return found }
        }
        return nil
    }
}

private final class FocusableView: NSView {
    private(set) var typed: [String] = []
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { typed.append(event.characters ?? "") }
}
