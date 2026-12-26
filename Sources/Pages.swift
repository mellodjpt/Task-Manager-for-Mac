import SwiftUI

struct CmdButton: View {
    let title: String
    let symbol: String
    var enabled = true
    @Environment(\.compactCommands) private var compact
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12))
                if !compact { Text(title).font(W.font(12)).fixedSize() }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 4).fill(hover && enabled ? W.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .onHover { hover = $0 }
        .help(compact ? title : "").accessibilityLabel(title)
    }
}

private struct CompactKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// No room for the labels: the buttons only show the icon.
    var compactCommands: Bool { get { self[CompactKey.self] } set { self[CompactKey.self] = newValue } }
}

struct CleanButton: View {
    @EnvironmentObject var m: Model
    var body: some View {
        CmdButton(title: m.cleaning ? L("Cleaning…") : L("Clean RAM"), symbol: "memorychip", enabled: !m.cleaning) { m.cleanMemory() }
    }
}

struct PageHeader<C: View>: View {
    let title: String
    @ViewBuilder let commands: C
    var body: some View {
        HStack(spacing: 2) {
            Text(title).font(W.font(14, .semibold)).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) { commands }
                HStack(spacing: 2) { commands }.environment(\.compactCommands, true)
            }
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(height: 48)
        .overlay(alignment: .bottom) { Rectangle().fill(W.line).frame(height: 1) }
    }
}

struct ProcMenu: View {
    @EnvironmentObject var m: Model
    let p: ProcInfo
    var details = false
    var row: TreeRow?
    var body: some View {
        if let row, row.expandable { Button(row.expanded ? L("Collapse") : L("Expand")) { m.toggle(row.id) }; Divider() }
        if m.canSwitch(p) { Button(L("Switch to")) { m.switchTo(p) } }
        Button(L("End task")) { m.end(p) }
        if details {
            Button(L("End process tree")) { m.endTree(p) }
            Divider()
            Menu(L("Set priority")) {
                Button(L("High")) { m.setNice(p, -10) }
                Button(L("Above normal")) { m.setNice(p, -5) }
                Button(L("Normal")) { m.setNice(p, 0) }
                Button(L("Below normal")) { m.setNice(p, 10) }
                Button(L("Low")) { m.setNice(p, 20) }
            }
        }
        Button(p.efficiency ? L("Turn off efficiency mode") : L("Efficiency mode")) { m.toggleEfficiency(p) }
        Divider()
        if !details { Button(L("Go to details")) { m.goToDetails(p) } }
        Button(L("Open file location")) { m.reveal(p.path) }.disabled(p.path.isEmpty)
        Button(L("Search online")) { m.searchOnline(p.name) }
        Button(L("Properties")) { m.properties = p }
    }
}

struct NewTaskButton: View {
    @EnvironmentObject var m: Model
    var body: some View { CmdButton(title: L("Run new task"), symbol: "plus.square.on.square") { m.runDialog = true } }
}

struct TreePage: View {
    @EnvironmentObject var m: Model
    let users: Bool

    var body: some View {
        let rows = users ? m.userRows() : m.processRows()
        let s = m.snap
        let memPct = s.mem.total > 0 ? Double(s.mem.used) / Double(s.mem.total) : 0
        let disk = s.disks.map(\.active).max() ?? 0
        let net = s.nets.map { n in n.linkSpeed > 0 ? (n.rx + n.tx) * 8 / Double(n.linkSpeed) * 100 : 0 }.max() ?? 0
        let cols: [Col] = [
            Col(id: "name", title: users ? L("User") : L("Name"), width: 240),
            Col(id: "status", title: L("Status"), width: 130),
            Col(id: "cpu", title: L("CPU"), width: 78, trailing: true, big: Fmt.pc(s.cpu), heat: s.cpu / 100),
            Col(id: "mem", title: L("Memory"), width: 98, trailing: true, big: Fmt.pc(memPct * 100), heat: memPct),
            Col(id: "disk", title: L("Disk"), width: 88, trailing: true, big: Fmt.pc(disk), heat: disk / 100),
            Col(id: "net", title: L("Network"), width: 92, trailing: true, big: Fmt.pc(net), heat: net / 100),
            Col(id: "gpu", title: "GPU", width: 78, trailing: true, big: Fmt.pc(s.gpu?.device ?? 0), heat: (s.gpu?.device ?? 0) / 100)]
        VStack(spacing: 0) {
            PageHeader(title: users ? L("Users") : L("Processes")) {
                NewTaskButton()
                CmdButton(title: L("End task"), symbol: "nosign", enabled: m.selectedProc != nil) { m.selectedProc.map(m.end) }
                if !users {
                    CleanButton()
                    CmdButton(title: L("Efficiency mode"), symbol: "leaf", enabled: m.selectedProc != nil) { m.selectedProc.map(m.toggleEfficiency) }
                    Menu {
                        Toggle(L("Group by type"), isOn: m.$grouped)
                        Divider()
                        Button(L("Expand all")) { m.expanded.formUnion(rows.filter(\.expandable).map(\.id)) }
                        Button(L("Collapse all")) { m.expanded.removeAll() }
                    } label: { Text(L("View")).font(W.font(12)) }
                    .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 8)
                }
            }
            WinTable(cols: cols, rows: rows, tall: true, isHeader: { $0.kind == .header },
                     onDouble: { if $0.expandable { m.toggle($0.id) } }) { r, c, _ in
                cell(r, c)
            } menu: { r in
                if let p = r.proc { ProcMenu(p: p, row: r) }
                else { Button(r.expanded ? L("Collapse") : L("Expand")) { m.toggle(r.id) } }
            }
        }
    }

    @ViewBuilder private func cell(_ r: TreeRow, _ c: Col) -> some View {
        if r.kind == .header {
            if c.id == "name" { Text(r.name).font(W.font(14)).foregroundStyle(W.accent).fixedSize().padding(.leading, 14).padding(.top, 10) }
            else { Color.clear }
        } else {
            switch c.id {
            case "name":
                HStack(spacing: 8) {
                    Button { m.toggle(r.id) } label: {
                        Image(systemName: r.expanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .medium))
                            .foregroundStyle(W.dim).frame(width: 18, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).opacity(r.expandable ? 1 : 0).disabled(!r.expandable)
                    .accessibilityLabel(r.expanded ? L("Collapse") : L("Expand"))
                    ProcIcon(image: r.icon, symbol: r.symbol ?? (r.proc?.isSystem == true ? "gearshape" : nil))
                    Text(r.name).font(W.font(12)).lineLimit(1)
                }
                .padding(.leading, 8 + CGFloat(r.level) * 22).padding(.trailing, 6)
            case "status":
                HStack(spacing: 4) {
                    if r.proc?.efficiency == true && r.proc?.stopped == false { Image(systemName: "leaf.fill").font(.system(size: 10)).foregroundStyle(W.disk) }
                    Text(r.status).font(W.font(11)).foregroundStyle(W.dim).lineLimit(1)
                }.padding(.leading, 10)
            case "cpu": HeatCell(text: Fmt.pct(r.cpu), heat: r.cpu / 60)
            case "mem": HeatCell(text: Fmt.mb(Double(r.mem)), heat: Double(r.mem) / Double(max(1, m.snap.mem.total)) * 4)
            case "disk": HeatCell(text: Fmt.rate(r.disk), heat: r.disk / 2e8)
            case "net": HeatCell(text: Fmt.mbps(r.net), heat: r.net / 2e7)
            default: HeatCell(text: m.snap.gpu?.perProcess == true ? Fmt.pct(r.gpu) : "—", heat: r.gpu / 80)
            }
        }
    }
}

struct DetailRow: Identifiable { let p: ProcInfo; var id: String { "p\(p.pid)" } }

struct DetailsPage: View {
    @EnvironmentObject var m: Model
    private let cols = [
        Col(id: "name", title: L("Name"), width: 210), Col(id: "pid", title: "PID", width: 64, trailing: true),
        Col(id: "status", title: L("Status"), width: 124), Col(id: "user", title: L("User name"), width: 146),
        Col(id: "cpu", title: L("CPU"), width: 52, trailing: true), Col(id: "time", title: L("CPU time"), width: 118, trailing: true),
        Col(id: "mem", title: L("Memory"), width: 100, trailing: true), Col(id: "threads", title: L("Threads"), width: 70, trailing: true),
        Col(id: "handles", title: L("Handles"), width: 112, trailing: true), Col(id: "arch", title: L("Architecture"), width: 90),
        Col(id: "path", title: L("Image path name"), width: 340)]
    private let native = appleSilicon ? "ARM64" : "x64"

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("Details")) {
                NewTaskButton()
                CmdButton(title: L("End task"), symbol: "nosign", enabled: m.selectedProc != nil) { m.selectedProc.map(m.end) }
            }
            WinTable(cols: cols, rows: m.detailRows().map(DetailRow.init), rowHeight: 24) { r, c, _ in
                let p = r.p
                switch c.id {
                case "name":
                    HStack(spacing: 8) {
                        ProcIcon(image: m.icon(p), symbol: p.isSystem ? "gearshape" : nil)
                        Text(p.name).font(W.font(12)).lineLimit(1)
                    }.padding(.leading, 12)
                case "pid": TextCell(text: "\(p.pid)", trailing: true)
                case "status": TextCell(text: p.stopped ? L("Suspended") : L("Running"))
                case "user": TextCell(text: p.user)
                case "cpu": TextCell(text: String(format: "%02d", Int(p.cpu.rounded())), trailing: true)
                case "time": TextCell(text: Fmt.time(p.cpuTime), trailing: true)
                case "mem": TextCell(text: Fmt.kb(p.mem), trailing: true)
                case "threads": TextCell(text: p.threads.map(String.init) ?? "—", trailing: true)
                case "handles": TextCell(text: p.handles.map(String.init) ?? "—", trailing: true)
                case "arch": TextCell(text: p.translated ? "x64" : native)
                default: TextCell(text: p.path, dim: true)
                }
            } menu: { ProcMenu(p: $0.p, details: true) }
        }
    }
}

struct HistoryPage: View {
    @EnvironmentObject var m: Model
    private let cols = [
        Col(id: "name", title: L("Name"), width: 240), Col(id: "cpu", title: L("CPU time"), width: 120, trailing: true),
        Col(id: "net", title: L("Network"), width: 110, trailing: true), Col(id: "down", title: L("Downloads"), width: 120, trailing: true),
        Col(id: "up", title: L("Uploads"), width: 120, trailing: true)]
    private func mb(_ b: Double) -> String { Fmt.mb(b < 52_429 ? 0 : b, b < 52_429 ? 0 : 1) }
    var body: some View {
        let rows = m.historyRows()
        let maxCPU = rows.map(\.cpu).max() ?? 1, maxNet = max(1, rows.map { $0.down + $0.up }.max() ?? 1)
        VStack(spacing: 0) {
            PageHeader(title: L("App history")) { NewTaskButton() }
            VStack(alignment: .leading, spacing: 4) {
                Text(N("Resource usage since %@, while Task Manager was open.", "Resource usage since %2$@, while %1$@ was open.", m.history.since.formatted(.dateTime.day().month(.twoDigits).year().locale(Fmt.loc))))
                    .font(W.font(12)).foregroundStyle(W.dim)
                Button(L("Delete usage history")) { m.clearHistory() }
                    .buttonStyle(.plain).font(W.font(12)).foregroundStyle(W.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
            WinTable(cols: cols, rows: rows) { r, c, _ in
                switch c.id {
                case "name":
                    HStack(spacing: 8) { ProcIcon(image: m.icon(path: r.path)); Text(r.name).font(W.font(12)).lineLimit(1) }.padding(.leading, 12)
                case "cpu": HeatCell(text: Fmt.time(r.cpu), heat: r.cpu / max(1, maxCPU))
                case "net": HeatCell(text: mb(r.down + r.up), heat: (r.down + r.up) / maxNet)
                case "down": HeatCell(text: mb(r.down), heat: r.down / maxNet)
                default: HeatCell(text: mb(r.up), heat: r.up / maxNet)
                }
            } menu: { r in
                Button(L("Open file location")) { m.reveal(r.path) }
                Button(L("Search online")) { m.searchOnline(r.name) }
            }
        }
    }
}

struct StartupPage: View {
    @EnvironmentObject var m: Model
    private let cols = [
        Col(id: "name", title: L("Name"), width: 240), Col(id: "publisher", title: L("Publisher"), width: 210),
        Col(id: "status", title: L("Status"), width: 110), Col(id: "impact", title: L("Startup impact"), width: 150)]
    var body: some View {
        let sel = m.startup.first { $0.id == m.selection }
        VStack(spacing: 0) {
            PageHeader(title: L("Startup apps")) {
                NewTaskButton()
                CmdButton(title: L("Enable"), symbol: "checkmark", enabled: sel?.enabled == false) { sel.map { m.setStartup($0, true) } }
                CmdButton(title: L("Disable"), symbol: "nosign", enabled: sel?.enabled == true) { sel.map { m.setStartup($0, false) } }
                CmdButton(title: L("macOS login items"), symbol: "gearshape") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                }
            }
            WinTable(cols: cols, rows: m.startupRows()) { r, c, _ in
                switch c.id {
                case "name":
                    HStack(spacing: 8) { ProcIcon(image: m.icon(path: r.program)); Text(r.name).font(W.font(12)).lineLimit(1) }.padding(.leading, 12)
                case "publisher": TextCell(text: r.publisher)
                case "status": TextCell(text: r.enabled ? L("Enabled") : L("Disabled"))
                default: TextCell(text: r.enabled && r.runsAtLoad ? L("Not measured") : L("None"))
                }
            } menu: { r in
                Button(r.enabled ? L("Disable") : L("Enable")) { m.setStartup(r, !r.enabled) }
                Divider()
                Button(L("Open file location")) { m.reveal(r.program.hasPrefix("/") ? r.program : r.plist) }
                Button(L("Search online")) { m.searchOnline(r.name) }
            }
        }
    }
}

struct ServicesPage: View {
    @EnvironmentObject var m: Model
    private let cols = [
        Col(id: "name", title: L("Name"), width: 300), Col(id: "pid", title: "PID", width: 70, trailing: true),
        Col(id: "summary", title: L("Description"), width: 260), Col(id: "status", title: L("Status"), width: 124), Col(id: "group", title: L("Group"), width: 100)]
    var body: some View {
        let sel = m.services.first { $0.id == m.selection }
        VStack(spacing: 0) {
            PageHeader(title: L("Services")) {
                CmdButton(title: L("Start"), symbol: "play", enabled: sel != nil && sel?.pid == nil) { sel.map { m.service(.start, $0) } }
                CmdButton(title: L("Stop"), symbol: "stop", enabled: sel?.pid != nil) { sel.map { m.service(.stop, $0) } }
                CmdButton(title: L("Restart"), symbol: "arrow.clockwise", enabled: sel?.pid != nil) { sel.map { m.service(.restart, $0) } }
            }
            WinTable(cols: cols, rows: m.serviceRows(), rowHeight: 24) { r, c, _ in
                switch c.id {
                case "name":
                    HStack(spacing: 8) { ProcIcon(image: nil, symbol: "gearshape.2"); Text(r.name).font(W.font(12)).lineLimit(1).truncationMode(.middle) }.padding(.leading, 12)
                case "pid": TextCell(text: r.pid.map(String.init) ?? "", trailing: true)
                case "summary": TextCell(text: r.summary)
                case "status": TextCell(text: r.pid == nil ? L("Stopped") : L("Running"))
                default: TextCell(text: r.group)
                }
            } menu: { r in
                Button(L("Start")) { m.service(.start, r) }.disabled(r.pid != nil)
                Button(L("Stop")) { m.service(.stop, r) }.disabled(r.pid == nil)
                Button(L("Restart")) { m.service(.restart, r) }.disabled(r.pid == nil)
                Divider()
                Button(L("Search online")) { m.searchOnline(r.name) }
                Button(L("Go to details")) { m.snap.procs.first { $0.pid == r.pid }.map(m.goToDetails) }.disabled(r.pid == nil)
            }
        }
    }
}

struct SettingsPage: View {
    @EnvironmentObject var m: Model
    private func card<C: View>(_ symbol: String, _ title: String, _ sub: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 16)).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(W.font(13))
                Text(sub).font(W.font(11)).foregroundStyle(W.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            c().labelsHidden()
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 62)
        .background(RoundedRectangle(cornerRadius: 4).fill(W.card))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(W.line))
    }
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("Settings")) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("General")).font(W.font(13, .semibold)).padding(.vertical, 8)
                    card("house", L("Default start page"), N("The page shown when Task Manager opens", "The page shown when %@ opens")) {
                        Picker("", selection: m.$startPage) { ForEach(Page.allCases.filter { $0 != .settings }) { Text($0.title).tag($0) } }.frame(width: 210)
                    }
                    card("speedometer", L("Real time update speed"), L("How often the data is updated")) {
                        Picker("", selection: Binding(get: { m.speed }, set: { m.setSpeed($0) })) { ForEach(Speed.allCases) { Text($0.title).tag($0) } }.frame(width: 210)
                    }
                    Text(L("Language and name")).font(W.font(13, .semibold)).padding(.vertical, 8)
                    card("globe", L("App language"), L("Use the app in a language other than the one of macOS")) {
                        Picker("", selection: $m.language) { ForEach(LanguageChoice.allCases) { Text($0.title).tag($0) } }.frame(width: 210)
                    }
                    card("textformat", L("App name"), L("Changes in the window, the menus and the messages. In the Finder, the Dock and the rest of macOS, the name is chosen by macOS.")) {
                        Picker("", selection: Binding(get: { m.appName }, set: { m.appName = $0 })) { ForEach(NameChoice.allCases) { Text($0.title).tag($0) } }.frame(width: 210)
                    }
                    if m.needsRelaunch {
                        card("arrow.clockwise", L("Relaunch to finish"), L("The language and the name in the menu bar change when the app is reopened.")) {
                            WinButton(L("Relaunch now"), accent: true) { m.relaunch() }.frame(width: 210)
                        }
                    }
                    Text(L("Window")).font(W.font(13, .semibold)).padding(.vertical, 8)
                    card("paintbrush", L("App theme"), L("Choose the theme you want to use")) {
                        Picker("", selection: Binding(get: { m.theme }, set: { m.theme = $0 })) { ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) } }.frame(width: 210)
                    }
                    card("pin", L("Always on top"), N("Keep Task Manager above other windows", "Keep %@ above other windows")) {
                        Toggle("", isOn: Binding(get: { m.topmost }, set: { m.topmost = $0 })).toggleStyle(.switch)
                    }
                    card("square.stack.3d.up", L("Group processes by type"), L("Separate apps, background processes and system processes")) {
                        Toggle("", isOn: m.$grouped).toggleStyle(.switch)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20).frame(maxWidth: 1000).frame(maxWidth: .infinity)
            }
        }
    }
}
