import SwiftUI

extension Color {
    init(_ light: UInt32, _ dark: UInt32, _ la: Double = 1, _ da: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { a in
            let d = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let h = d ? dark : light
            return NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: d ? da : la)
        })
    }
}

/// Windows 11 (Fluent) colours.
enum W {
    static let base = Color(0xF3F3F3, 0x202020)
    static let layer = Color(0xFBFBFB, 0x272727)
    static let card = Color(0xFFFFFF, 0x2D2D2D)
    static let line = Color(0x000000, 0xFFFFFF, 0.08, 0.08)
    static let text = Color(0x1A1A1A, 0xFFFFFF)
    static let dim = Color(0x5F5F5F, 0xC5C5C5)
    static let accent = Color(0x005FB8, 0x4CC2FF)
    static let onAccent = Color(0xFFFFFF, 0x000000)
    static let hover = Color(0x000000, 0xFFFFFF, 0.04, 0.06)
    static let sel = Color(0x000000, 0xFFFFFF, 0.08, 0.10)
    static let heat = Color(0x0078D4, 0x0078D4)
    static let cpu = Color(0x117DBB, 0x4CB4E7)
    static let mem = Color(0x8B12AE, 0xC060DE)
    static let disk = Color(0x4DA60C, 0x7CC848)
    static let net = Color(0xA74F01, 0xE08A3C)
    static let gpu = Color(0x3A66C4, 0x7B9CF0)
    static func font(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w) }
}

struct Col: Identifiable {
    var id: String
    var title: String
    var width: CGFloat
    var trailing = false
    var big: String?
    var heat: Double?          // 0…1
    var numeric: Bool { trailing }
}

/// Space a column title needs, so that longer languages are not truncated.
@MainActor
private enum TitleWidth {
    private static var cache: [String: CGFloat] = [:]
    static func of(_ t: String, sortable: Bool) -> CGFloat {
        let w = cache[t] ?? (t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width.rounded(.up)
        cache[t] = w
        return w + 22 + (sortable ? 14 : 0)
    }
}

struct WinTable<Row: Identifiable, Cell: View, Menu: View>: View where Row.ID == String {
    @EnvironmentObject var m: Model
    let cols: [Col]
    let rows: [Row]
    var rowHeight: CGFloat = 28
    var tall = false
    var isHeader: (Row) -> Bool = { _ in false }
    var onDouble: (Row) -> Void = { _ in }
    @ViewBuilder let cell: (Row, Col, CGFloat) -> Cell
    @ViewBuilder let menu: (Row) -> Menu

    private func setVisible(_ ids: [String]) { m.visibleIDs = ids.filter { !$0.hasPrefix("g") } }
    private func width(_ c: Col) -> CGFloat { m.widths[m.page.rawValue + c.id] ?? max(c.width, TitleWidth.of(c.title, sortable: !tall)) }

    var body: some View {
        GeometryReader { g in
            let fixed = cols.dropFirst().reduce(0) { $0 + width($1) }
            let first = max(width(cols[0]), g.size.width - fixed)
            let total = first + fixed
            ScrollView(.horizontal, showsIndicators: total > g.size.width + 1) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(cols) { c in HeaderCell(col: c, width: c.id == cols[0].id ? first : width(c), tall: tall, resizable: c.id != cols[0].id) }
                    }
                    .frame(height: tall ? 56 : 32)
                    Rectangle().fill(W.line).frame(height: 1)
                    ScrollViewReader { sv in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(rows) { r in
                                    RowView(selected: m.selection == r.id, plain: isHeader(r)) {
                                        HStack(spacing: 0) {
                                            ForEach(cols) { c in
                                                let w = c.id == cols[0].id ? first : width(c)
                                                cell(r, c, w).frame(width: w, height: rowHeight, alignment: c.trailing ? .trailing : .leading)
                                            }
                                        }
                                    }
                                    .frame(width: total, height: isHeader(r) ? 40 : rowHeight)
                                    .onTapGesture {
                                        guard !isHeader(r) else { return }
                                        m.selection = r.id
                                        if NSApp.currentEvent?.clickCount == 2 { onDouble(r) }
                                    }
                                    .contextMenu { if !isHeader(r) { menu(r) } }
                                }
                            }
                        }
                        .onChange(of: m.selection) { s in
                            if let s, m.keyboardMoved { m.keyboardMoved = false; sv.scrollTo(s) }
                        }
                        .onAppear {
                            if let s = m.selection { DispatchQueue.main.async { sv.scrollTo(s, anchor: .center) } }
                        }
                    }
                }
                .frame(width: total, height: g.size.height)
            }
        }
        .onAppear { setVisible(rows.map(\.id)) }
        .onChange(of: rows.map(\.id)) { setVisible($0) }
    }
}

private struct RowView<C: View>: View {
    let selected: Bool
    let plain: Bool
    @ViewBuilder let content: C
    @State private var hover = false
    var body: some View {
        content
            .background(plain ? .clear : selected ? W.sel : hover ? W.hover : .clear)
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(W.accent).frame(width: 3, height: 14) }
            }
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

private struct HeaderCell: View {
    @EnvironmentObject var m: Model
    let col: Col
    let width: CGFloat
    let tall: Bool
    let resizable: Bool
    @State private var hover = false
    @State private var startWidth: CGFloat?

    var body: some View {
        let sort = m.sorts[m.page]
        VStack(alignment: col.trailing ? .trailing : .leading, spacing: 1) {
            if tall {
                Image(systemName: sort?.asc == true ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7, weight: .semibold)).foregroundStyle(W.dim)
                    .opacity(sort?.col == col.id ? 1 : 0)
                    .frame(maxWidth: .infinity)
                if let b = col.big { Text(b).font(W.font(16)).monospacedDigit() } else { Text(" ").font(W.font(16)) }
            }
            HStack(spacing: 4) {
                Text(col.title).font(W.font(12)).foregroundStyle(tall ? W.dim : W.text).lineLimit(1)
                if !tall, sort?.col == col.id {
                    Image(systemName: sort!.asc ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(W.dim)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, tall ? 4 : 0)
        .frame(width: width, height: tall ? 56 : 32, alignment: col.trailing ? .trailing : .leading)
        .background(col.heat.map { W.heat.opacity(heatAlpha($0)) } ?? .clear)
        .background(hover ? W.hover : .clear)
        .overlay(alignment: .trailing) { Rectangle().fill(W.line).frame(width: 1) }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { m.sort(col.id, numeric: col.numeric) }
        .accessibilityAddTraits(.isButton)
        .overlay(alignment: .leading) {
            if resizable {
                Color.clear.frame(width: 7).contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { v in
                            let s = startWidth ?? width
                            startWidth = s
                            m.widths[m.page.rawValue + col.id] = max(50, s - v.translation.width)
                        }
                        .onEnded { _ in startWidth = nil })
            }
        }
    }
}

func heatAlpha(_ v: Double) -> Double { 0.10 + 0.62 * min(1, max(0, v)).squareRoot() }

struct HeatCell: View {
    let text: String
    let heat: Double
    var body: some View {
        Text(text).font(W.font(12)).monospacedDigit().lineLimit(1)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .background(W.heat.opacity(heatAlpha(heat)))
            .overlay(alignment: .trailing) { Rectangle().fill(W.line).frame(width: 1) }
    }
}

struct TextCell: View {
    let text: String
    var dim = false
    var trailing = false
    var body: some View {
        Text(text).font(W.font(12)).monospacedDigit().foregroundStyle(dim ? W.dim : W.text)
            .lineLimit(1).truncationMode(.middle).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
    }
}

struct ProcIcon: View {
    let image: NSImage?
    var symbol: String?
    var body: some View {
        if let image { Image(nsImage: image).resizable().frame(width: 16, height: 16) }
        else { Image(systemName: symbol ?? "macwindow").font(.system(size: 12)).foregroundStyle(W.accent).frame(width: 16, height: 16) }
    }
}
