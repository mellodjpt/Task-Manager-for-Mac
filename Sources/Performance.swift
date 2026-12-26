import SwiftUI

struct Graph: View {
    var a: [Double]
    var b: [Double]? = nil          // second series, dashed
    var top: Double = 100
    let color: Color
    var grid = true
    var body: some View {
        Canvas { ctx, size in
            if grid {
                var g = Path()
                for i in 1..<20 where size.width > 200 || i % 4 == 0 { let x = size.width * CGFloat(i) / 20; g.move(to: .init(x: x, y: 0)); g.addLine(to: .init(x: x, y: size.height)) }
                for i in 1..<10 where size.height > 90 || i % 5 == 0 { let y = size.height * CGFloat(i) / 10; g.move(to: .init(x: 0, y: y)); g.addLine(to: .init(x: size.width, y: y)) }
                ctx.stroke(g, with: .color(color.opacity(0.18)), lineWidth: 1)
            }
            func line(_ v: [Double]) -> Path {
                Path { p in
                    p.addLines(v.enumerated().map { i, x in
                        CGPoint(x: size.width * CGFloat(i) / CGFloat(max(1, v.count - 1)), y: size.height * (1 - CGFloat(min(1, max(0, x / max(top, 0.0001))))))
                    })
                }
            }
            let l = line(a)
            var f = l
            f.addLine(to: .init(x: size.width, y: size.height)); f.addLine(to: .init(x: 0, y: size.height)); f.closeSubpath()
            ctx.fill(f, with: .color(color.opacity(0.18)))
            ctx.stroke(l, with: .color(color), lineWidth: 1.2)
            if let b { ctx.stroke(line(b), with: .color(color), style: .init(lineWidth: 1.2, dash: [4, 3])) }
        }
        .background(W.layer)
        .overlay(Rectangle().stroke(color.opacity(0.75), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// "Round" scale for throughput graphs.
func niceTop(_ v: [Double], floor: Double) -> Double {
    let m = max(floor, v.max() ?? 0), e = pow(10, Foundation.floor(log10(m)))
    return [1, 2, 5, 10].map { $0 * e }.first { $0 >= m } ?? m
}

struct PerformancePage: View {
    @EnvironmentObject var m: Model

    private struct Item: Identifiable { var id: String; var title: String; var sub: String; var sub2 = ""; var a: [Double]; var b: [Double]?; var top = 100.0; var color: Color }

    private var items: [Item] {
        let s = m.snap
        var r = [Item(id: "cpu", title: L("CPU"), sub: Fmt.pc(s.cpu) + (s.ghz.map { "  \(Fmt.n($0, 2)) GHz" } ?? ""), a: m.cpu.v, color: W.cpu),
                 Item(id: "mem", title: L("Memory"), sub: "\(gbn(s.mem.used))/\(Fmt.gb(s.mem.total)) (\(Fmt.pc(m.mem.last)))", a: m.mem.v, color: W.mem)]
        for (i, d) in s.disks.enumerated() {
            r.append(Item(id: d.id, title: L("Disk %@", "\(i)") + (d.volume.isEmpty ? "" : " (\(d.volume))"), sub: d.ssd ? "SSD" : L("Disk"), sub2: Fmt.pc(d.active), a: m.diskActive[d.id]?.v ?? [], color: W.disk))
        }
        for n in s.nets {
            let rx = m.netRx[n.id]?.v ?? [], tx = m.netTx[n.id]?.v ?? []
            r.append(Item(id: n.id, title: n.wifi ? "Wi-Fi" : "Ethernet", sub: n.name, sub2: L("S: %1$@ R: %2$@", Fmt.bits(n.tx * 8), Fmt.bits(n.rx * 8)), a: rx, b: tx, top: niceTop(rx + tx, floor: 1e5), color: W.net))
        }
        if let g = s.gpu { r.append(Item(id: "gpu", title: "GPU 0", sub: g.name, sub2: Fmt.pc(g.device), a: m.gpu3D.v, color: W.gpu)) }
        return r
    }

    private func gbn(_ b: UInt64) -> String { Fmt.n(Double(b) / 1_073_741_824) }

    var body: some View {
        VStack(spacing: 0) {
            if !m.summary {
                PageHeader(title: L("Performance")) {
                    NewTaskButton()
                    CleanButton()
                    Menu {
                        Button(L("Copy")) { m.copyPerformance(stats.left + stats.right) }
                        Button(L("Graph summary view")) { m.summary = true }
                        Divider()
                        Button(L("Open Activity Monitor")) { m.open("Activity Monitor") }
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 10)
                }
            }
            HStack(spacing: 0) {
                if !m.summary {
                    ScrollView { VStack(spacing: 2) { ForEach(items) { side($0) } }.padding(6) }.frame(width: 236)
                }
                detail.padding(.horizontal, 20).padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { m.summary.toggle() }
            }
        }
    }

    private func side(_ i: Item) -> some View {
        Button { m.perf = i.id } label: {
            HStack(spacing: 10) {
                Graph(a: i.a, b: i.b, top: i.top, color: i.color, grid: false).frame(width: 68, height: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.title).font(W.font(14))
                    Text(i.sub).font(W.font(11)).foregroundStyle(W.dim)
                    if !i.sub2.isEmpty { Text(i.sub2).font(W.font(11)).foregroundStyle(W.dim) }
                }.lineLimit(1).monospacedDigit()
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 4).fill(m.perf == i.id ? W.sel : .clear))
            .overlay(alignment: .leading) { if m.perf == i.id { Capsule().fill(W.accent).frame(width: 3, height: 18) } }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// Seconds covered by the time axis.
    private var span: String { Fmt.int(Int(60 * m.speed.seconds)) }

    // MARK: Right panel

    private func title(_ t: String, _ sub: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(t).font(W.font(26)).fixedSize()
            Spacer()
            Text(sub).font(W.font(15)).lineLimit(1)
        }
    }

    private func labelled<G: View>(_ l: String, _ r: String, axis: Bool = true, @ViewBuilder _ g: () -> G) -> some View {
        VStack(spacing: 3) {
            HStack { Text(l); Spacer(); Text(r) }
            g()
            if axis { HStack { Text(L("%@ seconds", span)); Spacer(); Text("0") } }
        }.font(W.font(11)).foregroundStyle(W.dim)
    }

    @ViewBuilder private var detail: some View {
        let s = m.snap
        VStack(alignment: .leading, spacing: 8) {
            if let d = s.disks.first(where: { $0.id == m.perf }) {
                let i = s.disks.firstIndex { $0.id == d.id } ?? 0
                let rd = m.diskRead[d.id]?.v ?? [], wr = m.diskWrite[d.id]?.v ?? [], top = niceTop((rd + wr).map { $0 / 1_048_576 }, floor: 1) * 1_048_576
                title(L("Disk %@", "\(i)") + (d.volume.isEmpty ? "" : " (\(d.volume))"), d.model)
                labelled(L("Active time"), Fmt.pc(100)) { Graph(a: m.diskActive[d.id]?.v ?? [], color: W.disk) }
                labelled(L("Disk transfer rate"), Fmt.bytesRate(top)) { Graph(a: rd, b: wr, top: top, color: W.disk) }.frame(height: 120)
            } else if let n = s.nets.first(where: { $0.id == m.perf }) {
                let rx = m.netRx[n.id]?.v ?? [], tx = m.netTx[n.id]?.v ?? [], top = niceTop(rx + tx, floor: 1e5)
                title(n.wifi ? "Wi-Fi" : "Ethernet", n.name)
                labelled(L("Throughput"), Fmt.bits(top)) { Graph(a: rx, b: tx, top: top, color: W.net) }
            } else if m.perf == "gpu", let g = s.gpu {
                title("GPU", g.name)
                HStack(spacing: 12) {
                    labelled("3D", Fmt.pc(g.renderer ?? g.device)) { Graph(a: m.gpu3D.v, color: W.gpu) }
                    if let t = g.tiler { labelled(L("Geometry (Tiler)"), Fmt.pc(t)) { Graph(a: m.gpuTiler.v, color: W.gpu) } }
                }
                if g.memory != nil { labelled(L("Shared GPU memory usage"), Fmt.gb(s.mem.total)) { Graph(a: m.gpuMem.v, color: W.gpu) }.frame(height: 120) }
            } else if m.perf == "mem" {
                title(L("Memory"), Fmt.gb(s.mem.total) + (m.memKind.isEmpty ? "" : " " + m.memKind))
                labelled(L("Memory usage"), Fmt.gb(s.mem.total)) { Graph(a: m.mem.v, color: W.mem) }
                labelled(L("Memory composition"), "", axis: false) { composition(s.mem) }
            } else {
                title(L("CPU"), m.info.cpuName)
                labelled(m.coreGraphs ? L("%% utilization over %@ seconds", span) : L("% utilization"), Fmt.pc(100), axis: !m.coreGraphs) {
                    if m.coreGraphs { coreGrid } else { Graph(a: m.cpu.v, color: W.cpu) }
                }
                .contextMenu {
                    Menu(L("Change graph to")) {
                        Button(L("Overall utilization")) { m.coreGraphs = false }
                        Button(L("Logical processors")) { m.coreGraphs = true }
                    }
                    Button(L("Copy")) { m.copyPerformance(stats.left + stats.right) }
                }
            }
            if !m.summary { statsView }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var coreGrid: some View {
        let n = max(1, m.cores.count), c = max(1, Int(Double(n).squareRoot().rounded(.up)))
        return VStack(spacing: 5) {
            ForEach(0..<((n + c - 1) / c), id: \.self) { r in
                HStack(spacing: 5) {
                    ForEach(0..<c, id: \.self) { k in
                        if r * c + k < m.cores.count { Graph(a: m.cores[r * c + k].v, color: W.cpu) } else { Color.clear }
                    }
                }
            }
        }
    }

    private func composition(_ i: MemInfo) -> some View {
        GeometryReader { g in
            let t = Double(max(1, i.total))
            HStack(spacing: 0) {
                seg(Double(i.used - min(i.used, i.compressed)) / t * g.size.width, 0.45, L("In use: %@", Fmt.gb(i.used - min(i.used, i.compressed))))
                seg(Double(i.compressed) / t * g.size.width, 0.30, L("Compressed: %@", Fmt.gb(i.compressed)))
                seg(Double(i.cached) / t * g.size.width, 0.12, L("Standby (cache): %@", Fmt.gb(i.cached)))
                Color.clear.contentShape(Rectangle()).help(L("Free: %@", Fmt.gb(i.free)))
            }
        }
        .frame(height: 44)
        .overlay(Rectangle().stroke(W.mem.opacity(0.75)))
    }

    private func seg(_ w: Double, _ o: Double, _ tip: String) -> some View {
        Rectangle().fill(W.mem.opacity(o)).frame(width: max(0, w)).overlay(alignment: .trailing) { Rectangle().fill(W.mem).frame(width: 1) }.help(tip)
    }

    private var stats: (left: [(String, String)], right: [(String, String)]) {
        let s = m.snap, i = m.info
        if let d = s.disks.first(where: { $0.id == m.perf }) {
            return ([(L("Active time"), Fmt.pc(d.active)), (L("Average response time"), Fmt.n(d.latency) + " ms"), (L("Read speed"), Fmt.bytesRate(d.read)), (L("Write speed"), Fmt.bytesRate(d.write))],
                    [(L("Capacity"), Fmt.gb(d.size, 0)), (L("Formatted"), Fmt.gb(d.size, 0)), (L("System disk"), d.isSystem ? L("Yes") : L("No")), (L("Type"), d.ssd ? "SSD" : "—")])
        }
        if let n = s.nets.first(where: { $0.id == m.perf }) {
            return ([(L("Send"), Fmt.bits(n.tx * 8)), (L("Receive"), Fmt.bits(n.rx * 8))],
                    [(L("Adapter name"), n.id), (L("Connection type"), n.wifi ? "Wi-Fi" : "Ethernet"), (L("Link speed"), Fmt.bits(Double(n.linkSpeed))), (L("IPv4 address"), n.ipv4), (L("IPv6 address"), n.ipv6)])
        }
        if m.perf == "gpu", let g = s.gpu {
            return ([(L("Utilization"), Fmt.pc(g.device))] + (g.memory.map { [(L("Shared GPU memory"), "\(gbn($0))/\(Fmt.gb(s.mem.total))")] } ?? []),
                    (g.cores > 0 ? [(L("Cores"), "\(g.cores)")] : []) + [("API", "Metal")] + (g.builtIn ? [(L("Physical location"), L("Built-in"))] : []))
        }
        if m.perf == "mem" {
            return ([(L("In use (compressed)"), "\(Fmt.gb(s.mem.used)) (\(Fmt.size(s.mem.compressed)))"), (L("Available"), Fmt.gb(s.mem.available)),
                     (L("Committed"), "\(gbn(s.mem.used + s.mem.swapUsed))/\(Fmt.gb(s.mem.total + s.mem.swapTotal))"), (L("Cached"), Fmt.gb(s.mem.cached)),
                     (L("Paging file (swap)"), Fmt.size(s.mem.swapUsed)), (L("Non-paged pool"), Fmt.gb(s.mem.wired))],
                    [(L("Type"), m.memKind.isEmpty ? "—" : m.memKind), (L("Free"), Fmt.size(s.mem.free))])
        }
        var right = [(L("Base speed"), i.maxGHz.map { Fmt.n($0, 2) + " GHz" } ?? "—"), (L("Sockets"), "\(i.sockets)"), (L("Cores"), "\(i.physical)")]
        if i.pCores > 0 && i.eCores > 0 { right.append((L("Performance / Efficiency"), "\(i.pCores) / \(i.eCores)")) }
        right += [(L("Logical processors"), "\(i.logical)"), (L("Virtualization"), i.virtualization ? L("virtualization.enabled") : L("virtualization.disabled")),
                  (L("L1 cache"), Fmt.size(UInt64(i.l1))), (L("L2 cache"), Fmt.size(UInt64(i.l2)))]
        if i.l3 > 0 { right.append((L("L3 cache"), Fmt.size(UInt64(i.l3)))) }
        return ([(L("Utilization"), Fmt.pc(s.cpu)), (L("Speed"), s.ghz.map { Fmt.n($0, 2) + " GHz" } ?? "—"), (L("Processes"), Fmt.int(s.procs.count)),
                 (L("Threads"), Fmt.int(s.threads)), (L("Handles"), Fmt.int(s.handles)), (L("Up time"), Fmt.up(Date().timeIntervalSince(i.boot)))], right)
    }

    private var statsView: some View {
        let st = stats
        return HStack(alignment: .top, spacing: 28) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), alignment: .topLeading)], alignment: .leading, spacing: 10) {
                ForEach(st.left, id: \.0) { k, v in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(k).font(W.font(11)).foregroundStyle(W.dim).lineLimit(1).minimumScaleFactor(0.8)
                        Text(v).font(W.font(18)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
            }.frame(maxWidth: 420)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                ForEach(st.right, id: \.0) { k, v in
                    GridRow { Text(L("%@:", k)).foregroundStyle(W.dim); Text(v).textSelection(.enabled) }
                }
            }.font(W.font(12)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 160, alignment: .top).padding(.top, 4)
    }
}
