import SwiftUI

struct RootView: View {
    @EnvironmentObject var m: Model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !m.summary { rail }
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(W.layer)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: m.summary ? 0 : 8))
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: m.summary ? 0 : 8).stroke(W.line))
            }
        }
        .background(W.base).foregroundStyle(W.text).ignoresSafeArea()
        .overlay { dialogs.ignoresSafeArea() }
    }

    private var rail: some View {
        VStack(spacing: 4) {
            RailItem(symbol: "line.3.horizontal", title: "", selected: false, open: m.railOpen, help: L("Navigation")) { m.railOpen.toggle() }
            ForEach(Page.allCases.filter { $0 != .settings }) { item($0) }
            Spacer()
            item(.settings).padding(.bottom, 6)
        }
        .padding(.horizontal, 4).frame(width: m.railOpen ? 256 : 48)
    }

    private func item(_ p: Page) -> some View {
        RailItem(symbol: p.symbol, title: p.title, selected: m.page == p, open: m.railOpen, help: p.title) { m.page = p }
    }

    @ViewBuilder private var page: some View {
        switch m.page {
        case .processes: TreePage(users: false)
        case .performance: PerformancePage()
        case .history: HistoryPage()
        case .startup: StartupPage()
        case .users: TreePage(users: true)
        case .details: DetailsPage()
        case .services: ServicesPage()
        case .settings: SettingsPage()
        }
    }

    @ViewBuilder private var dialogs: some View {
        if let n = m.notice {
            Dialog(title: n.title) {
                Text(n.text).font(W.font(13)).fixedSize(horizontal: false, vertical: true)
            } buttons: {
                if let c = n.confirm {
                    WinButton(c) { m.notice = nil; n.action?() }
                    WinButton(L("Cancel"), accent: true) { m.notice = nil }.keyboardShortcut(.cancelAction)
                } else { WinButton("OK", accent: true) { m.notice = nil }.keyboardShortcut(.defaultAction) }
            }
        } else if let r = m.cleanResult { CleanDialog(result: r) }
        else if m.runDialog { RunDialog() }
        else if let p = m.properties { PropertiesDialog(p: p) }
    }
}

private struct RailItem: View {
    let symbol: String, title: String, selected: Bool, open: Bool, help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 40)
                if open { Text(title).font(W.font(13)).lineLimit(1); Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 4).fill(selected ? W.sel : hover ? W.hover : .clear))
            .overlay(alignment: .leading) { if selected { Capsule().fill(W.accent).frame(width: 3, height: 16) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(open ? "" : help).accessibilityLabel(help)
    }
}

struct WinButton: View {
    let title: String, accent: Bool, action: () -> Void
    init(_ t: String, accent: Bool = false, action: @escaping () -> Void) { title = t; self.accent = accent; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(W.font(13)).frame(maxWidth: .infinity).frame(height: 32)
                .foregroundStyle(accent ? W.onAccent : W.text)
                .background(RoundedRectangle(cornerRadius: 4).fill(accent ? W.accent : W.card))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(W.line))
        }.buttonStyle(.plain)
    }
}

struct Dialog<C: View, B: View>: View {
    let title: String
    @ViewBuilder let content: C
    @ViewBuilder let buttons: B
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture {}
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(title).font(W.font(18, .semibold)).fixedSize(horizontal: false, vertical: true)
                    content
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { buttons }.padding(20).background(W.base)
            }
            .frame(width: 460).background(W.card)
            .clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(W.line))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        }
    }
}

private struct CleanDialog: View {
    @EnvironmentObject var m: Model
    let result: CleanResult
    @State private var asking: Int32?
    @State private var closing: Set<Int32> = []

    var body: some View {
        let mem = m.appMemory()
        Dialog(title: result.freed > 0 ? L("%@ of cache cleaned", Fmt.size(result.freed)) : L("There was no cache to clean")) {
            Text(L("Cleaning only empties the file cache. The memory that apps are using does not go down: to free it, you need to close them."))
                .font(W.font(13)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 24) {
                stat(L("In use"), Fmt.gb(m.snap.mem.used)); stat(L("Cached"), Fmt.gb(m.snap.mem.cached)); stat(L("Free"), Fmt.gb(m.snap.mem.free))
            }
            if !result.apps.isEmpty {
                Text(L("Apps using the most memory")).font(W.font(13, .semibold)).padding(.top, 4)
                VStack(spacing: 0) { ForEach(result.apps) { row($0, mem[$0.pid] ?? 0) } }
            }
        } buttons: { WinButton("OK", accent: true) { m.cleanResult = nil }.keyboardShortcut(.defaultAction) }
    }

    private func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(W.font(11)).foregroundStyle(W.dim)
            Text(v).font(W.font(18)).monospacedDigit()
        }
    }

    private func row(_ p: ProcInfo, _ bytes: UInt64) -> some View {
        let alive = m.isRunning(p)
        return HStack(spacing: 8) {
            ProcIcon(image: m.icon(p))
            Text(asking == p.pid && alive ? L("Close %@?", m.displayName(p)) : m.displayName(p)).font(W.font(13)).lineLimit(1)
            Spacer(minLength: 8)
            if !alive {
                Text(L("Closed")).font(W.font(12)).foregroundStyle(W.dim)
            } else if asking == p.pid {
                small(L("Yes, close")) { asking = nil; closing.insert(p.pid); m.quit(p) }
                small(L("No")) { asking = nil }
            } else {
                Text(Fmt.size(bytes)).font(W.font(12)).monospacedDigit().foregroundStyle(W.dim)
                small(closing.contains(p.pid) ? L("Closing…") : L("Close")) { asking = p.pid }
            }
        }
        .frame(height: 36)
        .overlay(alignment: .bottom) { Rectangle().fill(W.line).frame(height: 1) }
    }

    private func small(_ t: String, _ a: @escaping () -> Void) -> some View { WinButton(t, action: a).frame(width: 92).scaleEffect(0.85, anchor: .trailing) }
}

private struct RunDialog: View {
    @EnvironmentObject var m: Model
    @State private var text = ""
    @FocusState private var focus: Bool
    private func go() { m.runDialog = false; m.open(text) }
    var body: some View {
        Dialog(title: L("Create new task")) {
            Text(L("Type the name of an app, folder, document or Internet resource, and macOS will open it for you.")).font(W.font(13)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(L("Open:")).font(W.font(13))
                TextField("", text: $text).textFieldStyle(.roundedBorder).focused($focus).onSubmit(go)
            }
        } buttons: {
            WinButton("OK", accent: true, action: go).disabled(text.isEmpty).opacity(text.isEmpty ? 0.5 : 1)
            WinButton(L("Cancel")) { m.runDialog = false }.keyboardShortcut(.cancelAction)
            WinButton(L("Browse…")) {
                let p = NSOpenPanel()
                p.canChooseDirectories = true
                p.directoryURL = URL(fileURLWithPath: "/Applications")
                if p.runModal() == .OK, let u = p.url { text = u.path }
            }
        }
        .onAppear { focus = true }
    }
}

private struct PropertiesDialog: View {
    @EnvironmentObject var m: Model
    let p: ProcInfo
    @State private var publisher = "…"
    private var appPath: String { p.path.range(of: ".app/").map { String(p.path[..<$0.lowerBound]) + ".app" } ?? p.path }
    var body: some View {
        let b = Bundle(path: appPath)
        let size = (try? FileManager.default.attributesOfItem(atPath: p.path)[.size] as? NSNumber)?.uint64Value
        Dialog(title: L("Properties of %@", m.displayName(p))) {
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                line("PID", "\(p.pid)")
                line(L("Location"), p.path.isEmpty ? "—" : p.path)
                line(L("Publisher"), publisher.isEmpty ? L("Not signed") : publisher)
                line(L("Version"), b?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                line(L("Size"), size.map { Fmt.mb(Double($0), 2) } ?? "—")
                line(L("User"), p.user)
                line(L("Started"), Date(timeIntervalSince1970: Double(p.start) / 1e6).formatted(.dateTime.day().month().year().hour().minute().locale(Fmt.loc)))
            }.font(W.font(12))
        } buttons: { WinButton("OK", accent: true) { m.properties = nil }.keyboardShortcut(.defaultAction) }
        .task { publisher = p.path.isEmpty ? "" : await m.launchd.publisher(p.path) }
    }
    private func line(_ k: String, _ v: String) -> some View {
        GridRow { Text(L("%@:", k)).foregroundStyle(W.dim); Text(v).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}
