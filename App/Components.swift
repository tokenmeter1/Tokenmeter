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
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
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
            Text(title).font(.system(size: 28, weight: .bold))
            Text(subtitle).font(.body).foregroundStyle(.secondary)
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
                Text(title).font(.title3.weight(.semibold))
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, detail: String? = nil) { self.init(title: title, detail: detail) { EmptyView() } }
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
        .font(.caption.weight(.medium)).foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
    }
}

struct Tile: View {
    let title: String, value: String?, detail: String
    init(_ title: String, _ value: String?, _ detail: String) { self.title = title; self.value = value; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(detail).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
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
                Text(value).font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Requests").font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(["Time", "Client", "Prompt", "Cache", "First", "Read/s", "Out", "Tok/s", "Step", "Finish"], id: \.self) {
                        Text($0).foregroundStyle(.secondary)
                    }
                }
                ForEach(requests) { r in
                    GridRow {
                        Text(r.time.formatted(date: .omitted, time: .standard)).gridColumnAlignment(.leading)
                        Text(r.client).lineLimit(1).gridColumnAlignment(.leading)
                        Text(r.prompt.formatted())
                        Text(String(format: "%.0f%%", r.cachePercent))
                        Text(r.prefillMs.map { $0 >= 1000 ? String(format: "%.1fs", $0 / 1000) : String(format: "%.0fms", $0) } ?? "—")
                        Text(r.promptSpeed.map { String(format: "%.0f", $0) } ?? "—")
                        Text(r.output.formatted())
                        Text(String(format: "%.1f", r.tokensPerSecond)).fontWeight(.semibold)
                        Text(r.draftYield.map { String(format: "%.2f", $0) } ?? "—")
                        Text(r.finish).gridColumnAlignment(.leading)
                    }
                }
            }.font(.caption.monospacedDigit())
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
                Label("Memory", systemImage: "memorychip").font(.headline)
                Spacer()
                Text(pressure >= 4 ? "Critical" : pressure >= 2 ? "Elevated" : "Normal")
                    .font(.caption.weight(.medium)).foregroundStyle(pressure >= 4 ? .red : pressure >= 2 ? .orange : .green)
            }
            ProgressView(value: max(0, min(1, (total - free) / total)))
                .tint(pressure >= 4 ? .red : pressure >= 2 ? .orange : .accentColor)
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.0f GB", free)).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(String(format: "available of %.0f GB", total)).foregroundStyle(.secondary)
            }
            Text(swap > 0.05 ? String(format: "%.1f GB of swap in use. Swapping slows inference sharply.", swap)
                 : "No swap in use.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(timer) { _ in
            free = SystemMemory.availableGB()
            pressure = SystemMemory.pressure()
            swap = SystemMemory.swapUsedGB()
        }
    }
}
