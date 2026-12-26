import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case processes, performance, history, startup, users, details, services, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .processes: L("Processes")
        case .performance: L("Performance")
        case .history: L("App history")
        case .startup: L("Startup apps")
        case .users: L("Users")
        case .details: L("Details")
        case .services: L("Services")
        case .settings: L("Settings")
        }
    }
    var symbol: String {
        switch self {
        case .processes: "square.grid.2x2"
        case .performance: "waveform.path.ecg.rectangle"
        case .history: "clock.arrow.circlepath"
        case .startup: "gauge.with.needle"
        case .users: "person.2"
        case .details: "list.bullet"
        case .services: "puzzlepiece.extension"
        case .settings: "gearshape"
        }
    }
}

enum Speed: String, CaseIterable, Identifiable {
    case high, normal, low, paused
    var id: String { rawValue }
    var title: String { switch self { case .high: L("High"); case .normal: L("Normal"); case .low: L("Low"); case .paused: L("Paused") } }
    var seconds: Double { switch self { case .high: 0.5; case .normal, .paused: 1; case .low: 4 } }
}

enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: L("Use system setting"); case .light: L("Light"); case .dark: L("Dark") } }
}

struct SortKey: Equatable { var col: String; var asc: Bool }

/// Tree row used in Processes and Users.
struct TreeRow: Identifiable {
    enum Kind { case header, item }
    var id: String
    var kind: Kind = .item
    var proc: ProcInfo?
    var name: String
    var icon: NSImage?
    var symbol: String?
    var level = 0
    var expandable = false
    var expanded = false
    var status = ""
    var cpu = 0.0, mem: UInt64 = 0, disk = 0.0, net = 0.0, gpu = 0.0
    mutating func add(_ p: ProcInfo) { cpu += p.cpu; mem += p.mem; disk += p.disk; net += p.net; gpu += p.gpu }
}

struct HistoryRow: Codable, Identifiable {
    var name: String
    var path: String
    var cpu = 0.0, down = 0.0, up = 0.0
    var id: String { name }
}

struct HistoryStore: Codable { var since = Date(); var rows: [String: HistoryRow] = [:] }

struct Series {
    static let length = 61
    var v = [Double](repeating: 0, count: Series.length)
    mutating func push(_ x: Double) { v.removeFirst(); v.append(x) }
    var last: Double { v.last ?? 0 }
}

struct Notice: Identifiable {
    let id = UUID()
    var title: String
    var text: String
    var confirm: String?
    var action: (() -> Void)?
}

/// Result of the cleaning: the list of apps is fixed so that the buttons do not move.
struct CleanResult {
    var freed: UInt64
    var apps: [ProcInfo]
}

@MainActor
final class Model: ObservableObject {
    @Published var page: Page { didSet { if page != oldValue { pageChanged() } } }
    @Published var snap = Snapshot()
    @Published var search = ""
    @Published var railOpen = false
    @Published var selection: String?
    @Published var expanded: Set<String> = []
    @Published var sorts: [Page: SortKey] = [
        .processes: .init(col: "name", asc: true), .history: .init(col: "cpu", asc: false), .startup: .init(col: "name", asc: true),
        .users: .init(col: "name", asc: true), .details: .init(col: "name", asc: true), .services: .init(col: "name", asc: true)]
    @Published var widths: [String: CGFloat] = [:]
    @Published var perf = "cpu"
    @Published var summary = false
    @Published var startup: [StartupItem] = []
    @Published var services: [ServiceItem] = []
    @Published var notice: Notice?
    @Published var runDialog = false
    @Published var properties: ProcInfo?
    @Published var cleaning = false
    @Published var cleanResult: CleanResult?

    @AppStorage("speed") var speed: Speed = .normal
    @AppStorage("theme") var theme: ThemeChoice = .system { didSet { applyWindow() } }
    @AppStorage("topmost") var topmost = false { didSet { applyWindow() } }
    @AppStorage("startPage") var startPage: Page = .processes
    @AppStorage("grouped") var grouped = true
    @AppStorage("minimizeOnUse") var minimizeOnUse = false
    @AppStorage(NameChoice.key) var appName: NameChoice = .system { didSet { renamed() } }
    @Published var language = LanguageChoice.current { didSet { LanguageChoice.current = language } }
    @AppStorage("coreGraphs") var coreGraphs = false

    let info = HostInfo()
    let launchd = Launchd()
    private let sampler = Sampler()
    weak var window: NSWindow?
    var renamed: () -> Void = {}
    /// The language, and the name in the menu bar, only change when the app starts.
    var needsRelaunch: Bool { language != LanguageChoice.atLaunch || appName.name != NameChoice.nameAtLaunch }

    var cpu = Series(), mem = Series(), gpu3D = Series(), gpuTiler = Series(), gpuMem = Series()
    var cores: [Series] = []
    var diskActive: [String: Series] = [:], diskRead: [String: Series] = [:], diskWrite: [String: Series] = [:]
    var netRx: [String: Series] = [:], netTx: [String: Series] = [:]
    var memKind = ""
    var visibleIDs: [String] = []
    var keyboardMoved = false
    private(set) var history = HistoryStore()
    private var apps: [Int32: NSRunningApplication] = [:]
    private var icons: [String: NSImage] = [:]
    private var ticks = 0
    private var menuOpen = false
    private var pending: Snapshot?
    /// pid → start time. macOS cannot read this state in other processes, so what was turned on here is remembered.
    private var efficient: [Int32: Int] = [:]
    private var loop: Task<Void, Never>?

    init() {
        page = Page(rawValue: UserDefaults.standard.string(forKey: "startPage") ?? "") ?? .processes
        if let d = try? Data(contentsOf: Self.historyURL), let h = try? JSONDecoder().decode(HistoryStore.self, from: d) { history = h }
    }

    // MARK: Refresh

    func start() {
        Task { memKind = await Self.memoryKind() }
        pageChanged()
        runLoop()
    }

    /// Called when any menu of the app opens or closes. On closing, shows the latest sample.
    func menuTracking(_ open: Bool) {
        menuOpen = open
        guard !open else { return }
        Task {
            try? await Task.sleep(for: .seconds(0.15))        // let the chosen action run first
            if !menuOpen, let p = pending { pending = nil; snap = p }
        }
    }

    func setSpeed(_ s: Speed) { speed = s; runLoop() }

    private func runLoop() {
        loop?.cancel()
        loop = Task {
            if ticks == 0 { await refresh(record: false) }
            try? await Task.sleep(for: .seconds(0.4))
            while !Task.isCancelled {
                let t = ContinuousClock.now
                if speed != .paused { await refresh() }
                try? await Task.sleep(until: t + .seconds(speed.seconds), clock: .continuous)
            }
        }
    }

    private static func memoryKind() async -> String {
        await Task.detached {
            let o = run("/usr/sbin/system_profiler", ["SPMemoryDataType"]).out
            // One entry on Apple silicon, one per slot on Intel, where a slot can be empty.
            return o.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix("Type: ") && $0 != "Type: Empty" }.map { String($0.dropFirst(6)) } ?? ""
        }.value
    }

    func refresh(record: Bool = true) async {
        var s = await sampler.sample(detailed: page == .details)
        if !efficient.isEmpty {
            for i in s.procs.indices where efficient[s.procs[i].pid] == s.procs[i].start { s.procs[i].efficiency = true }
        }
        apps = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        if record {
            cpu.push(s.cpu)
            mem.push(s.mem.total > 0 ? Double(s.mem.used) / Double(s.mem.total) * 100 : 0)
            if cores.count != s.cores.count { cores = s.cores.map { _ in Series() } }
            for (i, c) in s.cores.enumerated() { cores[i].push(c) }
            for d in s.disks {
                diskActive[d.id, default: Series()].push(d.active)
                diskRead[d.id, default: Series()].push(d.read)
                diskWrite[d.id, default: Series()].push(d.write)
            }
            for n in s.nets {
                netRx[n.id, default: Series()].push(n.rx * 8)
                netTx[n.id, default: Series()].push(n.tx * 8)
            }
            if let g = s.gpu {
                gpu3D.push(g.renderer ?? g.device); gpuTiler.push(g.tiler ?? 0)
                gpuMem.push(s.mem.total > 0 ? Double(g.memory ?? 0) / Double(s.mem.total) * 100 : 0)
            }
            accumulate(s)
        }
        // The page is not redrawn while a menu is open: SwiftUI would rebuild the menu and it would flicker.
        if menuOpen { pending = s } else { pending = nil; snap = s }
        ticks += 1
        if !menuOpen && page == .services && ticks % 5 == 0 { services = await launchd.services() }
        if ticks % 30 == 0 { saveHistory() }
    }

    private func pageChanged() {
        selection = nil
        switch page {
        case .startup: Task { startup = await launchd.startup() }
        case .services: Task { services = await launchd.services() }
        case .details: Task { await refresh(record: false) }
        default: break
        }
    }

    func applyWindow() {
        window?.level = topmost ? .floating : .normal
        window?.appearance = switch theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func relaunch() {
        saveHistory()
        UserDefaults.standard.synchronize()
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { @Sendable app, _ in       // called on a background queue
            let started = app != nil
            Task { @MainActor in
                if started { NSApp.terminate(nil) }
                else { self.notice = Notice(title: L("Relaunch now"), text: L("The app could not be relaunched. Quit it and open it again.")) }
            }
        }
    }

    // MARK: Names and icons

    func displayName(_ p: ProcInfo) -> String { p.pid == getpid() ? appName.name : apps[p.pid]?.localizedName ?? p.name }

    func icon(_ p: ProcInfo) -> NSImage? { icon(path: p.path) }

    func icon(path: String) -> NSImage? {
        guard let r = path.range(of: ".app/") else { return path.hasSuffix(".app") ? cachedIcon(path) : nil }
        return cachedIcon(String(path[..<r.lowerBound]) + ".app")
    }

    private func cachedIcon(_ app: String) -> NSImage {
        if let i = icons[app] { return i }
        let i = NSWorkspace.shared.icon(forFile: app)
        i.size = NSSize(width: 16, height: 16)
        icons[app] = i
        return i
    }

    // MARK: Rows

    private func matches(_ p: ProcInfo) -> Bool {
        search.isEmpty || displayName(p).localizedStandardContains(search) || p.name.localizedStandardContains(search) || String(p.pid) == search
    }

    func status(_ p: ProcInfo) -> String { p.stopped ? L("Suspended") : p.efficiency ? L("Efficiency mode") : "" }

    private func row(_ p: ProcInfo, id: String, level: Int) -> TreeRow {
        var r = TreeRow(id: id, proc: p, name: displayName(p), icon: icon(p), level: level, status: status(p))
        r.add(p)
        return r
    }

    private func sortRows(_ a: [TreeRow], _ k: SortKey) -> [TreeRow] {
        func by<T: Comparable>(_ f: (TreeRow) -> T) -> [TreeRow] {
            a.sorted { x, y in
                let u = f(x), v = f(y)
                if u != v { return k.asc ? u < v : u > v }
                let c = x.name.localizedCaseInsensitiveCompare(y.name)
                return c == .orderedSame ? x.id < y.id : c == .orderedAscending
            }
        }
        switch k.col {
        case "status": return by(\.status)
        case "cpu": return by(\.cpu)
        case "mem": return by(\.mem)
        case "disk": return by(\.disk)
        case "net": return by(\.net)
        case "gpu": return by(\.gpu)
        default: return by { $0.name.lowercased() }
        }
    }

    func processRows() -> [TreeRow] {
        let key = sorts[.processes]!
        let ps = snap.procs
        let alive = Dictionary(ps.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var children: [Int32: [ProcInfo]] = [:], roots: [ProcInfo] = []
        for p in ps {
            let regular = apps[p.pid]?.activationPolicy == .regular
            if !regular, p.responsible != p.pid, let r = alive[p.responsible], r.responsible == r.pid || apps[r.pid]?.activationPolicy == .regular {
                children[r.pid, default: []].append(p)
            } else { roots.append(p) }
        }
        var groups: [[(TreeRow, [TreeRow])]] = [[], [], []]
        for p in roots {
            let kids = children[p.pid] ?? []
            guard matches(p) || kids.contains(where: matches) else { continue }
            var r = row(p, id: "p\(p.pid)", level: 0)
            kids.forEach { r.add($0) }
            r.expandable = !kids.isEmpty
            r.expanded = expanded.contains(r.id)
            if r.expandable { r.name += " (\(kids.count + 1))" }
            let kidRows = r.expanded ? sortRows(([p] + kids).map { row($0, id: "p\(p.pid).\($0.pid)", level: 1) }, key) : []
            let g = apps[p.pid]?.activationPolicy == .regular ? 0 : p.isSystem ? 2 : 1
            groups[grouped ? g : 0].append((r, kidRows))
        }
        var out: [TreeRow] = []
        let titles = [L("Apps"), L("Background processes"), L("System processes")]
        for (i, g) in groups.enumerated() where !g.isEmpty {
            if grouped { out.append(TreeRow(id: "g\(i)", kind: .header, name: "\(titles[i]) (\(g.count))")) }
            let kids = Dictionary(uniqueKeysWithValues: g.map { ($0.0.id, $0.1) })
            for r in sortRows(g.map(\.0), key) { out.append(r); out += kids[r.id] ?? [] }
        }
        return out
    }

    func userRows() -> [TreeRow] {
        let key = sorts[.users]!
        let by = Dictionary(grouping: snap.procs.filter { $0.uid >= 500 && $0.uid < 100_000 }, by: \.uid)
        let tops = by.compactMap { uid, ps -> TreeRow? in
            let shown = ps.filter(matches)
            guard !shown.isEmpty else { return nil }
            var r = TreeRow(id: "u\(uid)", name: "\(ps[0].user) (\(ps.count))", symbol: "person.crop.circle", expandable: true, expanded: expanded.contains("u\(uid)"))
            ps.forEach { r.add($0) }
            return r
        }
        var out: [TreeRow] = []
        for r in sortRows(tops, key) {
            out.append(r)
            if r.expanded, let uid = UInt32(r.id.dropFirst()) {
                out += sortRows((by[uid] ?? []).filter(matches).map { row($0, id: "\(r.id).\($0.pid)", level: 1) }, key)
            }
        }
        return out
    }

    func detailRows() -> [ProcInfo] {
        let k = sorts[.details]!
        let a = snap.procs.filter(matches)
        func by<T: Comparable>(_ f: (ProcInfo) -> T) -> [ProcInfo] {
            a.sorted { let u = f($0), v = f($1); return u == v ? $0.pid < $1.pid : (k.asc ? u < v : u > v) }
        }
        switch k.col {
        case "pid": return by(\.pid)
        case "status": return by { $0.stopped ? 1 : 0 }
        case "user": return by(\.user)
        case "cpu": return by(\.cpu)
        case "time": return by(\.cpuTime)
        case "mem": return by(\.mem)
        case "threads": return by { $0.threads ?? -1 }
        case "handles": return by { $0.handles ?? -1 }
        case "arch": return by { $0.translated ? 1 : 0 }
        case "path": return by(\.path)
        default: return by { $0.name.lowercased() }
        }
    }

    func historyRows() -> [HistoryRow] {
        let k = sorts[.history]!
        let a = history.rows.values.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
        func by<T: Comparable>(_ f: (HistoryRow) -> T) -> [HistoryRow] {
            a.sorted { let u = f($0), v = f($1); return u == v ? $0.name < $1.name : (k.asc ? u < v : u > v) }
        }
        switch k.col {
        case "cpu": return by(\.cpu)
        case "net": return by { $0.down + $0.up }
        case "down": return by(\.down)
        case "up": return by(\.up)
        default: return by { $0.name.lowercased() }
        }
    }

    func startupRows() -> [StartupItem] {
        let k = sorts[.startup]!
        func f(_ i: StartupItem) -> String {
            switch k.col { case "publisher": i.publisher; case "status": i.enabled ? "a" : "d"; case "impact": i.runsAtLoad ? "a" : "b"; default: i.name.lowercased() }
        }
        return startup.filter { search.isEmpty || $0.name.localizedStandardContains(search) || $0.publisher.localizedStandardContains(search) }
            .sorted { let u = f($0), v = f($1); return u == v ? $0.id < $1.id : (k.asc ? u < v : u > v) }
    }

    func serviceRows() -> [ServiceItem] {
        let k = sorts[.services]!
        let a = services.filter { search.isEmpty || $0.name.localizedStandardContains(search) || $0.pid.map(String.init) == search }
        func by<T: Comparable>(_ f: (ServiceItem) -> T) -> [ServiceItem] {
            a.sorted { let u = f($0), v = f($1); return u == v ? $0.id < $1.id : (k.asc ? u < v : u > v) }
        }
        switch k.col {
        case "pid": return by { $0.pid ?? -1 }
        case "status": return by { $0.pid == nil ? 1 : 0 }
        case "group": return by(\.group)
        case "summary": return by { $0.summary.lowercased() }
        default: return by { $0.name.lowercased() }
        }
    }

    // MARK: History

    private static var historyURL: URL {
        URL.applicationSupportDirectory.appending(path: "Task Manager/history.json")
    }

    private func accumulate(_ s: Snapshot) {
        let alive = Dictionary(s.procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        for p in s.procs where p.cpuDelta > 0 || p.netIn > 0 || p.netOut > 0 {
            let owner = alive[p.responsible] ?? p
            guard owner.path.contains(".app/") else { continue }
            let n = displayName(owner)
            var h = history.rows[n] ?? HistoryRow(name: n, path: owner.path)
            h.cpu += p.cpuDelta; h.down += p.netIn; h.up += p.netOut
            history.rows[n] = h
        }
    }

    func saveHistory() {
        try? FileManager.default.createDirectory(at: Self.historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(history).write(to: Self.historyURL, options: .atomic)
    }

    func clearHistory() { history = HistoryStore(); saveHistory(); objectWillChange.send() }

    // MARK: Actions

    var selectedProc: ProcInfo? {
        guard let s = selection, let pid = Int32(s.split(separator: ".").last.map { $0.drop { !$0.isNumber } } ?? "") , !s.hasPrefix("u") || s.contains(".") else { return nil }
        return snap.procs.first { $0.pid == pid }
    }

    private func stillSame(_ p: ProcInfo) -> Bool {
        var k = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, p.pid]
        guard sysctl(&mib, 4, &k, &n, nil, 0) == 0, n > 0 else { return false }
        let t = k.kp_proc.p_un.__p_starttime
        return t.tv_sec * 1_000_000 + Int(t.tv_usec) == p.start
    }

    private func denied(_ what: String) {
        notice = Notice(title: L("Unable to end process"), text: L("The operation on \"%@\" could not be completed.\n\nAccess denied.", what))
    }

    func end(_ p: ProcInfo) {
        let name = displayName(p)
        guard p.pid > 1 else { return denied(name) }
        if p.isSystem && apps[p.pid]?.activationPolicy != .regular {
            notice = Notice(title: L("Do you want to end the system process \"%@\"?", name),
                            text: L("Ending this process may make macOS unstable or close your session, and you may lose unsaved data."),
                            confirm: L("End process")) { [weak self] in self?.kill([p]) }
        } else {
            notice = Notice(title: L("Are you sure you want to end \"%@\"?", name),
                            text: L("If an open program is associated with this process, it will close and you will lose any unsaved data."),
                            confirm: L("End task")) { [weak self] in self?.kill([p]) }
        }
    }

    func canSwitch(_ p: ProcInfo) -> Bool { apps[p.pid]?.activationPolicy == .regular }

    func switchTo(_ p: ProcInfo) {
        guard let a = apps[p.pid] else { return }
        if #available(macOS 14, *) { NSApp.yieldActivation(to: a) }
        a.activate()
        if minimizeOnUse { window?.miniaturize(nil) }
    }

    /// Empties the macOS file cache with the official `purge` tool, which requires the administrator password.
    /// macOS itself asks for the password; this app never sees it.
    func cleanMemory() {
        guard !cleaning else { return }
        cleaning = true
        Task {
            defer { cleaning = false }
            await refresh(record: false)
            let before = snap.mem.free
            let prompt = N("Task Manager wants to clean the RAM.", "%@ wants to clean the RAM.").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let script = """
            try
                do shell script "/usr/sbin/purge" with prompt "\(prompt)" with administrator privileges
                return "ok"
            on error number n
                return n as text
            end try
            """
            let out = await Task.detached { run("/usr/bin/osascript", ["-e", script]).out.trimmingCharacters(in: .whitespacesAndNewlines) }.value
            if out == "-128" { return }                                      // cancelled by the user
            guard out == "ok" else {
                notice = Notice(title: L("Clean RAM"), text: L("The memory could not be cleaned (error %@).", out))
                return
            }
            await refresh()
            let after = snap.mem.free
            showCleanResult(freed: after > before ? after - before : 0)
        }
    }

    func showCleanResult(freed: UInt64) {
        let mem = appMemory()
        let mine = apps.values.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.bundleIdentifier != "com.apple.finder"
        }.map(\.processIdentifier)
        cleanResult = CleanResult(freed: freed, apps: Array(snap.procs.filter { mine.contains($0.pid) }
            .sorted { mem[$0.pid, default: 0] > mem[$1.pid, default: 0] }.prefix(5)))
    }

    /// Memory of each app plus that of the helper processes it is responsible for.
    func appMemory() -> [Int32: UInt64] {
        var r: [Int32: UInt64] = [:]
        for p in snap.procs {
            let owner = apps[p.pid]?.activationPolicy == .regular ? p.pid : p.responsible
            r[owner, default: 0] += p.mem
        }
        return r
    }

    func isRunning(_ p: ProcInfo) -> Bool { snap.procs.contains { $0.pid == p.pid && $0.start == p.start } }

    /// Normal quit (like ⌘Q): the app can ask to save work.
    func quit(_ p: ProcInfo) {
        guard stillSame(p), let a = apps[p.pid] else { return }
        if !a.terminate() { denied(displayName(p)) }
        Task { try? await Task.sleep(for: .seconds(1)); await refresh(record: false) }
    }

    func endTree(_ p: ProcInfo) {
        let by = Dictionary(grouping: snap.procs, by: \.ppid)
        var all = [p], i = 0
        while i < all.count { all += (by[all[i].pid] ?? []).filter { c in !all.contains { $0.pid == c.pid } }; i += 1 }
        guard p.pid > 1 else { return denied(p.name) }
        let tree = all
        notice = Notice(title: L("Do you want to end the process tree of \"%@\"?", displayName(p)),
                        text: L(tree.count == 1 ? "tree.one" : "tree.other", Fmt.int(tree.count)),
                        confirm: L("End tree")) { [weak self] in self?.kill(tree) }
    }

    private func kill(_ list: [ProcInfo]) {
        var failed: String?
        for p in list where p.pid > 1 && stillSame(p) {
            if Darwin.kill(p.pid, SIGKILL) != 0 && errno != ESRCH { failed = displayName(p) }
        }
        selection = nil
        if let failed { denied(failed) }
        Task { try? await Task.sleep(for: .seconds(0.15)); await refresh(record: false) }
    }

    func toggleEfficiency(_ p: ProcInfo) {
        guard stillSame(p) else { return }
        if setpriority(PRIO_DARWIN_PROCESS, id_t(p.pid), p.efficiency ? 0 : PRIO_DARWIN_BG) != 0 {
            notice = Notice(title: L("Efficiency mode"), text: L("The efficiency mode of \"%@\" could not be changed.\n\nAccess denied.", displayName(p)))
        } else { efficient[p.pid] = p.efficiency ? nil : p.start }
        Task { await refresh(record: false) }
    }

    func setNice(_ p: ProcInfo, _ n: Int32) {
        guard stillSame(p) else { return }
        if setpriority(PRIO_PROCESS, id_t(p.pid), n) != 0 {
            notice = Notice(title: L("Unable to change priority"), text: L("macOS only allows raising the priority of a process with administrator permissions.\n\nAccess denied."))
        }
    }

    func reveal(_ path: String) {
        guard !path.isEmpty else { return }
        let target = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? path
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: target)])
    }

    func searchOnline(_ text: String) {
        var c = URLComponents(string: "https://www.bing.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: text)]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }

    func goToDetails(_ p: ProcInfo) { search = ""; page = .details; selection = "p\(p.pid)" }

    func toggle(_ id: String) { if expanded.remove(id) == nil { expanded.insert(id) } }

    func sort(_ col: String, numeric: Bool) {
        if sorts[page]?.col == col { sorts[page]!.asc.toggle() } else { sorts[page] = .init(col: col, asc: !numeric) }
    }

    func setStartup(_ i: StartupItem, _ on: Bool) {
        Task {
            if await !launchd.setStartup(i, enabled: on) { notice = Notice(title: L("Startup apps"), text: L("\"%@\" could not be changed.", i.name)) }
            startup = await launchd.startup()
        }
    }

    func service(_ a: Launchd.Action, _ s: ServiceItem) {
        Task {
            if await !launchd.perform(a, s) {
                notice = Notice(title: L("Unable to complete the operation"), text: L("The service \"%@\" could not be changed.\n\nAccess denied.", s.name))
            }
            try? await Task.sleep(for: .seconds(0.4))
            services = await launchd.services()
        }
    }

    /// "Open:" accepts an app name, a path or an address.
    func open(_ text: String) {
        let t = (text.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        guard !t.isEmpty else { return }
        Task {
            let ok = await Task.detached {
                if t.hasPrefix("/") || t.contains("://") { return run("/usr/bin/open", ["--", t]).status == 0 }
                return run("/usr/bin/open", ["-a", t]).status == 0
            }.value
            if !ok { notice = Notice(title: t, text: L("macOS could not find \"%@\". Make sure you typed the name correctly, and then try again.", t)) }
        }
    }

    func copyPerformance(_ lines: [(String, String)]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n"), forType: .string)
    }

    func moveSelection(_ d: Int) {
        guard !visibleIDs.isEmpty else { return }
        keyboardMoved = true
        let i = selection.flatMap { visibleIDs.firstIndex(of: $0) }
        selection = visibleIDs[min(max((i ?? (d > 0 ? -1 : 0)) + d, 0), visibleIDs.count - 1)]
    }
}

// MARK: - Formatting

enum Fmt {
    static let loc = Locale.current
    /// What follows the digits of a percentage in this locale: "%" or, in French, German and Spanish, " %".
    private static let percent: String = {
        let s = 1.0.formatted(.percent.precision(.fractionLength(0)).locale(loc))
        return s.hasSuffix("%") ? String(s.drop { $0.isNumber }) : "%"
    }()
    private static let kbU = L("KB"), mbU = L("MB"), gbU = L("GB"), kbs = L("KB/s"), mbs = L("MB/s")
    private static let kbit = L("Kbps"), mbit = L("Mbps"), gbit = L("Gbps")
    static func n(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", locale: loc, v) }
    static func int(_ v: Int) -> String { v.formatted(.number.locale(loc).grouping(.automatic)) }
    static func pc(_ v: Double, _ d: Int = 0) -> String { n(v, d) + percent }
    static func pct(_ v: Double) -> String { v < 0.05 ? pc(0) : pc(v, 1) }
    static func mb(_ b: Double, _ d: Int = 1) -> String { n(b / 1_048_576, d) + " " + mbU }
    static func kb(_ b: UInt64) -> String { int(Int(b / 1024)) + " " + kbU }
    static func rate(_ b: Double) -> String { b < 52_429 ? "0 " + mbs : n(b / 1_048_576) + " " + mbs }
    static func mbps(_ b: Double) -> String { b * 8 < 50_000 ? "0 " + mbit : n(b * 8 / 1e6) + " " + mbit }
    static func gb(_ b: UInt64, _ d: Int = 1) -> String { n(Double(b) / 1_073_741_824, d) + " " + gbU }
    static func size(_ b: UInt64) -> String { b >= 1_073_741_824 ? gb(b) : mb(Double(b), 0) }
    static func bits(_ b: Double) -> String { b >= 1e9 ? n(b / 1e9) + " " + gbit : b >= 1e6 ? n(b / 1e6) + " " + mbit : n(b / 1e3, 0) + " " + kbit }
    static func bytesRate(_ b: Double) -> String { b >= 1_048_576 ? n(b / 1_048_576) + " " + mbs : n(b / 1024, 0) + " " + kbs }
    static func time(_ s: Double) -> String { let t = Int(s); return String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }
    static func up(_ s: Double) -> String { let t = Int(s); return String(format: "%d:%02d:%02d:%02d", t / 86400, t / 3600 % 24, t / 60 % 60, t % 60) }
}
