import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fills the stretches this machine's Tokenmeter wasn't running with what the connected machines recorded of
/// themselves then, so the Machine Room's replay (and the request log, see `FleetStore.requests`) has no hole
/// where another machine was watching all along.
///
/// A machine that shares its usage history also answers `GET /shared/room?from=&to=` with the Machine Room
/// frames it recorded of itself between two times (`SharedRoom`). When a machine comes back and finds a
/// stretch it has no frames of (`downtime`), it asks each connected machine for that stretch, keeps the
/// answers beside its own recording (`RoomRecorder.borrow`) and puts them into the gap when the frames are
/// read (`compose`). Its own frames are never changed, and frames that were filled in are never handed on.
enum RoomBackfill {
    /// How far back a stretch is asked for: as far as the replay's scrubber reaches.
    static let reach: TimeInterval = RoomReplay.span

    // MARK: When this machine wasn't recording

    /// The stretches between two of this machine's frames it wasn't recording, oldest first: the stretch before
    /// a run's first frame, and any longer than `RoomReplay.silence` once frames come at least every
    /// `RoomRecorder.heartbeat`. Older frames were only written on a change, so a quiet stretch between two of
    /// them is not taken for one Tokenmeter wasn't running.
    static func downtime(_ own: [RoomFrame]) -> [DateInterval] {
        var spans: [DateInterval] = []
        var steady = false
        for (was, frame) in zip(own, own.dropFirst()) {
            let started = frame.start == true
            if (started || steady), frame.at.timeIntervalSince(was.at) > RoomReplay.silence {
                spans.append(DateInterval(start: was.at, end: frame.at))
            }
            if started { steady = true }
        }
        return spans
    }

    /// Whether a moment (seconds since 1970) falls inside one of the stretches.
    static func covers(_ spans: [DateInterval], _ time: Double) -> Bool {
        spans.contains { $0.start.timeIntervalSince1970 < time && time < $0.end.timeIntervalSince1970 }
    }

    // MARK: Another machine's frames, named as this machine names them

    /// A connected machine's frames of itself (its plot is "here" there, its facilities "here|…") with the ids
    /// this machine's own frames give it: the address it was added under.
    static func translate(_ frames: [RoomFrame], address: String) -> [RoomFrame] {
        frames.compactMap { frame in
            var frame = frame
            frame.plots = frame.plots.filter { $0.id == "here" }.map { var plot = $0; plot.id = address; return plot }
            frame.facilities = frame.facilities.filter { $0.id.hasPrefix("here|") }.map { facility in
                var facility = facility
                facility.id = address + facility.id.dropFirst(4)
                return facility
            }
            frame.start = nil
            frame.filled = nil
            return frame.plots.isEmpty ? nil : frame
        }
    }

    // MARK: Putting them into the gaps

    /// This machine's frames with each stretch it wasn't recording filled in. A filled moment starts from this
    /// machine's last frame before the stretch with everything in it stopped (this machine wasn't recording,
    /// so nothing it watched is known), then takes each connected machine's own plot and buildings from the
    /// frame that machine had last written. A machine that had gone quiet itself by then is left stopped, and
    /// a moment no machine recorded stays a gap.
    static func compose(own: [RoomFrame], borrowed: [String: [RoomFrame]], downtime: [DateInterval]) -> [RoomFrame] {
        var frames = own
        let sources = borrowed.keys.sorted()
        for gap in downtime {
            guard let base = own.last(where: { $0.at <= gap.start }) else { continue }
            let stopped = stopped(base)
            var times: Set<Date> = []
            for address in sources {
                for frame in borrowed[address] ?? [] where frame.at > gap.start && frame.at < gap.end { times.insert(frame.at) }
            }
            // What the machines had last written stands at the start of the stretch.
            times.insert(gap.start.addingTimeInterval(1))
            for at in times.sorted() where at < gap.end {
                var moment = stopped
                moment.at = at
                var names: [String] = []
                for address in sources {
                    guard let theirs = borrowed[address]?.last(where: { $0.at <= at }) else { continue }
                    // That machine wasn't recording either by then.
                    if theirs.anythingOnline, at.timeIntervalSince(theirs.at) > RoomReplay.silence { continue }
                    if at.timeIntervalSince(theirs.at) > gap.duration + RoomReplay.silence { continue }
                    for plot in theirs.plots {
                        if let place = moment.plots.firstIndex(where: { $0.id == plot.id }) { moment.plots[place] = plot } else { moment.plots.append(plot) }
                    }
                    moment.facilities.removeAll { $0.id.hasPrefix(address + "|") }
                    moment.facilities += theirs.facilities
                    if let name = theirs.plots.first?.name, !names.contains(name) { names.append(name) }
                }
                guard !names.isEmpty else { continue }
                moment.filled = names.joined(separator: ", ")
                frames.append(moment)
            }
        }
        return frames.sorted { $0.at < $1.at }
    }

    /// A frame with every machine stopped and every building shut: what is known of a moment nobody here recorded.
    static func stopped(_ frame: RoomFrame) -> RoomFrame {
        var frame = frame
        frame.start = nil
        frame.filled = nil
        frame.plots = frame.plots.map {
            RoomFrame.Plot(id: $0.id, name: $0.name, online: false, gpu: nil, watts: nil, hottest: nil, throttling: false, memoryShare: nil)
        }
        frame.facilities = frame.facilities.map {
            RoomFrame.Facility(id: $0.id, machine: $0.machine, engine: $0.engine, state: "offline", models: [])
        }
        return frame
    }
}

// MARK: - What a machine hands the others

/// `GET /shared/room?from=&to=` (seconds since 1970): the Machine Room frames a machine recorded of itself
/// between two times, with the one standing at `from`. Only its own plot and buildings, never what it saw of
/// other machines, and never a moment it filled in itself. Answered only while Share Usage History is on.
struct SharedRoom: Codable {
    static let path = "/shared/room"
    /// Frames sent at most, the latest ones.
    static let limit = 20_000

    var schema = 1
    var host: String
    var frames: [RoomFrame]

    @MainActor static func current(from: Date, to: Date) -> SharedRoom {
        // A day before, so the frame standing at `from` is among them.
        var frames = RoomRecorder.shared.ownFrames(from: from.addingTimeInterval(-RoomReplay.span), to: to)
        if let standing = frames.lastIndex(where: { $0.at < from }), standing > 0 { frames.removeFirst(standing) }
        frames = frames.compactMap { frame in
            var frame = frame
            frame.plots = frame.plots.filter { $0.id == "here" }
            frame.facilities = frame.facilities.filter { $0.id.hasPrefix("here|") }
            frame.start = nil
            frame.filled = nil
            return frame.plots.isEmpty ? nil : frame
        }
        if frames.count > limit { frames.removeFirst(frames.count - limit) }
        return SharedRoom(host: StatusReport.machineName, frames: frames)
    }

    @MainActor static func register() {
        StatusEndpoint.shared.route("GET", path) { request in
            guard SharedHistory.isShared else {
                return .text("This machine doesn't share its usage history, and so not its Machine Room either.\n", code: 403)
            }
            var from = 0.0, to = Date().timeIntervalSince1970
            for item in request.query.split(separator: "&") {
                if item.hasPrefix("from=") { from = Double(item.dropFirst(5)) ?? from }
                if item.hasPrefix("to=") { to = Double(item.dropFirst(3)) ?? to }
            }
            guard from.isFinite, to.isFinite, to > from else { return .text("Ask for ?from=&to= in seconds since 1970.\n", code: 400) }
            let answer = current(from: Date(timeIntervalSince1970: from), to: Date(timeIntervalSince1970: to))
            return LocalResponse(body: (try? StatusReport.encode(answer)) ?? Data("{}".utf8))
        }
    }
}

// MARK: - Asking for them

/// Asks the connected machines for the stretches this one wasn't recording, once each, after they have sent
/// their history (so only machines that share it are asked). Called by `FleetStore` with each history.
@MainActor
final class RoomBackfillStore {
    static let shared = RoomBackfillStore()
    /// How long to wait before asking a machine again for a stretch it didn't answer.
    static let retry: TimeInterval = 300

    /// "address|start of the stretch": asked and answered.
    private var done: Set<String> = []
    /// "address|start": when it was last asked without an answer.
    private var tried: [String: Date] = [:]
    private var asking: Set<String> = []

    private init() {}

    func check(_ address: String, now: Date = Date()) {
        let gaps = RoomRecorder.shared.downtime(now: now).filter { $0.end > now.addingTimeInterval(-RoomBackfill.reach) }
        for gap in gaps {
            let key = "\(address)|\(Int(gap.start.timeIntervalSince1970))"
            guard !done.contains(key), !asking.contains(key) else { continue }
            if let last = tried[key], now.timeIntervalSince(last) < Self.retry { continue }
            asking.insert(key)
            let from = max(gap.start, now.addingTimeInterval(-RoomBackfill.reach))
            Task { [weak self] in
                let answer = await Self.fetch(address, from: from, to: gap.end)
                guard let self else { return }
                self.asking.remove(key)
                guard let answer, FleetStore.shared.peers.contains(where: { $0.address == address }) else {
                    self.tried[key] = Date()
                    return
                }
                self.done.insert(key)
                RoomRecorder.shared.borrow(RoomBackfill.translate(answer.frames, address: address), from: address, during: gap)
            }
        }
    }

    /// Forgets what was asked of a machine and what it sent, when it is removed.
    func forget(_ address: String) {
        done = done.filter { !$0.hasPrefix(address + "|") }
        tried = tried.filter { !$0.key.hasPrefix(address + "|") }
        RoomRecorder.shared.forget(address)
    }

    private nonisolated static func fetch(_ address: String, from: Date, to: Date) async -> SharedRoom? {
        guard let status = FleetStore.url(for: address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = SharedRoom.path
        parts.queryItems = [URLQueryItem(name: "from", value: String(format: "%.3f", from.timeIntervalSince1970)),
                            URLQueryItem(name: "to", value: String(format: "%.3f", to.timeIntervalSince1970))]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(StatusReport.machineName, forHTTPHeaderField: SharedHistory.readerHeader)
        guard let (data, response) = try? await HTTPFetch.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? StatusReport.decoder.decode(SharedRoom.self, from: data)
    }
}
