import AppKit
import Combine
import SwiftUI

final class MainWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model()
    var window: MainWindow!
    let searchItem = NSSearchToolbarItem(itemIdentifier: .init("search"))
    var searchSync: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 720),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = NameChoice.current.name
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = NSColor(W.base)
        buildToolbar()
        window.isReleasedWhenClosed = false
        window.delegate = self
        let host = NSHostingView(rootView: RootView().environmentObject(model))
        host.sizingOptions = []
        window.contentView = host
        window.minSize = NSSize(width: 820, height: 520)
        window.center()
        window.setFrameAutosaveName("Main")
        model.window = window
        model.renamed = { [weak self] in self?.window.title = NameChoice.current.name; self?.buildMenu() }
        model.applyWindow()
        buildMenu()
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            nonisolated(unsafe) let ev = e
            return MainActor.assumeIsolated { self?.key(ev) == true } ? nil : e
        }
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.model.menuTracking(open) }
            }
        }
        model.start()
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        if let i = CommandLine.arguments.firstIndex(of: "--capture"), i + 1 < CommandLine.arguments.count { Task { await capture(CommandLine.arguments[i + 1]) } }
    }

    private func key(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if e.keyCode == 48, f.contains(.control) {                          // Ctrl+Tab
            let all = Page.allCases, i = all.firstIndex(of: model.page)!
            model.page = all[(i + (f.contains(.shift) ? all.count - 1 : 1)) % all.count]
            return true
        }
        guard model.notice == nil, !model.runDialog, model.properties == nil, model.cleanResult == nil, !(window.firstResponder is NSText) else { return false }
        if f == .option {                                                   // Alt+N / Alt+E, as in Windows
            if e.keyCode == 45 { model.runDialog = true; return true }
            if e.keyCode == 14 { model.selectedProc.map(model.end); return true }
        }
        guard f.isEmpty else { return false }
        switch e.keyCode {
        case 125: model.moveSelection(1); return true
        case 126: model.moveSelection(-1); return true
        case 124: if let s = model.selection, !model.expanded.contains(s) { model.toggle(s) }; return true
        case 123: if let s = model.selection, model.expanded.contains(s) { model.toggle(s) }; return true
        case 51, 117: if model.page != .startup { model.selectedProc.map(model.end) }; return true
        default: return false
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { model.saveHistory() }

    /// Diagnostics: opens the CPU graph menu, lets several refreshes go by and picks "Logical processors".
    private func testMenu() async -> String {
        final class Probe { var menu: NSMenu?; var open = false; var since = Date(); var seconds = 0.0 }
        let probe = Probe(), nc = NotificationCenter.default, original = model.coreGraphs
        model.page = .performance; model.perf = "cpu"; model.coreGraphs = false
        try? await Task.sleep(for: .seconds(3))
        nonisolated(unsafe) let box = probe
        let tokens = [nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
            nonisolated(unsafe) let m = n.object as? NSMenu
            MainActor.assumeIsolated { box.menu = m; box.open = true; box.since = Date() }
        }, nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { box.open = false; box.seconds = Date().timeIntervalSince(box.since) }
        }]
        let sampleBefore = model.cpu.v
        var redraws = 0
        let watch = model.objectWillChange.sink { if probe.open { redraws += 1 } }
        defer { watch.cancel() }
        var log = ""
        let pick = Task {
            try? await Task.sleep(for: .seconds(1))
            // Keeps the objects (not just their addresses) so that a swap of items is always detected.
            var last: [AnyObject] = [], swaps = 0
            for n in 0..<40 {
                let now: [AnyObject] = (probe.menu?.items ?? []).flatMap { [$0 as AnyObject] + ($0.submenu.map { [$0 as AnyObject] + $0.items } ?? []) }
                if n > 0, probe.open, now.count != last.count || !zip(now, last).allSatisfy({ $0 === $1 }) { swaps += 1 }
                last = now
                try? await Task.sleep(for: .seconds(0.1))
            }
            log += "menu open \(Fmt.n(probe.open ? Date().timeIntervalSince(probe.since) : probe.seconds)) s, items=\(last.count) swaps=\(swaps) redraws=\(redraws)\n"
            let sub = probe.menu?.items.first { $0.title == L("Change graph to") }?.submenu
            sub?.update()
            probe.menu?.cancelTracking()
            if let sub, let i = sub.items.firstIndex(where: { $0.title == L("Logical processors") }) { sub.performActionForItem(at: i) } else { log += "option not found\n" }
        }
        if let e = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 620, y: 400), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            // Through the event loop, like a real click; inside this task, refreshes would be blocked.
            nonisolated(unsafe) let ev = e
            RunLoop.main.perform { MainActor.assumeIsolated { self.window.sendEvent(ev) } }
        }
        await pick.value
        try? await Task.sleep(for: .seconds(1.5))
        log += "logical processors=\(model.coreGraphs) history went on=\(model.cpu.v != sampleBefore)\n"
        tokens.forEach(nc.removeObserver)
        model.coreGraphs = original
        return log
    }

    /// Diagnostics: saves an image of each page and a summary of the collected data.
    private func capture(_ dir: String) async {
        func shot(_ name: String) {
            guard let v = window.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
        }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        window.ignoresMouseEvents = true
        window.setContentSize(NSSize(width: 1060, height: 720))
        model.railOpen = false
        model.page = .processes
        if CommandLine.arguments.contains("--menu-only") {
            try? await testMenu().write(toFile: dir + "/data.txt", atomically: true, encoding: .utf8)
            return NSApp.terminate(nil)
        }
        if CommandLine.arguments.contains("--options-only") {
            // Picks another language and name, as in Settings, and relaunches without the diagnostics.
            model.page = .settings; await wait(1.5); shot("options-before")
            model.appName = .de; await wait(0.5)
            var t = "live title=\(window.title) menu=\(NSApp.mainMenu?.items.first?.submenu?.items.first?.title ?? "") relaunch=\(model.needsRelaunch)\n"
            model.appName = .en; model.language = .en; await wait(0.5); shot("options-after")
            t += "title=\(window.title) relaunch=\(model.needsRelaunch)\n"
            try? t.write(toFile: dir + "/data.txt", atomically: true, encoding: .utf8)
            model.relaunch()
            await wait(5)                                                    // only gets here if the relaunch failed
            t += "still open, notice=\(model.notice?.text ?? "nil")\n"
            try? t.write(toFile: dir + "/data.txt", atomically: true, encoding: .utf8)
            return NSApp.terminate(nil)
        }
        if CommandLine.arguments.contains("--clean-only") {
            await wait(3)
            model.showCleanResult(freed: 3_221_225_472); await wait(1); shot("clean")
            var t = model.cleanResult!.apps.map { "\(model.displayName($0)) \(Fmt.size(model.appMemory()[$0.pid] ?? 0))" }.joined(separator: "\n")
            // Only closes the test app that the test itself opened (pid given on the command line).
            if let i = CommandLine.arguments.firstIndex(of: "--close"), let pid = Int32(CommandLine.arguments[i + 1]),
               let p = model.snap.procs.first(where: { $0.pid == pid }) {
                model.cleanResult = CleanResult(freed: 0, apps: [p]); model.quit(p); await wait(3); shot("closed")
                t += "\nclosed \(p.name): \(!model.isRunning(p))"
            }
            try? t.write(toFile: dir + "/data.txt", atomically: true, encoding: .utf8)
            return NSApp.terminate(nil)
        }
        await wait(12)
        if let r = model.processRows().first(where: \.expandable) { model.expanded.insert(r.id); model.selection = r.id }
        await wait(1); shot("expanded")
        window.appearance = NSAppearance(named: .aqua); await wait(1); shot("light"); model.applyWindow()
        var log = ""
        // Tries the actions on a process created just for that.
        let dummy = Process(); dummy.executableURL = URL(fileURLWithPath: "/bin/sleep"); dummy.arguments = ["300"]
        try? dummy.run()
        await model.refresh(record: false)
        func find() -> ProcInfo? { model.snap.procs.first { $0.pid == dummy.processIdentifier } }
        if let p = find() {
            model.toggleEfficiency(p); await wait(1); shot("efficiency"); log += "efficiency=\(find()?.efficiency ?? false) pri=\(run("/bin/ps", ["-o", "pri=", "-p", "\(p.pid)"]).out)"
            model.end(p); await wait(0.5); shot("confirm"); log += "alive before confirming=\(dummy.isRunning)\n"
            log += "confirmation=\(model.notice?.confirm ?? "nil")\n"
            let act = model.notice?.action; model.notice = nil; act?(); await wait(1)
            log += "ended=\(!dummy.isRunning) signal=\(dummy.isRunning ? 0 : dummy.terminationStatus)\n"
        }
        if let root = model.snap.procs.first(where: { $0.name == "WindowServer" }) { log += "WindowServer mem=\(root.mem) th=\(root.threads ?? -1)\n" }
        if let k = model.snap.procs.first(where: { $0.pid == 0 }) { log += "kernel cpu=\(k.cpu) mem=\(k.mem) th=\(k.threads ?? -1)\n" }
        func dump(_ menu: NSMenu, _ pad: String) { for i in menu.items where !i.isSeparatorItem {
            if let a = i as? ActionItem { i.isEnabled = a.refresh() }
            log += pad + (i.state == .on ? "✓ " : "") + i.title + "\n"; i.submenu.map { dump($0, pad + "    ") } } }
        log += "title=\(window.title) locale=\(Fmt.loc.identifier) localization=\(Bundle.main.preferredLocalizations)\n"
        NSApp.mainMenu.map { dump($0, "") }
        if let app = model.snap.procs.first(where: { $0.pid == getpid() }) { model.end(app); await wait(0.5); shot("confirm-app"); model.notice = nil }
        model.runDialog = true; await wait(0.6); shot("run"); model.runDialog = false
        if let app = model.snap.procs.first(where: { $0.pid == getpid() }) { model.properties = app; await wait(1); shot("properties"); model.properties = nil; model.endTree(app); await wait(0.5); shot("confirm-tree"); model.notice = nil }
        model.showCleanResult(freed: 3_221_225_472); await wait(0.6); shot("clean"); model.cleanResult = nil
        model.railOpen = true; await wait(0.6); shot("rail"); model.railOpen = false
        for p in Page.allCases { model.page = p; await wait(2.5); shot(p.rawValue) }
        model.page = .performance
        for id in ["mem", "gpu"] + model.snap.disks.map(\.id) + model.snap.nets.map(\.id) { model.perf = id; await wait(1.2); shot("perf-" + id) }
        let s = model.snap
        var t = log + "cpu=\(s.cpu) ghz=\(s.ghz ?? -1) threads=\(s.threads) handles=\(s.handles) procs=\(s.procs.count) mem=\(s.mem)\n"
        t += "cpuSum=\(s.procs.reduce(0) { $0 + $1.cpu }) disks=\(s.disks) nets=\(s.nets.map { ($0.id, $0.rx, $0.tx, $0.linkSpeed) }) gpu=\(String(describing: s.gpu))\n"
        for p in s.procs.sorted(by: { $0.cpu > $1.cpu }).prefix(12) { t += "\(p.pid) \(p.name) cpu=\(p.cpu) t=\(p.cpuTime) mem=\(p.mem) net=\(p.net) gpu=\(p.gpu)\n" }
        try? t.write(toFile: dir + "/data.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}

migrateLegacyData()
_ = LanguageChoice.atLaunch
NameChoice.applyAtLaunch()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
