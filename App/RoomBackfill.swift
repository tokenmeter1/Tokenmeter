import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One Machine Room history for all the connected machines: each machine's replay shows every machine that
/// shares its history as that machine recorded itself, so a stretch one Tokenmeter wasn't running (or a
/// machine added only lately) is there all the same. The request log does the same for the stretches this
/// machine wasn't running (see `FleetStore.requests`).
///
/// A machine that shares its usage history also answers `GET /shared/room?from=&to=` with the Machine Room
/// frames it recorded of itself between two times (`SharedRoom`). Each machine keeps the last day of every
/// connected machine's frames beside its own recording (`RoomRecorder.borrow`), fetching only what is new,
/// and puts them together when the frames are read (`compose`). Its own frames are never changed, and only a
/// machine's own frames are ever handed on.
enum RoomBackfill {
    /// How far back a stretch is asked for: as far as the replay's scrubber reaches.
    static let reach: TimeInterval = RoomReplay.span

    // MARK: When this machine wasn't recording

    /// The stretches between two of this machine's frames it wasn't recording, oldest first: the stretch before
    /// a run's first frame, and any longer than `RoomReplay.silence` once frames come at least every
    /// `RoomRecorder.heartbeat`. Older frames were only written on a change, so a quiet stretch between two of
    /// them is not taken for one Tokenmeter wasn't running.
    static func downtime(_ own: [RoomFrame]) -> [DateInterval] {
        downtime(own.map { RoomStamp(at: $0.at, start: $0.start == true) })
    }

    /// The same from the frames' times and starts alone, as read from the file without decoding the frames.
    static func downtime(_ own: [RoomStamp]) -> [DateInterval] {
        var spans: [DateInterval] = []
        var steady = false
        for (was, frame) in zip(own, own.dropFirst()) {
            let started = frame.start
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

    // MARK: Putting them together

    /// Every machine's own recording in one timeline. At each moment any machine wrote a frame, this machine's
    /// frame stands for itself (and for any machine that doesn't share), and each connected machine that
    /// shares is drawn from its own recording: that machine was watching itself all along, while this one only
    /// saw it while both were running and connected. Where this machine wasn't recording (`downtime`, or a
    /// silence after a frame with something running, or before its first frame) it is greyed out and the
    /// moment says whose recordings fill it (`filled`). A machine whose own recording had gone quiet by then
    /// keeps what this machine saw of it, and a moment nobody recorded stays a gap.
    static func compose(own: [RoomFrame], borrowed: [String: [RoomFrame]], downtime: [DateInterval],
                        here: String = "This machine") -> [RoomFrame] {
        Array(ComposedFrames(own: own, borrowed: borrowed, downtime: downtime, here: here))
    }

    /// A frame with every machine stopped and every building shut: what is known of a moment nobody here recorded.
    static func stopped(_ frame: RoomFrame) -> RoomFrame {
        var frame = frame
        frame.start = nil
        frame.filled = nil
        frame.plots = frame.plots.map {
            RoomFrame.Plot(id: $0.id, name: $0.name, online: false, gpu: nil, watts: nil, hottest: nil, throttling: false, memoryShare: nil,
                           memoryGB: $0.memoryGB, gpus: $0.gpus?.map { PlotState.GPU(name: $0.name, vendor: $0.vendor, cores: $0.cores, coreKind: $0.coreKind) },
                           gpuCores: $0.gpuCores, gpuCoreKind: $0.gpuCoreKind,
                           cpu: $0.cpu?.map { PlotState.CoreGroup(name: $0.name, kind: $0.kind, cacheMB: $0.cacheMB, loads: $0.loads.map { _ in 0 }) })
        }
        frame.facilities = frame.facilities.map {
            RoomFrame.Facility(id: $0.id, machine: $0.machine, engine: $0.engine, state: "offline", models: [])
        }
        return frame
    }
}

// MARK: - The timeline put together, kept small

/// Every machine's own recording in one timeline (`RoomBackfill.compose`), kept as which frame of each machine
/// stood at each moment rather than as the moments themselves: a moment is put together when it is read. Kept
/// as frames, a day of three machines was over a hundred thousand copies of every machine's plot and buildings,
/// most of the background service's memory (it reached 1.7 GB on a Mac mini in a mesh of three).
struct ComposedFrames: RandomAccessCollection {
    private let own: [RoomFrame]
    private let sources: [[RoomFrame]]
    /// "<address>|", what each source's facilities are named under here.
    private let prefixes: [String]
    private let alone: RoomFrame.Plot
    /// Per moment: its time, this machine's frame standing then (-1 for none), and whether this machine was
    /// recording then; each source's frame standing then, -1 where it has none or had gone quiet, in
    /// `theirs[moment * sources.count + source]`. Empty with no sources: the moments are this machine's frames.
    private var times: [Date] = []
    private var mine: [Int32] = []
    private var recorded: [Bool] = []
    private var theirs: [Int32] = []
    /// The first moment counted, so the collection can start at the frame standing at a time.
    private var first = 0

    init(own: [RoomFrame], borrowed: [String: [RoomFrame]], downtime: [DateInterval], here: String = "This machine") {
        self.own = own
        let addresses = borrowed.keys.sorted().filter { !(borrowed[$0] ?? []).isEmpty }
        sources = addresses.map { borrowed[$0] ?? [] }
        prefixes = addresses.map { $0 + "|" }
        alone = RoomFrame.Plot(id: "here", name: here, online: false)
        guard !sources.isEmpty else { return }

        var all = own.map(\.at)
        for list in sources { all += list.map(\.at) }
        all.sort()
        var mineAt = -1, gap = 0
        var theirsAt = [Int](repeating: -1, count: sources.count)
        var standing = [Int32](repeating: -1, count: sources.count)
        var previous: Date?
        for at in all {
            if at == previous { continue }
            previous = at
            // The frame each machine had last written by then.
            while mineAt + 1 < own.count, own[mineAt + 1].at <= at { mineAt += 1 }
            var anyone = false
            for (place, list) in sources.enumerated() {
                var index = theirsAt[place]
                while index + 1 < list.count, list[index + 1].at <= at { index += 1 }
                theirsAt[place] = index
                // That machine wasn't recording itself by then.
                if index >= 0, !(list[index].anythingOnline && at.timeIntervalSince(list[index].at) > RoomReplay.silence) {
                    standing[place] = Int32(index)
                    anyone = true
                } else {
                    standing[place] = -1
                }
            }
            while gap < downtime.count, downtime[gap].end <= at { gap += 1 }
            let down = gap < downtime.count && downtime[gap].start < at
            let last = mineAt >= 0 ? own[mineAt] : nil
            let isRecorded = last.map { !down && !($0.anythingOnline && at.timeIntervalSince($0.at) > RoomReplay.silence) } ?? false
            // A moment nobody recorded is left out.
            if !isRecorded, !anyone { continue }
            times.append(at)
            mine.append(Int32(mineAt))
            recorded.append(isRecorded)
            theirs += standing
        }
    }

    var startIndex: Int { 0 }
    var endIndex: Int { (sources.isEmpty ? own.count : times.count) - first }

    /// The moments from the one standing at a time on: the last one before it, then every one after.
    func standing(at from: Date) -> ComposedFrames {
        // The first moment at or after `from`, found by time; the one before it stood then.
        var low = 0, high = endIndex
        while low < high {
            let middle = (low + high) / 2
            if at(middle) < from { low = middle + 1 } else { high = middle }
        }
        var copy = self
        if low > 1 { copy.first += low - 1 }
        return copy
    }

    /// A moment's time, without putting it together.
    func at(_ position: Int) -> Date {
        sources.isEmpty ? own[first + position].at : times[first + position]
    }

    subscript(position: Int) -> RoomFrame {
        let index = first + position
        guard !sources.isEmpty else { return own[index] }
        let at = times[index]
        let last = mine[index] >= 0 ? own[Int(mine[index])] : nil
        var moment: RoomFrame
        if recorded[index], let last {
            moment = last
        } else if let last {
            moment = RoomBackfill.stopped(last)
        } else {
            moment = RoomFrame(CampusState(at: at))
            moment.plots = [alone]
        }
        moment.at = at
        moment.start = nil
        moment.filled = nil
        var names: [String] = []
        for (place, list) in sources.enumerated() {
            let standing = Int(theirs[index * sources.count + place])
            guard standing >= 0 else { continue }
            let frame = list[standing]
            for plot in frame.plots {
                if let spot = moment.plots.firstIndex(where: { $0.id == plot.id }) { moment.plots[spot] = plot } else { moment.plots.append(plot) }
            }
            let prefix = prefixes[place]
            moment.facilities.removeAll { $0.id.hasPrefix(prefix) }
            moment.facilities += frame.facilities
            if let name = frame.plots.first?.name, !names.contains(name) { names.append(name) }
        }
        if !recorded[index] { moment.filled = names.joined(separator: ", ") }
        return moment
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
        // With the frame standing at `from`. Asked every half minute by each machine that reads this one, so
        // only the frames since `from` are read, not a day more.
        var frames = RoomRecorder.shared.ownFrames(from: from, to: to, standing: true)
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
            guard SharedHistory.isShared || MeshStore.shared.member(signing: request) != nil else {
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

/// Keeps each connected machine's own recording of the last day: the whole day the first time, then what it
/// recorded since, with each history (so only machines that share it are asked). Called by `FleetStore`.
@MainActor
final class RoomBackfillStore {
    static let shared = RoomBackfillStore()
    /// How long to wait before asking a machine again when it didn't answer (an older version, say).
    static let retry: TimeInterval = 300

    /// When each machine was last asked without an answer.
    private var tried: [String: Date] = [:]
    private var asking: Set<String> = []

    private init() {}

    func check(_ address: String, now: Date = Date()) {
        // The service fills its own recording in; the app showing it has nothing of its own to fill.
        guard !ServiceLink.isClient, !asking.contains(address) else { return }
        if let last = tried[address], now.timeIntervalSince(last) < Self.retry { return }
        let start = now.addingTimeInterval(-RoomBackfill.reach)
        // What it sent before stands; only the frames after its latest are asked for.
        let known = RoomRecorder.shared.borrowedFrames(address).last?.at
        let from = max(start, known.map { $0.addingTimeInterval(0.001) } ?? start)
        asking.insert(address)
        Task { [weak self] in
            let answer = await Self.fetch(address, from: from, to: now)
            guard let self else { return }
            self.asking.remove(address)
            guard let answer, FleetStore.shared.peers.contains(where: { $0.address == address }) else {
                self.tried[address] = Date()
                return
            }
            self.tried[address] = nil
            // The standing frame comes back with each answer; it is already kept.
            let frames = RoomBackfill.translate(answer.frames, address: address).filter { known == nil || $0.at > known! }
            RoomRecorder.shared.borrow(frames, from: address, now: now)
        }
    }

    /// Forgets what a machine sent, when it is removed.
    func forget(_ address: String) {
        tried[address] = nil
        guard !ServiceLink.isClient else { return }
        RoomRecorder.shared.forget(address)
    }

    private nonisolated static func fetch(_ address: String, from: Date, to: Date) async -> SharedRoom? {
        guard let status = FleetStore.url(for: address), var parts = URLComponents(url: status, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = SharedRoom.path
        parts.queryItems = [URLQueryItem(name: "from", value: String(format: "%.3f", from.timeIntervalSince1970)),
                            URLQueryItem(name: "to", value: String(format: "%.3f", to.timeIntervalSince1970 + 60))]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(StatusReport.machineName, forHTTPHeaderField: SharedHistory.readerHeader)
        guard let (data, response) = try? await MeshFetch.data(for: request, peer: address),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? StatusReport.decoder.decode(SharedRoom.self, from: data)
    }
}
