import Foundation

/// The Machine Room as it was. The recorder keeps a small frame whenever the campus changed (RoomRecorder);
/// this turns a frame back into a campus, so the same scene, drawers, rooms and lenses that show the live room
/// show a recorded moment, with the same gaps: a figure the engine didn't report then isn't drawn now.
/// Foundation only, so the Mac's page and the Linux service's `/room/campus?at=` both use it.
enum RoomReplay {
    /// How far back the scrubber reaches.
    static let span: TimeInterval = 86_400
    /// While anything is running the recorder writes a frame at least every five minutes. A frame followed by
    /// nothing for longer than this, with something running, means Tokenmeter itself wasn't running.
    static let silence: TimeInterval = 720
    /// How far back the feed of a replayed moment looks, and how many frames it steps through at most.
    static let feedSpan: TimeInterval = 3600
    static let feedFrames = 600

    // MARK: A frame back into a campus

    /// The campus a frame was made from, as far as the frame kept it. What a frame doesn't hold (a model's
    /// context window, the Doctor's findings, the prompt cache) is marked as not reported.
    static func state(_ frame: RoomFrame) -> CampusState {
        let at = frame.at
        var campus = CampusState(at: at)
        campus.plots = frame.plots.map { plot in
            func reading(_ value: Double?, _ source: String) -> Reading<Double> {
                guard plot.online else { return .missing(.notApplicable, at: at) }
                guard let value else { return .missing(.notSupported, from: source, at: at) }
                return .reported(value, from: source, at: at)
            }
            var state = PlotState(id: plot.id, name: plot.name, remote: plot.id != "here", online: plot.online, chip: nil,
                                  gpuPercent: reading(plot.gpu, "the machine's graphics card"),
                                  memoryUsedShare: reading(plot.memoryShare, "the machine's memory"),
                                  watts: reading(plot.watts, "the machine's power sensors"),
                                  hottestCelsius: reading(plot.hottest, "the machine's temperature sensors"))
            state.throttling = plot.throttling
            state.memoryTotalGB = plot.memoryGB
            state.gpus = plot.gpus.map { cards in
                plot.online ? cards : cards.map { PlotState.GPU(name: $0.name, vendor: $0.vendor, cores: $0.cores, coreKind: $0.coreKind) }
            }
            state.gpuCores = plot.gpuCores
            state.gpuCoreKind = plot.gpuCoreKind
            state.cpu = plot.cpu.map { groups in
                plot.online ? groups : groups.map { PlotState.CoreGroup(name: $0.name, kind: $0.kind, cacheMB: $0.cacheMB, loads: $0.loads.map { _ in 0 }) }
            }
            state.lastSeen = plot.online ? at : nil
            return state
        }
        campus.facilities = frame.facilities.map { facility in
            // "here|127.0.0.1:8080|llama.cpp", with "|model" after it for a server's second model.
            let parts = facility.id.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let kind = Facility.kind(of: facility.engine)
            let table = EngineCapabilities.of(kind)
            let up = facility.state == "online"
            func read<Value: Codable & Equatable>(_ value: Value?, _ capability: Capability) -> Reading<Value> {
                if let value, up { return .reported(value, from: capability.source, at: at) }
                return .missing(up ? capability.missing : (facility.state == "loading" ? .unavailable : .notApplicable),
                                from: capability.source, at: at)
            }
            var state = FacilityState(
                id: facility.id, group: parts.prefix(3).joined(separator: "|"), machineID: parts.first ?? "here",
                machine: facility.machine, engine: facility.engine, kind: kind?.rawValue ?? "",
                endpoint: parts.count > 1 ? parts[1] : "", connection: facility.state, failure: nil,
                lastSeen: up ? at : nil,
                active: read(facility.active, table.active),
                desks: .missing(table.desks.missing, from: table.desks.source, at: at),
                waiting: read(facility.waiting, table.waiting),
                served: read(facility.served, table.served),
                throughput: read(facility.tps, table.throughput),
                promptThroughput: .missing(.notApplicable, at: at),
                memoryGB: read(facility.memory, table.memory),
                contextUsed: .missing(.notApplicable, at: at),
                cacheShare: .missing(.notApplicable, at: at))
            // Desks never disappear, in a replay either: the frame kept how many there were.
            if let desks = facility.desks, desks > 0 {
                state.desks = .reported(max(desks, facility.active ?? 0),
                                        from: table.desks.source.isEmpty ? "the recording" : table.desks.source, at: at)
            }
            let working = up && ((facility.active ?? 0) > 0 || (facility.tps ?? 0) > 0.05)
            state.modules = facility.models.map { model in
                ModuleState(id: "\(facility.id)|\(model)", model: model,
                            state: facility.state == "loading" ? "loading" : working ? "serving" : "loaded",
                            memoryGB: .missing(.notApplicable, at: at), context: .missing(.notApplicable, at: at),
                            contextUsed: .missing(.notApplicable, at: at), active: .missing(.notApplicable, at: at),
                            throughput: .missing(.notApplicable, at: at), cacheShare: .missing(.notApplicable, at: at))
            }
            return state
        }
        campus.tools = frame.tools
        return campus
    }

    // MARK: One moment

    /// A recorded moment, ready to be shown.
    struct Moment {
        var at: Date
        /// The campus as it was; empty when nothing was recorded then.
        var state: CampusState
        /// What had happened in the hour before, oldest first.
        var feed: [RoomEvent] = []
        /// The frames up to the moment, oldest first, for the drawers' trends and a room's speed line.
        var frames: [RoomFrame] = []
        /// False when there is no recording of this moment: before the first frame, or while Tokenmeter
        /// wasn't running.
        var recorded = true
        /// The machines whose recordings filled this moment in, "Studio, Forge", when this machine's Tokenmeter
        /// wasn't running then (`RoomBackfill`); nil for a moment it recorded itself.
        var filled: String? = nil
    }

    /// The campus at a moment: the last frame written before it, since a frame stands until the next one.
    static func moment<Frames: RoomFrameSequence>(at: Date, frames: Frames) -> Moment {
        guard let index = frames.lastPosition(atOrBefore: at) else {
            return Moment(at: at, state: CampusState(at: at), recorded: false)
        }
        let frame = frames[index]
        // Nothing after it for a long while, with something running: the recorder had stopped by then.
        if frame.anythingOnline, at.timeIntervalSince(frame.at) > silence {
            return Moment(at: at, state: CampusState(at: at), frames: recent(frames, through: index, at: at), recorded: false)
        }
        // The feed: the same event step the live room uses, run over the frames of the hour before.
        var start = index
        while start > 0, index - start < feedFrames, at.timeIntervalSince(frames.at(start - 1)) <= feedSpan,
              frames.at(start).timeIntervalSince(frames.at(start - 1)) <= silence || !frames[start - 1].anythingOnline {
            start -= 1
        }
        var feed: [RoomEvent] = []
        var before = state(frames[start])
        var last: [RoomEvent] = []
        if start < index {
            for step in (start + 1)...index {
                let after = state(frames[step])
                last = RoomEvents.between(before, after)
                feed += last
                before = after
            }
        }
        if feed.count > RoomEvents.keep { feed.removeFirst(feed.count - RoomEvents.keep) }
        // A machine or server that wasn't answering then keeps the time it last did, where the frames say.
        var campus = before
        campus.events = last
        for position in campus.plots.indices where !campus.plots[position].online {
            let id = campus.plots[position].id
            campus.plots[position].lastSeen = frames[...index].last { $0.plots.contains { $0.id == id && $0.online } }?.at
        }
        for position in campus.facilities.indices where !campus.facilities[position].isUp {
            let id = campus.facilities[position].id
            campus.facilities[position].lastSeen = frames[...index].last { $0.facilities.contains { $0.id == id && $0.state == "online" } }?.at
        }
        return Moment(at: at, state: campus, feed: feed, frames: recent(frames, through: index, at: at), filled: frame.filled)
    }

    /// How far back a moment's frames go: the drawers' trends look back an hour (`RoomDrawers.span`), and the
    /// frame standing an hour before still stood then.
    static let momentFramesSpan: TimeInterval = 3600

    /// The frames of the hour up to a moment, with the one standing at its start: what the drawers and the
    /// rooms' speed lines read. The whole day put together for every moment asked for was most of the memory.
    private static func recent<Frames: RoomFrameSequence>(_ frames: Frames, through index: Int, at: Date) -> [RoomFrame] {
        let from = at.addingTimeInterval(-momentFramesSpan)
        var start = index
        while start > 0, frames.at(start) > from { start -= 1 }
        return (start...index).map { frames[$0] }
    }

    // MARK: Words

    /// "14:02", or "yesterday 21:10" when the moment is not today.
    static func time(_ at: Date, now: Date, calendar: Calendar = .current) -> String {
        let clock = String(RoomDrawers.clock(at).prefix(5))
        return calendar.isDate(at, inSameDayAs: now) ? clock : "yesterday \(clock)"
    }

    /// What the scrubber's label says while a moment is replayed.
    static func label(_ at: Date, now: Date) -> String { "Replaying \(time(at, now: now))" }

    /// The line beside the scrubber for a replayed moment.
    static func note(_ moment: Moment, now: Date) -> String {
        guard moment.recorded else {
            return "Nothing was recorded at \(time(moment.at, now: now)). Tokenmeter wasn't running, or hadn't started recording."
        }
        if let filled = moment.filled {
            return "Tokenmeter wasn't running here then. This moment is filled in from what \(filled) recorded; this machine's own buildings are greyed out, since nothing here was watching them."
        }
        return "The room as it was recorded. The figures are the ones the engines reported then."
    }

    /// Gizmo's line over a replayed campus: it doesn't diagnose the past, it says what is being looked at.
    static func words(_ moment: Moment, now: Date) -> String {
        guard moment.recorded else { return "I have no recording of \(time(moment.at, now: now))." }
        let waiting = moment.state.facilities.reduce(0) { $0 + ($1.waiting.known ? max(0, $1.waiting.value ?? 0) : 0) }
        let busy = moment.state.facilities.filter(\.isWorking).count
        let what = waiting > 0 ? "\(waiting) \(waiting == 1 ? "request was" : "requests were") waiting in line."
            : busy > 0 ? "\(busy) \(busy == 1 ? "model was" : "models were") at work."
            : moment.state.facilities.contains(where: \.isUp) ? "It was quiet." : "Nothing was running."
        if let filled = moment.filled { return "This is the room at \(time(moment.at, now: now)), from \(filled)'s recording. \(what)" }
        return "This is the room at \(time(moment.at, now: now)). \(what)"
    }

    // MARK: The scrubber

    /// A moment worth a mark on the scrubber: a queue forming, a machine slowing down or going away.
    struct Marker: Encodable, Equatable, Identifiable {
        var id: String
        /// Seconds since 1970, and how far along the scrubber that is, 0 to 1.
        var at: Double
        var share: Double
        var tone: String
        /// "14:02 queue formed on Qwen3-Coder-30B".
        var text: String
    }

    /// The scrubber: the last `span` seconds, where the recording starts in it, and the marks along it.
    struct Timeline: Encodable, Equatable {
        var from = 0.0
        var to = 0.0
        /// Where the recording starts, 0 to 1 along the scrubber; 1 when nothing in the span is recorded.
        var recordedShare = 1.0
        var markers: [Marker] = []

        /// The moment a place along the scrubber stands for.
        func moment(_ share: Double) -> Double { from + (to - from) * min(1, max(0, share)) }
        /// Where a moment is along the scrubber.
        func share(_ at: Double) -> Double { to > from ? min(1, max(0, (at - from) / (to - from))) : 1 }
    }

    /// Marks kept at most, the latest ones; and how long the same thing has to stay quiet to be marked again.
    static let mostMarkers = 60
    static let markerRest: TimeInterval = 900

    static func timeline<Frames: RoomFrameSequence>(_ frames: Frames, now: Date) -> Timeline {
        var timeline = Timeline(from: now.timeIntervalSince1970 - span, to: now.timeIntervalSince1970)
        // Gone through by position, two frames at a time: the frames may be put together as they are read.
        let within = frames.indices.filter { frames.at($0).timeIntervalSince1970 >= timeline.from && frames.at($0) <= now }
        guard let first = within.first else { return timeline }
        // A frame from before the span still stands at its start.
        timeline.recordedShare = !frames.isEmpty && frames.at(0).timeIntervalSince1970 < timeline.from
            ? 0 : timeline.share(frames.at(first).timeIntervalSince1970)

        var found: [(at: Date, tone: String, text: String)] = []
        var previous: RoomFrame?
        for position in within {
            let frame = frames[position]
            defer { previous = frame }
            guard let was = previous else { continue }
            // Across a stretch Tokenmeter wasn't running, a difference is not something that happened then.
            if was.anythingOnline, frame.at.timeIntervalSince(was.at) > silence { continue }
            let plotsBefore = Dictionary(was.plots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for plot in frame.plots {
                guard let old = plotsBefore[plot.id] else { continue }
                if plot.throttling, !old.throttling { found.append((frame.at, "red", "\(plot.name) slowed down to cool off")) }
                if !plot.online, old.online { found.append((frame.at, "grey", "\(plot.name) stopped answering")) }
            }
            let online = Set(frame.plots.filter(\.online).map(\.id))
            let facilitiesBefore = Dictionary(was.facilities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for facility in frame.facilities {
                guard let old = facilitiesBefore[facility.id] else { continue }
                let name = facility.models.first ?? facility.engine
                if (facility.waiting ?? 0) > 0, (old.waiting ?? 0) == 0, facility.state == "online" {
                    found.append((frame.at, "amber", "queue formed on \(name)"))
                }
                if facility.state == "failed", old.state != "failed" {
                    found.append((frame.at, "red", "\(facility.engine) failed"))
                } else if facility.state == "offline", old.state == "online",
                          online.contains(String(facility.id.prefix { $0 != "|" })) {
                    // A machine that went away has its own mark; this is a server stopping on one still there.
                    found.append((frame.at, "grey", "\(name) stopped answering"))
                }
            }
        }
        // The same thing again within a quarter of an hour is one mark, and the latest marks win the room.
        var lastSaid: [String: Date] = [:]
        var kept: [(at: Date, tone: String, text: String)] = []
        for mark in found {
            if let before = lastSaid[mark.text], mark.at.timeIntervalSince(before) < markerRest { continue }
            lastSaid[mark.text] = mark.at
            kept.append(mark)
        }
        timeline.markers = kept.suffix(mostMarkers).map { mark in
            let at = mark.at.timeIntervalSince1970
            return Marker(id: "\(at)|\(mark.text)", at: at, share: timeline.share(at), tone: mark.tone,
                          text: "\(time(mark.at, now: now)) \(mark.text)")
        }
        return timeline
    }
}

// MARK: - Frames read by position

/// Frames in time order, read by position: a plain list, or the day put together from every machine's own
/// recording (`ComposedFrames`), whose moments are made when they are read. `at(_:)` gives a frame's time
/// without making it.
protocol RoomFrameSequence: RandomAccessCollection where Element == RoomFrame, Index == Int {
    func at(_ position: Int) -> Date
}

extension RoomFrameSequence {
    /// The last frame written at or before a time, found by its time alone.
    func lastPosition(atOrBefore time: Date) -> Int? {
        var low = startIndex, high = endIndex
        while low < high {
            let middle = (low + high) / 2
            if at(middle) <= time { low = middle + 1 } else { high = middle }
        }
        return low > startIndex ? low - 1 : nil
    }
}

extension Array: RoomFrameSequence where Element == RoomFrame {
    func at(_ position: Int) -> Date { self[position].at }
}

extension ComposedFrames: RoomFrameSequence {}

// MARK: - The last day's frames

/// Holds the frames of the last day for the scrubber and the replay. The recorder keeps a few hours in memory
/// and the rest in its file; the file is read once, when the Machine Room first asks, and after that the new
/// frames are added from memory.
@MainActor
final class RoomReplayStore {
    static let shared = RoomReplayStore()

    /// This machine's own frames of the day, and the day with the connected machines' put in (`RoomBackfill`),
    /// worked out again when either changes.
    private var day: [RoomFrame] = []
    private var loaded = false
    private var together: (count: Int, last: Date?, version: Int, frames: ComposedFrames)?
    private var marked: (at: Date, timeline: RoomReplay.Timeline)?

    private init() {}

    /// The frames of the last `RoomReplay.span` seconds, oldest first, with the one before them when there is
    /// one, since that frame still stood when the span began.
    func frames(now: Date = Date()) -> ComposedFrames {
        let from = now.addingTimeInterval(-RoomReplay.span)
        if loaded {
            let latest = day.last?.at ?? .distantPast
            day += RoomRecorder.shared.recent.filter { $0.at > latest }
        } else {
            // With the frame standing at its start.
            day = RoomRecorder.shared.ownFrames(from: from, to: now, standing: true)
            loaded = true
        }
        let standing = (day.lastIndex { $0.at < from } ?? 0)
        if standing > 0 { day.removeFirst(standing) }
        let version = RoomRecorder.shared.borrowedVersion
        if let together, together.count == day.count, together.last == day.last?.at, together.version == version {
            return together.frames.standing(at: from)
        }
        // Dropped first, so the day before and the day after aren't both held while it is put together.
        together = nil
        let frames = RoomRecorder.shared.combined(day)
        together = (day.count, day.last?.at, version, frames)
        return frames.standing(at: from)
    }

    /// The scrubber for now, worked out again at most every `timelineEvery` seconds. Frames come at nearly every
    /// sample, so working it out whenever one was added put together and went through a day of frames every two
    /// seconds for each window or machine reading the room.
    func timeline(now: Date = Date()) -> RoomReplay.Timeline {
        if let marked, now.timeIntervalSince(marked.at) >= 0, now.timeIntervalSince(marked.at) < Self.timelineEvery {
            return marked.timeline
        }
        let timeline = RoomReplay.timeline(frames(now: now), now: now)
        marked = (now, timeline)
        return timeline
    }

    /// How long a worked-out scrubber stands: the newest stretch of it shows up within this.
    static let timelineEvery: TimeInterval = 15

    /// The campus at a moment of the last day.
    func moment(at: Date, now: Date = Date()) -> RoomReplay.Moment {
        RoomReplay.moment(at: min(at, now), frames: frames(now: now))
    }
}
