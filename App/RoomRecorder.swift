import Foundation
#if canImport(Combine)
import Combine
#endif

/// One moment of the campus, small enough to keep: what each facility was doing and what each machine was
/// like. Written only when something changed (and once every five minutes while anything is online), so the
/// Machine Room can be replayed later. The queue, the busy desks, the models loaded and whether a server was
/// answering are nowhere else in Tokenmeter's history, which is why this exists.
struct RoomFrame: Codable, Equatable {
    struct Facility: Codable, Equatable {
        var id: String
        var machine: String
        var engine: String
        /// "online", "loading", "stopping", "offline" or "failed".
        var state: String
        var models: [String] = []
        /// Each left out when the engine didn't report it, so a replay shows the same gaps as the live room.
        var active: Int?
        var desks: Int?
        var waiting: Int?
        var served: Int?
        var tps: Double?
        /// The memory the model holds, in GB. Recorded since the replay came in, so older frames have none.
        var memory: Double?
    }

    struct Plot: Codable, Equatable {
        var id: String
        var name: String
        var online: Bool
        var gpu: Double?
        var watts: Double?
        var hottest: Double?
        var throttling = false
        /// How much of the machine's memory is in use, 0 to 1. Recorded since the replay came in.
        var memoryShare: Double?
        /// The machine's memory in GB, for the trees on its plot. Missing from frames written before it was kept.
        var memoryGB: Double? = nil
        /// Each graphics card's load, where the machine reports them one by one. Missing from older frames.
        var gpus: [PlotState.GPU]? = nil
        /// The GPU's cores where the cards aren't listed, and each processor core's load in its group (whole
        /// percents), for the solar panels and wind turbines. Missing from older frames.
        var gpuCores: Int? = nil
        var gpuCoreKind: String? = nil
        var cpu: [PlotState.CoreGroup]? = nil
    }

    var at: Date
    var plots: [Plot] = []
    var facilities: [Facility] = []
    /// True on the first frame Tokenmeter wrote after it started, so the stretch before it is known to be one
    /// it wasn't running. Missing from frames written before backfilling came in.
    var start: Bool?
    /// Set on a moment this machine didn't record itself but put together from what connected machines
    /// recorded of themselves then (`RoomBackfill`): their names, "Studio, Forge". Never written to the file.
    var filled: String?
    /// The MCP servers on each machine, with the calls running then; none of the hour's figures. Missing from
    /// frames written before 0.8.5 and where no agent sent its servers.
    var tools: [MCPTools.Site]?

    init(_ state: CampusState) {
        at = state.at
        tools = state.tools.map { sites in
            sites.map { site in
                MCPTools.Site(plot: site.plot, servers: site.servers.map {
                    MCPTools.Site.Server(name: $0.name, detail: $0.detail, agents: $0.agents, running: $0.running, from: $0.from)
                })
            }
        }
        plots = state.plots.map {
            Plot(id: $0.id, name: $0.name, online: $0.online, gpu: $0.gpuPercent.value, watts: $0.watts.value,
                 hottest: $0.hottestCelsius.value, throttling: $0.throttling,
                 memoryShare: $0.memoryUsedShare.known ? $0.memoryUsedShare.value : nil, memoryGB: $0.memoryTotalGB, gpus: $0.gpus,
                 gpuCores: $0.gpuCores, gpuCoreKind: $0.gpuCoreKind,
                 cpu: $0.cpu?.map { group in
                     var group = group
                     group.loads = group.loads.map { $0.rounded() }
                     return group
                 })
        }
        facilities = state.facilities.map { facility in
            Facility(id: facility.id, machine: facility.machine, engine: facility.engine, state: facility.connection,
                     models: facility.modules.map(\.model),
                     active: facility.active.known ? facility.active.value : nil,
                     desks: facility.desks.known ? facility.desks.value : nil,
                     waiting: facility.waiting.known ? facility.waiting.value : nil,
                     served: facility.served.known ? facility.served.value : nil,
                     tps: facility.throughput.known ? facility.throughput.value : nil,
                     memory: facility.memoryGB.known ? facility.memoryGB.value : nil)
        }
    }

    /// Whether anything is running: without that, nothing is recorded between changes.
    var anythingOnline: Bool { facilities.contains { $0.state == "online" || $0.state == "loading" } }

    /// Whether this moment is worth a frame of its own next to `other`: anything counted changed, or the speed
    /// moved by more than a few tokens a second. Speeds move at every poll, so comparing them exactly would
    /// write a frame every two seconds and fill the history with noise.
    func differs(from other: RoomFrame) -> Bool {
        guard plots.count == other.plots.count, facilities.count == other.facilities.count, tools == other.tools else { return true }
        for (plot, was) in zip(plots, other.plots) {
            if plot.id != was.id || plot.online != was.online || plot.throttling != was.throttling { return true }
            if Self.step(plot.gpu, 10) != Self.step(was.gpu, 10) { return true }
            if Self.step(plot.watts, 10) != Self.step(was.watts, 10) { return true }
            if Self.step(plot.hottest, 5) != Self.step(was.hottest, 5) { return true }
            if Self.step(plot.memoryShare, 0.1) != Self.step(was.memoryShare, 0.1) { return true }
            if (plot.gpus ?? []).count != (was.gpus ?? []).count { return true }
            let cores = (plot.cpu ?? []).flatMap(\.loads), before = (was.cpu ?? []).flatMap(\.loads)
            if cores.count != before.count { return true }
            for (core, old) in zip(cores, before) where Self.step(core, 20) != Self.step(old, 20) { return true }
            for (card, old) in zip(plot.gpus ?? [], was.gpus ?? []) where Self.step(card.percent, 10) != Self.step(old.percent, 10) {
                return true
            }
        }
        for (facility, was) in zip(facilities, other.facilities) {
            if facility.id != was.id || facility.state != was.state || facility.models != was.models { return true }
            if facility.active != was.active || facility.desks != was.desks { return true }
            if facility.waiting != was.waiting || facility.served != was.served { return true }
            if Self.step(facility.tps, 5) != Self.step(was.tps, 5) { return true }
            if Self.step(facility.memory, 1) != Self.step(was.memory, 1) { return true }
        }
        return false
    }

    /// A figure rounded to a step, so small moves don't count as a change. Nil stays nil, which does.
    private static func step(_ value: Double?, _ step: Double) -> Double? {
        value.map { ($0 / step).rounded() * step }
    }
}

/// Makes frames that repeat what earlier ones held share it: the same machine name, model list, buildings or
/// processor loads are kept once instead of once per frame. Frames come every few seconds and mostly repeat
/// the one before, and each decoded frame otherwise had its own copy of every name in it (800,000 strings in a
/// Mac mini's service that kept a day of three machines).
struct RoomFrameInterner {
    private var strings: [String: String] = [:]
    private var lists: [[String]: [String]] = [:]
    private var loads: [[Double]: [Double]] = [:]
    private var groups: [[PlotState.CoreGroup]: [PlotState.CoreGroup]] = [:]
    private var cards: [[PlotState.GPU]: [PlotState.GPU]] = [:]
    /// Entries kept per kind at most; past it the kind starts again, so a long run doesn't keep every value.
    static let limit = 20_000

    private static func shared<Value: Hashable>(_ value: Value, in table: inout [Value: Value]) -> Value {
        if let kept = table[value] { return kept }
        if table.count >= limit { table.removeAll(keepingCapacity: true) }
        table[value] = value
        return value
    }

    mutating func string(_ value: String) -> String {
        // Up to 15 bytes a string is held in place, with nothing to share.
        value.utf8.count <= 15 ? value : Self.shared(value, in: &strings)
    }

    mutating func frame(_ frame: RoomFrame) -> RoomFrame {
        var frame = frame
        frame.plots = frame.plots.map { plot in
            var plot = plot
            plot.id = string(plot.id)
            plot.name = string(plot.name)
            if let kind = plot.gpuCoreKind { plot.gpuCoreKind = string(kind) }
            if let gpus = plot.gpus {
                plot.gpus = Self.shared(gpus.map { card in
                    var card = card
                    card.name = card.name.map { string($0) }
                    card.vendor = card.vendor.map { string($0) }
                    card.coreKind = card.coreKind.map { string($0) }
                    return card
                }, in: &cards)
            }
            if let cpu = plot.cpu {
                plot.cpu = Self.shared(cpu.map { group in
                    var group = group
                    group.name = string(group.name)
                    group.kind = string(group.kind)
                    group.loads = Self.shared(group.loads, in: &loads)
                    return group
                }, in: &groups)
            }
            return plot
        }
        frame.facilities = frame.facilities.map { facility in
            var facility = facility
            facility.id = string(facility.id)
            facility.machine = string(facility.machine)
            facility.engine = string(facility.engine)
            facility.state = string(facility.state)
            facility.models = Self.shared(facility.models.map { string($0) }, in: &lists)
            return facility
        }
        return frame
    }
}

/// A frame's time and whether it was a run's first, which is all `RoomBackfill.downtime` reads.
struct RoomStamp: Equatable {
    var at: Date
    var start: Bool
}

// MARK: - The recorder

/// Keeps the campus's history: a frame whenever the room changed. The live room never reads it; the replay
/// (which feeds the recorded frames back through the same event step) does. What the connected machines
/// recorded of themselves while this one wasn't running is kept beside it (`borrowed`) and put into the gaps
/// when the frames are read.
@MainActor
final class RoomRecorder: ObservableObject {
    static let shared = RoomRecorder()
    nonisolated static let keepDays = 14
    /// Frames kept in the file at most; the oldest go first.
    nonisolated static let limit = 120_000
    /// Frames kept in memory, so a replay of the last few hours needs no file read.
    static let memorySpan: TimeInterval = 6 * 3600
    /// A frame at least this often even when nothing changed, so a replay knows the room was still there and
    /// a longer stretch without one means Tokenmeter wasn't running (`RoomBackfill.downtime`).
    static let heartbeat: TimeInterval = 300

    /// The last few hours, oldest first.
    @Published private(set) var recent: [RoomFrame] = []
    /// Shares what the frames kept in memory repeat (`RoomFrameInterner`).
    private var interner = RoomFrameInterner()
    private var lastWritten: RoomFrame?
    private var unsaved: [RoomFrame] = []
    private var pendingSave: Task<Void, Never>?

    private static var url: URL { AppPaths.support.appendingPathComponent("room-history.jsonl") }
    private static let writer = DispatchQueue(label: "tokenmeter.room.save", qos: .utility)

    private init() {}

    /// Records this moment if it is worth a frame. Called at every poll, from `EngineMonitor`, so the history
    /// is kept whether or not the Machine Room is open.
    func record(_ state: CampusState, now: Date = Date()) {
        // Shown from the background service, which records the frames.
        guard !ServiceLink.isClient else { return }
        var frame = interner.frame(RoomFrame(state))
        guard !frame.facilities.isEmpty || !frame.plots.isEmpty else { return }
        if let last = lastWritten {
            let due = now.timeIntervalSince(last.at) >= Self.heartbeat
            guard frame.differs(from: last) || due else { return }
            // Nothing written for a long while (the machine slept): a stretch to fill, worked out again.
            if now.timeIntervalSince(last.at) > RoomReplay.silence { downtimeFound = nil }
        } else {
            frame.start = true
        }
        lastWritten = frame
        recent.append(frame)
        if let first = recent.firstIndex(where: { frame.at.timeIntervalSince($0.at) <= Self.memorySpan }), first > 0 {
            recent.removeFirst(first)
        }
        unsaved.append(frame)
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            self?.flush(wait: false)
        }
    }

    /// Writes what hasn't been saved yet. Called from the recorder itself every ten seconds, and when the app
    /// or the service stops.
    func flush(wait: Bool) {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        // Stopping: the other machines' frames kept since the last write go too.
        if wait { saveBorrowed(wait: true) }
        pendingSave?.cancel()
        pendingSave = nil
        let frames = unsaved
        unsaved = []
        guard !frames.isEmpty else { return }
        let url = Self.url
        if wait {
            Self.writer.sync { Self.append(frames, to: url) }
        } else {
            Self.writer.async { Self.append(frames, to: url) }
        }
    }

    /// The frames between two times, oldest first, with the stretches this machine wasn't running filled in
    /// from what the connected machines recorded then, where they did (`RoomBackfill.compose`).
    func frames(from: Date, to: Date = Date()) -> [RoomFrame] {
        let all = combined(ownFrames(from: from, to: to))
        return all.indices.filter { all.at($0) >= from && all.at($0) <= to }.map { all[$0] }
    }

    /// This machine's frames put together with the connected machines' own recordings (`RoomBackfill.compose`),
    /// each moment put together only when it is read.
    func combined(_ own: [RoomFrame]) -> ComposedFrames {
        loadBorrowed()
        guard !borrowed.isEmpty else { return ComposedFrames(own: own, borrowed: [:], downtime: []) }
        return ComposedFrames(own: own, borrowed: borrowed, downtime: downtime(), here: StatusReport.machineName)
    }

    /// The frames this machine wrote itself between two times, oldest first: from memory when the span is
    /// recent, else from the end of the file back to `from`. With `standing`, the last frame before `from` comes
    /// first too, since it still stood when the span began.
    func ownFrames(from: Date, to: Date = Date(), standing: Bool = false) -> [RoomFrame] {
        let inMemory = recent.filter { $0.at >= from && $0.at <= to }
        if let earliest = recent.first?.at, standing ? from > earliest : from >= earliest {
            guard standing, let before = recent.last(where: { $0.at < from }) else { return inMemory }
            return [before] + inMemory
        }
        flush(wait: true)
        let saved = Self.read(Self.url, from: from).filter { (standing || $0.at >= from) && $0.at <= to }
        let latest = saved.last?.at ?? .distantPast
        return saved + inMemory.filter { $0.at > latest }
    }

    /// The oldest frame's time, so a replay knows how far back it can go; nil when nothing is recorded.
    func earliest() -> Date? {
        flush(wait: true)
        return Self.firstTime(Self.url) ?? recent.first?.at
    }

    // MARK: The stretches it wasn't running

    private var downtimeFound: [DateInterval]?

    /// When Tokenmeter wasn't running here over the days the history keeps, oldest first. Worked out once a
    /// run, after its first frame: the stretches only change when Tokenmeter starts again.
    func downtime(now: Date = Date()) -> [DateInterval] {
        if let downtimeFound { return downtimeFound }
        guard lastWritten != nil else { return [] }
        // Only the times and the starts count, read without decoding the frames: two weeks of them can be
        // a hundred thousand lines.
        flush(wait: true)
        let from = now.addingTimeInterval(-Double(Self.keepDays) * 86_400)
        let saved = Self.stamps(Self.url).filter { $0.at >= from && $0.at <= now }
        let latest = saved.last?.at ?? .distantPast
        let stamps = saved + recent.filter { $0.at > latest && $0.at <= now }.map { RoomStamp(at: $0.at, start: $0.start == true) }
        let found = RoomBackfill.downtime(stamps)
        downtimeFound = found
        return found
    }

    // MARK: Other machines' frames

    /// What each connected machine recorded of itself while this one wasn't running, by the address it was
    /// added under, oldest first, already named the way this machine names it (`RoomBackfill.translate`).
    private(set) var borrowed: [String: [RoomFrame]] = [:]
    /// Changes when `borrowed` does, so a replay that has read the frames reads them again.
    private(set) var borrowedVersion = 0
    private var borrowedLoaded = false
    /// One frame a line, with the machine's address: new frames are added to the end, and the whole file is
    /// written again only now and then (`borrowedRewriteEvery`), a frame at a time. The file before this kept
    /// everything as one JSON object, written whole every five minutes: encoding two days of two machines'
    /// frames at once briefly took hundreds of megabytes.
    nonisolated static var borrowedURL: URL { AppPaths.support.appendingPathComponent("room-borrowed.jsonl") }
    /// Where versions before 0.8.8 kept them; read once and then replaced by `borrowedURL`.
    nonisolated static var oldBorrowedURL: URL { AppPaths.support.appendingPathComponent("room-borrowed.json") }

    /// A line of the file.
    struct BorrowedLine: Codable {
        var address: String
        var frame: RoomFrame
    }

    /// How long another machine's frames are kept: the replay's day, with the frame standing at its start
    /// however old that is.
    nonisolated static let borrowedSpan: TimeInterval = RoomReplay.span

    /// A connected machine's frames as kept, oldest first.
    func borrowedFrames(_ address: String) -> [RoomFrame] {
        loadBorrowed()
        return borrowed[address] ?? []
    }

    /// Frames older than `borrowedSpan`, but for the one standing at its start, from a list in time order.
    nonisolated static func trimmed(_ frames: [RoomFrame], now: Date) -> [RoomFrame] {
        let earliest = now.addingTimeInterval(-borrowedSpan)
        guard let standing = frames.lastIndex(where: { $0.at < earliest }), standing > 0 else { return frames }
        return Array(frames[standing...])
    }

    /// Adds a machine's newer frames to those it sent before, dropping what is older than `borrowedSpan`. A
    /// machine is asked for what came after its latest frame every half minute, so only those are added; they
    /// are written at most every `borrowedSaveEvery` (and when the service stops). Comparing, sorting and
    /// writing a day of every machine's frames at each ask kept a third of the service busy.
    func borrow(_ frames: [RoomFrame], from address: String, now: Date = Date()) {
        loadBorrowed()
        var kept = borrowed[address] ?? []
        let latest = kept.last?.at ?? .distantPast
        var newer = frames.filter { $0.at > latest }.map { interner.frame($0) }
        newer.sort { $0.at < $1.at }
        kept += newer
        let before = kept.count
        kept = Self.trimmed(kept, now: now)
        let dropped = kept.count < before
        guard !newer.isEmpty || dropped else { return }
        borrowed[address] = kept.isEmpty ? nil : kept
        borrowedVersion += 1
        borrowedPending += newer.map { BorrowedLine(address: address, frame: $0) }
        if dropped { borrowedStale = true }
        guard now.timeIntervalSince(borrowedSaved) >= Self.borrowedSaveEvery || now < borrowedSaved else { return }
        saveBorrowed(now: now)
    }

    /// How often the other machines' new frames are written while they keep coming.
    static let borrowedSaveEvery: TimeInterval = 300
    /// How often the file is written again without the frames that were dropped since.
    static let borrowedRewriteEvery: TimeInterval = 3600
    private var borrowedSaved = Date.distantPast
    private var borrowedRewritten = Date.distantPast
    /// Frames added since the last write, to go at the end of the file.
    private var borrowedPending: [BorrowedLine] = []
    /// Frames were dropped since the file was last written whole.
    private var borrowedStale = false
    /// A machine was forgotten, or the frames came from the old file: the file is written whole at the next save.
    private var borrowedRewrite = false

    /// Writes the other machines' new frames, and the whole file again when it is due.
    func saveBorrowed(now: Date = Date(), wait: Bool = false) {
        let rewrite = borrowedRewrite || (borrowedStale && (now.timeIntervalSince(borrowedRewritten) >= Self.borrowedRewriteEvery || now < borrowedRewritten))
        guard rewrite || !borrowedPending.isEmpty else { return }
        borrowedSaved = now
        let url = Self.borrowedURL, old = Self.oldBorrowedURL
        let write: @Sendable () -> Void
        if rewrite {
            borrowedRewrite = false
            borrowedStale = false
            borrowedRewritten = now
            borrowedPending = []
            let all = borrowed
            write = {
                let lines = all.keys.sorted().flatMap { address in (all[address] ?? []).lazy.map { BorrowedLine(address: address, frame: $0) } }
                Self.writeBorrowed(lines, to: url, whole: true)
                try? FileManager.default.removeItem(at: old)
            }
        } else {
            let lines = borrowedPending
            borrowedPending = []
            write = { Self.writeBorrowed(lines, to: url, whole: false) }
        }
        if wait { Self.writer.sync(execute: write) } else { Self.writer.async(execute: write) }
    }

    /// Writes lines a megabyte or so at a time: at the end of the file, or (`whole`) as the whole file, put in
    /// place once it is all written.
    nonisolated static func writeBorrowed(_ lines: [BorrowedLine], to url: URL, whole: Bool) {
        let target = whole ? url.appendingPathExtension("new") : url
        if whole || !FileManager.default.fileExists(atPath: target.path) {
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { return }
        }
        guard let handle = try? FileHandle(forWritingTo: target) else { return }
        _ = try? handle.seekToEnd()
        let encoder = StatusReport.encoder
        var chunk = Data()
        for line in lines {
            guard let data = try? encoder.encode(line) else { continue }
            chunk.append(data)
            chunk.append(UInt8(ascii: "\n"))
            if chunk.count >= 1_000_000 {
                try? handle.write(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        if !chunk.isEmpty { try? handle.write(contentsOf: chunk) }
        try? handle.close()
        if whole { _ = rename(target.path, url.path) }
    }

    /// Forgets a machine's frames, when it is removed.
    func forget(_ address: String) {
        loadBorrowed()
        guard borrowed.removeValue(forKey: address) != nil else { return }
        borrowedVersion += 1
        borrowedRewrite = true
        saveBorrowed()
    }

    /// The other machines' frames as written, by address, oldest first, sharing what they repeat; the file
    /// before 0.8.5 when there is no other.
    nonisolated static func readBorrowed(now: Date = Date(), from url: URL = borrowedURL,
                                         old oldURL: URL = oldBorrowedURL) -> (frames: [String: [RoomFrame]], old: Bool) {
        let decoder = StatusReport.decoder
        var interner = RoomFrameInterner()
        if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            var found: [String: [RoomFrame]] = [:]
            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let read = try? decoder.decode(BorrowedLine.self, from: Data(line)) else { continue }
                found[read.address, default: []].append(interner.frame(read.frame))
            }
            return (found.mapValues { frames in
                // Written in order, but a machine's frames can be there twice after a write was cut short.
                var seen = Set<Date>()
                return trimmed(frames.sorted { $0.at < $1.at }.filter { seen.insert($0.at).inserted }, now: now)
            }.filter { !$0.value.isEmpty }, false)
        }
        guard let data = try? Data(contentsOf: oldURL),
              let saved = try? decoder.decode([String: [RoomFrame]].self, from: data) else { return ([:], false) }
        return (saved.mapValues { trimmed($0.sorted { $0.at < $1.at }.map { interner.frame($0) }, now: now) }.filter { !$0.value.isEmpty }, true)
    }

    private func loadBorrowed() {
        guard !borrowedLoaded else { return }
        borrowedLoaded = true
        let read = Self.readBorrowed()
        borrowed = read.frames
        if read.old { borrowedRewrite = true }
    }

    // MARK: The file

    /// How often the file is cut back to `keepDays` and `limit` at most. Cutting reads the whole file, which
    /// holds up to `limit` frames: done after every save (every ten seconds), it kept a core busy.
    nonisolated static let pruneEvery: TimeInterval = 3600
    /// When the file was last cut back; only touched on `writer`.
    nonisolated(unsafe) private static var lastPrune = Date.distantPast

    private nonisolated static func append(_ frames: [RoomFrame], to url: URL) {
        let encoder = StatusReport.encoder
        var data = Data()
        for frame in frames {
            guard let line = try? encoder.encode(frame) else { continue }
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        guard !data.isEmpty else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
        let now = Date()
        guard now.timeIntervalSince(lastPrune) >= pruneEvery else { return }
        lastPrune = now
        prune(url, now: now)
    }

    /// Drops frames past `keepDays` or over the limit, rewriting the file when it did. The frames are in the
    /// order they were written, so only the front goes, found by the lines' times; nothing is decoded again.
    private nonisolated static func prune(_ url: URL, now: Date) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int, size > 2_000_000,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let keep = keptStart(data, earliest: now.addingTimeInterval(-Double(keepDays) * 86_400), limit: limit),
              keep > data.startIndex else { return }
        try? Data(data[keep...]).write(to: url, options: .atomic)
    }

    /// Where the lines to keep begin in a saved file: after the ones older than `earliest` at its front and
    /// after enough more to leave `limit`; nil when the file is empty.
    nonisolated static func keptStart(_ data: Data, earliest: Date, limit: Int) -> Data.Index? {
        let lines = data.split(separator: UInt8(ascii: "\n"))
        guard !lines.isEmpty else { return nil }
        var first = max(0, lines.count - limit)
        let parser = ISO8601DateFormatter()
        while first < lines.count {
            // A line that can't be read goes too, as it would have when every frame was decoded.
            guard let time = time(of: lines[first], parser) ?? (try? StatusReport.decoder.decode(RoomFrame.self, from: Data(lines[first])))?.at,
                  time >= earliest else { first += 1; continue }
            break
        }
        return first < lines.count ? lines[first].startIndex : data.endIndex
    }

    /// A saved line's time without decoding the frame: the encoder sorts the keys, so every line begins
    /// `{"at":"2026-11-23T18:01:45Z",`. Nil for a line that doesn't.
    nonisolated static func time(of line: Data.SubSequence, _ parser: ISO8601DateFormatter) -> Date? {
        let head = Array("{\"at\":\"".utf8)
        guard line.count > head.count + 10, line.starts(with: head) else { return nil }
        let start = line.index(line.startIndex, offsetBy: head.count)
        guard let end = line[start...].prefix(40).firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return parser.date(from: String(decoding: line[start..<end], as: UTF8.self))
    }

    /// The saved frames from `from` on (all of them without it), oldest first, with the last one before `from`.
    /// Read from the end back, decoding only the frames asked for.
    nonisolated static func frames(in data: Data, from: Date?) -> [RoomFrame] {
        let decoder = StatusReport.decoder
        let parser = ISO8601DateFormatter()
        var interner = RoomFrameInterner()
        var frames: [RoomFrame] = []
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            if let from, let time = time(of: line, parser), time < from {
                // The frame standing at `from`; everything before it is older still.
                if let frame = try? decoder.decode(RoomFrame.self, from: Data(line)) { frames.append(interner.frame(frame)) }
                break
            }
            guard let frame = try? decoder.decode(RoomFrame.self, from: Data(line)) else { continue }
            frames.append(interner.frame(frame))
            if let from, frame.at < from { break }
        }
        return frames.sorted { $0.at < $1.at }
    }

    private nonisolated static func read(_ url: URL, from: Date? = nil) -> [RoomFrame] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return frames(in: data, from: from)
    }

    /// Every saved frame's stamp, oldest first, read from the lines without decoding the frames: `start`
    /// sorts last of the keys written, so a run's first frame ends `"start":true}`.
    nonisolated static func stamps(in data: Data) -> [RoomStamp] {
        let parser = ISO8601DateFormatter()
        let tail = Array("\"start\":true}".utf8)
        var stamps: [RoomStamp] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            if let time = time(of: line, parser) {
                stamps.append(RoomStamp(at: time, start: line.count >= tail.count && line.suffix(tail.count).elementsEqual(tail)))
            } else if let frame = try? StatusReport.decoder.decode(RoomFrame.self, from: Data(line)) {
                stamps.append(RoomStamp(at: frame.at, start: frame.start == true))
            }
        }
        return stamps.sorted { $0.at < $1.at }
    }

    private nonisolated static func stamps(_ url: URL) -> [RoomStamp] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return stamps(in: data)
    }

    /// The first saved frame's time, from the file's first line.
    private nonisolated static func firstTime(_ url: URL) -> Date? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return stamps(in: Data(data.prefix(while: { $0 != UInt8(ascii: "\n") }))).first?.at
    }
}

// MARK: - The campus as it is now

/// Holds the campus between polls: it builds the facilities from what the engines reported, works out what
/// happened since the poll before, keeps the activity feed, and hands each moment to the recorder. Both the
/// Mac app's Machine Room and the Linux service's `/room/campus` read it, so they draw the same thing.
@MainActor
final class CampusStore: ObservableObject {
    static let shared = CampusStore()
    /// Where the user's own concurrency numbers are kept, by endpoint ("127.0.0.1:8080"). The engine editor
    /// writes them; until it does, the desk count falls back to what the engine or the room has seen.
    static let concurrencyKey = "facilityConcurrency"

    @Published private(set) var state = CampusState(at: Date())
    /// The latest events, newest last, for the activity feed.
    @Published private(set) var feed: [RoomEvent] = []
    /// The most requests each facility has been seen answering at once, for engines that never report a limit.
    private var peaks: [String: Int] = [:]

    private init() {}

    /// Builds the campus from this machine's report and the connected machines'.
    @discardableResult
    func refresh(here: StatusReport, others: [(id: String, report: StatusReport, online: Bool)],
                 configured: [String: Int] = [:], now: Date = Date()) -> CampusState {
        let previous = state.facilities.isEmpty && state.plots.isEmpty ? nil : state
        let before = Dictionary(state.facilities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var campus = CampusState(at: now)
        campus.plots = [Facility.plot(here, id: "here", remote: false, now: now)]
        campus.facilities = Facility.facilities(here, machineID: "here", previous: before, peaks: peaks,
                                                configured: configuredDesks(here, "here", configured), now: now)
        for other in others {
            var plot = Facility.plot(other.report, id: other.id, remote: true, online: other.online, now: now)
            // A machine that stopped answering keeps the time it last did.
            if !other.online { plot.lastSeen = state.plots.first { $0.id == other.id }?.lastSeen }
            campus.plots.append(plot)
            campus.facilities += Facility.facilities(other.report, machineID: other.id, previous: before, peaks: peaks,
                                                     configured: configuredDesks(other.report, other.id, configured), now: now)
        }
        for facility in campus.facilities {
            if let active = facility.active.value, active > peaks[facility.id] ?? 0 { peaks[facility.id] = active }
        }
        // A facility nothing has seen for a while is forgotten, so its peak doesn't outlive the engine.
        let known = Set(campus.facilities.map(\.id))
        peaks = peaks.filter { known.contains($0.key) }

        let sites = ToolServerStore.shared.sites(plots: campus.plots, now: now)
        if !sites.isEmpty { campus.tools = sites }
        let agents = CampusAgentSource.sites(plots: campus.plots, facilities: campus.facilities, tools: sites, now: now)
        if !agents.isEmpty { campus.agents = agents }
        campus.events = RoomEvents.between(previous, campus)
        state = campus
        if !campus.events.isEmpty {
            feed += campus.events
            if feed.count > RoomEvents.keep { feed.removeFirst(feed.count - RoomEvents.keep) }
        }
        RoomRecorder.shared.record(campus, now: now)
        return campus
    }

    /// This machine and the connected ones, read from the live stores. Called at every poll by `EngineMonitor`,
    /// so the recorder keeps the history and the feed fills whether the page is open or not.
    @discardableResult
    func sample(now: Date = Date()) -> CampusState {
        // Shown from the background service, which builds the campus at every poll.
        if ServiceLink.isClient { return state }
        var here = StatusReport.current(history: false)
        here.doctor = DoctorStore.shared.findings
        let others = FleetStore.shared.peers.compactMap { peer in
            peer.report.map { (id: peer.address, report: $0, online: peer.isOnline) }
        }
        return refresh(here: here, others: others, now: now)
    }

    /// The campus for a page that has just asked: what the last poll built, rebuilt when that is older than a
    /// poll or two (the monitor slows down while no window is open).
    func current(now: Date = Date()) -> CampusState {
        // Someone is looking: the other members' agents are asked for too, from the next build on.
        CampusAgentSource.watched = now
        guard now.timeIntervalSince(state.at) <= 5, !(state.plots.isEmpty && state.facilities.isEmpty) else {
            return sample(now: now)
        }
        return state
    }

    /// The user's concurrency numbers, as facility ids.
    private func configuredDesks(_ report: StatusReport, _ machineID: String, _ given: [String: Int]) -> [String: Int] {
        var found = given
        let saved = Prefs.defaults.dictionary(forKey: Self.concurrencyKey) as? [String: Int] ?? [:]
        guard !saved.isEmpty else { return found }
        for card in report.servers {
            let endpoint = "\(card.host):\(card.port)"
            guard let desks = saved[endpoint] ?? saved["\(report.host):\(card.port)"] else { continue }
            found[Facility.id(machine: machineID, host: card.host, port: card.port, engine: card.engine)] = desks
        }
        return found
    }
}

// MARK: Shown from the background service

extension CampusStore: MirroredStore {
    struct Mirror: Codable {
        var state: CampusState
        var feed: [RoomEvent]
    }

    func mirror(since: Double?) -> Mirror { Mirror(state: state, feed: feed) }

    func adopt(_ mirror: Mirror) -> Double? {
        if state != mirror.state { state = mirror.state }
        if feed != mirror.feed { feed = mirror.feed }
        return nil
    }
}

extension RoomRecorder: MirroredStore {
    /// The last few hours of frames at first, then the ones after what the app has.
    func mirror(since: Double?) -> TailMirror<RoomFrame> {
        guard since != nil else { return TailMirror(cutoff: 0, rows: recent) }
        return Tail.mirror(recent, since: since, time: { $0.at.timeIntervalSince1970 })
    }

    func adopt(_ mirror: TailMirror<RoomFrame>) -> Double? {
        let time: (RoomFrame) -> Double = { $0.at.timeIntervalSince1970 }
        if var next = Tail.adopt(mirror, into: recent, time: time) {
            let earliest = Date().addingTimeInterval(-Self.memorySpan)
            next.removeAll { $0.at < earliest }
            recent = next
        }
        return Tail.next(recent, mirror, time: time)
    }
}
