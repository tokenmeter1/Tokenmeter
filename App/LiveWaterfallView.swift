import SwiftUI

/// Watch live on the Mac: asks the service for the answers streaming through the Engine Proxy while the card is on
/// screen, and switches Watch live on and off. Nothing it gets is saved; closing the window stops the asking, and
/// the service switches itself off 90 s later.
@MainActor
final class LiveWatch: ObservableObject {
    static let shared = LiveWatch()
    @Published private(set) var waterfall = LiveWaterfall()
    @Published private(set) var problem: String?
    private var watchers = 0
    private var task: Task<Void, Never>?

    func appear() {
        watchers += 1
        guard task == nil else { return }
        task = Task { [weak self] in await self?.loop() }
    }

    func disappear() {
        watchers = max(0, watchers - 1)
        if watchers == 0 { task?.cancel(); task = nil }
    }

    /// Watch live (and Show text) on or off.
    func set(on: Bool, text: Bool? = nil) {
        if ServiceLink.isClient {
            var body: [String: Any] = ["on": on]
            if let text { body["text"] = text }
            problem = ServiceLink.change("POST", "/live/watch", json: body)
            if let answer = ServiceLink.request("GET", "/live/streams"), let snapshot = Self.decode(answer.body) {
                waterfall = LiveWaterfall()
                waterfall.merge(snapshot)
            }
        } else {
            waterfall = LiveWaterfall()
            waterfall.merge(LiveTap.shared.set(on: on, text: text))
        }
    }

    private func loop() async {
        while !Task.isCancelled {
            let since = waterfall.seq
            let wait = waterfall.on ? 20.0 : 5.0
            if let snapshot = await next(since: since, wait: wait) {
                problem = nil
                waterfall.merge(snapshot)
            } else {
                problem = "Tokenmeter's background service didn't answer."
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            // A switch that is off has nothing to wait for: look again now and then.
            if !waterfall.on { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        }
    }

    private func next(since: Int?, wait: Double) async -> LiveTap.Snapshot? {
        guard ServiceLink.isClient else { return await LiveTap.shared.next(since: since, wait: wait, local: true) }
        var path = "/live/streams?wait=\(Int(wait))"
        if let since { path += "&since=\(since)" }
        guard let url = ServiceLink.url(path) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: wait + 10)
        request.httpMethod = "GET"
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.decode(data)
    }

    private static func decode(_ data: Data) -> LiveTap.Snapshot? { try? JSONDecoder().decode(LiveTap.Snapshot.self, from: data) }
}

/// The Watch live card: a lane per request streaming through the Engine Proxy, its wait to start, a tick per
/// piece (thinking, answer, tool call), its freezes, and on this Mac the latest text. The same as the KDE app's
/// card; the web dashboard draws the ticks only.
struct LiveWaterfallCard: View {
    @ObservedObject private var watch = LiveWatch.shared

    static func color(_ kind: String) -> Color {
        switch kind {
        case "t": return Tone.violet
        case "x": return Tone.sky
        default: return Tone.teal
        }
    }

    var body: some View {
        let waterfall = watch.waterfall
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Watch Live").font(.sized(.headline))
                Toggle("Watch Live", isOn: Binding(get: { waterfall.on }, set: { watch.set(on: $0, text: $0 ? waterfall.text : nil) }))
                    .toggleStyle(.switch).labelsHidden()
                Text(waterfall.on ? "On · " + waterfall.switchLine() : waterfall.switchLine())
                    .font(.sized(.caption)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if waterfall.on {
                    Toggle("Show Text", isOn: Binding(get: { waterfall.text }, set: { watch.set(on: true, text: $0) }))
                        .toggleStyle(.switch).font(.sized(.caption))
                    Text("this Mac only").font(.sized(.caption)).foregroundStyle(.secondary)
                }
            }
            if let problem = watch.problem {
                Text(problem).font(.sized(.caption)).foregroundStyle(Tone.red)
            }
            if waterfall.on {
                legend
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    let lanes = waterfall.lanes(now: context.date)
                    if lanes.isEmpty {
                        Text("Nothing is streaming through an Engine Proxy right now. Requests show here as they start.")
                            .font(.sized(.callout)).foregroundStyle(.secondary).padding(.vertical, 10)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(lanes) { lane in LaneRow(lane: lane, now: context.date, showText: waterfall.textShown) }
                        }
                    }
                }
            }
            Text(waterfall.on ? "Only requests through an Engine Proxy are shown. Pieces and text live in memory for 60 s after a request ends, then they are gone."
                              : "Switch on to see each answer streaming through an Engine Proxy, piece by piece. It is kept in memory only, never saved, and turns itself off after 30 minutes or when you close the window.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { watch.appear() }
        .onDisappear { watch.disappear() }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            key(Tone.slate, "waiting to start")
            key(Self.color("t"), "thinking")
            key(Self.color("a"), "answer")
            key(Self.color("x"), "tool call")
            key(Tone.amber, "frozen")
            Text("one tick per streamed piece; a piece is not a token").foregroundStyle(.secondary)
        }
        .font(.sized(.caption))
    }

    private func key(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 9, height: 9)
            Text(title)
        }
    }
}

private struct LaneRow: View {
    let lane: LiveWaterfall.Lane
    let now: Date
    let showText: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(lane.title).font(.sized(.callout)).bold()
                    Text(lane.detail).font(.sized(.caption)).foregroundStyle(.secondary)
                }
                .frame(width: 210, alignment: .leading)
                LaneCanvas(lane: lane, now: now).frame(height: 26)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(lane.status).font(.sized(.caption)).foregroundStyle(tone)
                    Text(lane.when).font(.sized(.caption)).foregroundStyle(.secondary)
                }
                .frame(width: 190, alignment: .trailing)
            }
            if showText, !lane.tail.isEmpty {
                Text(lane.tail).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    .padding(.leading, 220)
            }
        }
        .opacity(lane.endedMs == nil ? 1 : 0.65)
    }

    private var tone: Color {
        switch lane.tone {
        case "red": return Tone.red
        case "amber": return Tone.amber
        case "green": return Tone.green
        default: return .secondary
        }
    }
}

/// One lane on the last `LiveWaterfall.window` seconds: the wait as a bar, a tick per piece, freezes in amber.
private struct LaneCanvas: View {
    let lane: LiveWaterfall.Lane
    let now: Date

    var body: some View {
        Canvas { context, size in
            let window = LiveWaterfall.window * 1000
            let startMs = lane.started.timeIntervalSince(now) * 1000
            func x(_ ms: Int) -> CGFloat { CGFloat((startMs + Double(ms) + window) / window) * size.width }
            let endMs = lane.endedMs ?? Int(-startMs)
            let wait = CGRect(x: max(0, x(0)), y: size.height / 2 - 3, width: max(0, x(lane.firstMs ?? endMs) - max(0, x(0))), height: 6)
            context.fill(Path(roundedRect: wait, cornerRadius: 3), with: .color(Tone.slate.opacity(0.6)))
            for freeze in lane.freezes {
                let rect = CGRect(x: max(0, x(freeze.ms)), y: size.height - 4, width: max(0, x(freeze.ms + freeze.length) - max(0, x(freeze.ms))), height: 3)
                context.fill(Path(rect), with: .color(Tone.amber))
            }
            for tick in lane.ticks {
                let left = x(tick.ms)
                guard left >= 0, left <= size.width else { continue }
                context.fill(Path(CGRect(x: left, y: 2, width: 2, height: size.height - 8)), with: .color(LiveWaterfallCard.color(tick.kind)))
            }
        }
    }
}
