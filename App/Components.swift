import AppKit
import Combine
import SwiftUI

/// "44.6K" for 44,573 tokens, "900" below a thousand; context sizes (multiples of 1,024) as "8K", "128K".
func shortTokens(_ count: Int) -> String {
    if count >= 1024, count % 1024 == 0 { return "\(count / 1024)K" }
    return count >= 1000 ? String(format: "%.1fK", Double(count) / 1000).replacingOccurrences(of: ".0K", with: "K") : "\(count)"
}

/// Spacing and widths shared by every page, so the layout reads as one system.
enum Metrics {
    static let column: CGFloat = 960
    static let gutter: CGFloat = 40
    static let section: CGFloat = 32
    static let cardPadding: CGFloat = 20
}

extension View {
    func card(padding: CGFloat = Metrics.cardPadding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(RoomColors.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(RoomColors.line))
    }

    /// The Machine Room's look for a whole page, sheet or panel: dark, on the navy ground, with the Room's blue for
    /// what is chosen. In the dark appearance `Tone` gives the Room's own state colours.
    func roomPage() -> some View {
        self.tint(RoomColors.blue)
            .preferredColorScheme(.dark)
            .scrollContentBackground(.hidden)
            .background(RoomColors.background)
    }
}

/// A scrolling page: one centered column with room on both sides.
struct PageScaffold<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.section) {
                PageHeader(title: title, subtitle: subtitle)
                content
            }
            .frame(maxWidth: Metrics.column, alignment: .leading)
            .padding(.horizontal, Metrics.gutter)
            .padding(.top, 28)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
    }
}

struct PageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: TextLook.pt(28), weight: .bold))
            Text(subtitle).font(.sized(.body)).foregroundStyle(.secondary)
                .frame(maxWidth: 620, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.sized(.title3).weight(.semibold))
                if let detail { Text(detail).font(.sized(.callout)).foregroundStyle(.secondary) }
            }
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, detail: String? = nil) { self.init(title: title, detail: detail) { EmptyView() } }
}

/// The cards folded down to their header, kept under `key` as their names one per line, so a card stays folded
/// across launches.
enum CollapsedCards {
    static let key = "collapsedCards"

    static func contains(_ saved: String, _ card: String) -> Bool {
        saved.split(separator: "\n").contains { $0 == card }
    }

    static func toggled(_ saved: String, _ card: String) -> String {
        var cards = saved.split(separator: "\n").map(String.init)
        if let index = cards.firstIndex(of: card) { cards.remove(at: index) } else { cards.append(card) }
        return cards.joined(separator: "\n")
    }
}

/// The − / + at a card's top right that folds it to its header and opens it again.
struct CollapseButton: View {
    let collapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: collapsed ? "plus" : "minus")
                .font(.sized(.caption).weight(.bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(collapsed ? "Expand this card" : "Collapse this card")
    }
}

struct Badge: View {
    let text: String
    var color: Color = .secondary
    var symbol: String?
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.sized(.caption).weight(.medium)).foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
    }
}

struct Tile: View {
    let title: String, value: String?, detail: String
    init(_ title: String, _ value: String?, _ detail: String) { self.title = title; self.value = value; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.sized(.caption)).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(size: TextLook.pt(22), weight: .semibold, design: .rounded)).monospacedDigit()
            Text(detail).font(.sized(.caption2)).foregroundStyle(.tertiary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CopyRow: View {
    let label: String
    let value: String?
    var placeholder = "Not loaded"
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
            if let value {
                Text(value).font(.sized(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            } else {
                Text(placeholder).foregroundStyle(.tertiary)
            }
            Spacer()
            Button { if let value { AppStore.shared.copy(value, "\(label) copied.") } } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless).help("Copy \(label)").disabled(value == nil)
        }
    }
}

/// Finished requests, with the columns of Kapitsa's Requests table.
struct RequestsTable: View {
    let requests: [RequestStat]

    /// One column: its title, how it reads a request, and whether it leads (left-aligned) or is the bold one.
    private struct Column: Identifiable {
        let id: String
        var leading = false
        var bold = false
        let value: (RequestStat) -> String
    }

    private static func time(_ milliseconds: Double?) -> String {
        milliseconds.map { $0 >= 1000 ? String(format: "%.1fs", $0 / 1000) : String(format: "%.0fms", $0) } ?? "—"
    }

    /// The columns every engine fills, and the ones only some do, shown when any request has them.
    private var columns: [Column] {
        var columns = [
            Column(id: "Time", leading: true) { $0.time.formatted(date: .omitted, time: .standard) },
            Column(id: "Client", leading: true) { $0.client },
            Column(id: "Prompt") { $0.prompt.formatted() },
            Column(id: "Cache") { String(format: "%.0f%%", $0.cachePercent) },
            Column(id: "First") { Self.time($0.firstTokenMs ?? $0.prefillMs) },
            Column(id: "Read/s") { r in r.promptSpeed.map { String(format: "%.0f", $0) } ?? "—" },
            Column(id: "Out") { $0.output.formatted() },
            Column(id: "Tok/s", bold: true) { String(format: "%.1f", $0.tokensPerSecond) },
        ]
        if requests.contains(where: { $0.totalMs != nil }) { columns.append(Column(id: "Took") { Self.time($0.totalMs) }) }
        if requests.contains(where: { $0.draftYield != nil }) {
            columns.append(Column(id: "Step") { r in r.draftYield.map { String(format: "%.2f", $0) } ?? "—" })
        }
        if requests.contains(where: { $0.acceptance != nil }) {
            columns.append(Column(id: "Accept") { r in r.acceptance.map { String(format: "%.0f%%", $0 * 100) } ?? "—" })
        }
        if requests.contains(where: { ($0.toolCalls ?? 0) > 0 }) {
            columns.append(Column(id: "Tools") { r in r.toolCalls.map { "\($0)" } ?? "—" })
        }
        if requests.contains(where: { $0.messages != nil }) {
            columns.append(Column(id: "Msgs") { r in r.messages.map { "\($0)" } ?? "—" })
        }
        if requests.contains(where: { $0.thinkingTokens != nil }) {
            columns.append(Column(id: "Think") { r in r.thinkingTokens.map { $0.formatted() } ?? "—" })
        }
        columns.append(Column(id: "Finish", leading: true) { $0.finish })
        if requests.contains(where: { $0.session != nil }) {
            columns.append(Column(id: "Session", leading: true) { $0.session ?? "—" })
        }
        return columns
    }

    var body: some View {
        let columns = self.columns
        VStack(alignment: .leading, spacing: 8) {
            Text("Requests").font(.sized(.headline))
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        ForEach(columns) { column in
                            Text(column.id).foregroundStyle(.secondary).gridColumnAlignment(column.leading ? .leading : .trailing)
                        }
                    }
                    ForEach(requests) { request in
                        GridRow {
                            ForEach(columns) { column in
                                Text(column.value(request)).fontWeight(column.bold ? .semibold : .regular).lineLimit(1)
                            }
                        }
                    }
                }.font(.sized(.caption).monospacedDigit())
            }
        }
    }
}

struct MemoryGauge: View {
    @State private var free = SystemMemory.availableGB()
    @State private var pressure = SystemMemory.pressure()
    @State private var swap = SystemMemory.swapUsedGB()
    let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        let total = SystemMemory.totalGB
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Memory", systemImage: "memorychip").font(.sized(.headline))
                Spacer()
                Text(pressure >= 4 ? "Critical" : pressure >= 2 ? "Elevated" : "Normal")
                    .font(.sized(.caption).weight(.medium)).foregroundStyle(pressure >= 4 ? Tone.red : pressure >= 2 ? Tone.amber : Tone.green)
            }
            ProgressView(value: max(0, min(1, (total - free) / total)))
                .tint(pressure >= 4 ? Tone.red : pressure >= 2 ? Tone.amber : Tone.pink)
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.0f GB", free)).font(.system(size: TextLook.pt(26), weight: .semibold, design: .rounded)).monospacedDigit()
                Text(String(format: "available of %.0f GB", total)).foregroundStyle(.secondary)
            }
            Text(swap > 0.05 ? String(format: "%.1f GB of swap in use. Swapping slows inference sharply.", swap)
                 : "No swap in use.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(timer) { _ in
            free = SystemMemory.availableGB()
            pressure = SystemMemory.pressure()
            swap = SystemMemory.swapUsedGB()
        }
    }
}
