import AppKit
import Combine

/// Menu item whose action and state (checked / available) come from closures.
@MainActor
final class ActionItem: NSMenuItem {
    private var run: () -> Void = {}
    private var isOn: () -> Bool = { false }
    private var isReady: () -> Bool = { true }

    convenience init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command,
                     on: @escaping () -> Bool = { false }, ready: @escaping () -> Bool = { true }, _ run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = mods
        target = self
        self.run = run; isOn = on; isReady = ready
    }
    @objc private func fire() { run() }
    func refresh() -> Bool { state = isOn() ? .on : .off; return isReady() }
}

extension ActionItem: NSMenuItemValidation {
    func validateMenuItem(_ i: NSMenuItem) -> Bool { refresh() }
}

@MainActor
func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), s = NSMenu(title: title)
    items.forEach(s.addItem)
    i.submenu = s
    return i
}

extension AppDelegate {
    /// The menus of the Windows Task Manager (File, Options, View) in the Mac menu bar.
    func buildMenu() {
        let m = model, bar = NSMenu()
        func sys(_ t: String, _ a: Selector, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        let pages = Page.allCases.filter { $0 != .settings }
        bar.addItem(submenu(NameChoice.current.name, [
            ActionItem(N("About Task Manager", "About %@")) { NSApp.orderFrontStandardAboutPanel(options: [.applicationName: NameChoice.current.name]) },
            .separator(),
            ActionItem(L("Settings…"), key: ",") { m.summary = false; m.page = .settings },
            .separator(),
            sys(N("Hide Task Manager", "Hide %@"), #selector(NSApplication.hide(_:)), "h"),
            sys(L("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            sys(N("Quit Task Manager", "Quit %@"), #selector(NSApplication.terminate(_:)), "q")]))
        bar.addItem(submenu(L("File"), [
            ActionItem(L("Run new task"), key: "n") { m.runDialog = true },
            .separator(),
            ActionItem(L("End task"), key: "\u{8}", ready: { m.selectedProc != nil }) { m.selectedProc.map(m.end) },
            ActionItem(L("Clean RAM"), ready: { !m.cleaning }) { m.cleanMemory() },
            .separator(),
            sys(L("Close Window"), #selector(NSWindow.performClose(_:)), "w")]))
        bar.addItem(submenu(L("Edit"), [
            sys(L("Cut"), #selector(NSText.cut(_:)), "x"), sys(L("Copy"), #selector(NSText.copy(_:)), "c"),
            sys(L("Paste"), #selector(NSText.paste(_:)), "v"), sys(L("Select All"), #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            ActionItem(L("Find"), key: "f") { [weak self] in self?.searchItem.beginSearchInteraction() }]))
        bar.addItem(submenu(L("Options"), [
            ActionItem(L("Always on top"), on: { m.topmost }) { m.topmost.toggle() },
            ActionItem(L("Minimize on use"), on: { m.minimizeOnUse }) { m.minimizeOnUse.toggle() },
            .separator(),
            submenu(L("Set default tab"), pages.map { p in ActionItem(p.title, on: { m.startPage == p }) { m.startPage = p } }),
            submenu(L("App theme"), ThemeChoice.allCases.map { t in ActionItem(t.title, on: { m.theme == t }) { m.theme = t } })]))
        bar.addItem(submenu(L("View"), [
            ActionItem(L("Refresh now"), key: "r") { Task { await m.refresh() } },
            submenu(L("Update speed"), Speed.allCases.map { s in ActionItem(s.title, on: { m.speed == s }) { m.setSpeed(s) } }),
            .separator(),
            ActionItem(L("Group by type"), on: { m.grouped }) { m.grouped.toggle() },
            ActionItem(L("Expand all"), ready: { m.page == .processes }) { m.expanded.formUnion(m.processRows().filter(\.expandable).map(\.id)) },
            ActionItem(L("Collapse all"), ready: { m.page == .processes }) { m.expanded.removeAll() },
            .separator(),
            submenu(L("CPU graph"), [ActionItem(L("Overall utilization"), on: { !m.coreGraphs }) { m.coreGraphs = false },
                                       ActionItem(L("Logical processors"), on: { m.coreGraphs }) { m.coreGraphs = true }]),
            ActionItem(L("Graph summary view"), on: { m.summary }) { m.page = .performance; m.summary.toggle() },
            .separator()]
            + pages.enumerated().map { i, p in ActionItem(p.title, key: "\(i + 1)", on: { m.page == p }) { m.summary = false; m.page = p } }))
        let win = submenu(L("Window"), [
            sys(L("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"), sys(L("Zoom"), #selector(NSWindow.performZoom(_:)), "")])
        bar.addItem(win)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = win.submenu
    }
}

// MARK: - Native toolbar with the search field

extension AppDelegate: NSToolbarDelegate, NSSearchFieldDelegate {
    func buildToolbar() {
        searchItem.searchField.placeholderString = L("Name or PID")
        searchItem.searchField.delegate = self
        searchItem.preferredWidthForSearchField = 260
        let t = NSToolbar(identifier: "Main")
        t.delegate = self
        t.displayMode = .iconOnly
        t.allowsUserCustomization = false
        window.toolbar = t
        window.toolbarStyle = .unified
        searchSync = model.$search.sink { [weak self] s in
            guard let f = self?.searchItem.searchField, f.stringValue != s else { return }
            f.stringValue = s
        }
    }
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, searchItem.itemIdentifier] }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar f: Bool) -> NSToolbarItem? {
        id == searchItem.itemIdentifier ? searchItem : nil
    }
    func controlTextDidChange(_ n: Notification) { model.search = searchItem.searchField.stringValue }
}
