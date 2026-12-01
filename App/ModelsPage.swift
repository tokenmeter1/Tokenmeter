import Foundation

/// The Models page: one row for each model across every machine, the model files each machine keeps on disk, and
/// "Will it fit?", an estimate of whether a model would fit on a machine before it is loaded there.
///
/// Everything rests on what Tokenmeter already has: the saved requests, the memory each server reported while a
/// model was loaded, and the sizes of the files the model managers keep. Nothing is loaded, started or asked of
/// a model to find any of it out.

/// One model, from every request for it in the range.
struct ModelRow: Codable, Equatable, Identifiable {
    var id: String { name }
    var name: String
    var requests: Int
    /// Tokens written per second, and seconds to the first token, in the middle request.
    var typicalWrite: Double?
    var typicalFirstToken: Double?
    /// The share of prompt tokens the cache already held, 0 to 1.
    var cacheRate: Double?
    var tokensPerWattHour: Double?
    /// Requests whose ending is known, and the share of them that didn't finish on their own.
    var known: Int
    var notFinished: Double?
    /// When a request for it last finished, seconds since 1970.
    var lastRan: Double?
    /// The machines whose request log names it, by name.
    var machines: [String]
}

/// What a server held in memory with a model loaded at a context size, as it reported it.
struct ModelFootprint: Codable, Equatable {
    var model: String
    var engine: String
    /// The context the model was loaded with; 0 where the server didn't say.
    var context: Int
    /// The most memory seen at that context.
    var memoryGB: Double
    var seen: Double
}

/// A machine as the page needs it: how much memory it has, its model files and what it has seen models take.
struct ModelMachine: Codable, Equatable, Identifiable {
    /// "here", or the mesh member's id.
    var id: String
    var name: String
    var memoryGB: Double
    /// The graphics card's own memory; nil where it shares the system's.
    var gpuMemoryGB: Double?
    var gpuName: String?
    var files: [ModelFile]
    var footprints: [ModelFootprint]
    /// When each model in this machine's request log last finished a request, over everything it keeps.
    var ran: [String: Double] = [:]
    /// When the files were last looked at; nil while the first look is still running or the machine hasn't answered.
    var scanned: Double?

    /// Where a model's weights go: the graphics card's memory where it has its own, else the machine's.
    var room: Double { (gpuMemoryGB ?? 0) > 0 ? gpuMemoryGB ?? 0 : memoryGB }
    var roomName: String { (gpuMemoryGB ?? 0) > 0 ? "graphics memory" : "memory" }
    var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
}

/// Whether a model would fit on a machine, with what the answer rests on.
struct ModelFit: Codable, Equatable, Identifiable {
    var id: String { machineID }
    var machineID: String
    var machine: String
    /// "fits", "tight", "no" or "unknown".
    var verdict: String
    var needGB: Double?
    var roomGB: Double
    var roomName: String
    /// "measured" (it ran there), "calculated" (from what it took elsewhere or at another context) or "estimate"
    /// (from its file size alone).
    var grade: String
    /// One sentence on what the figure rests on.
    var basis: String
}

/// `GET /models`.
struct ModelsReport: Codable, Equatable {
    var range: String
    var rows: [ModelRow]
    var machines: [ModelMachine]
    /// Days without a request after which a model file is marked as not used lately.
    var idleDays: Int
    /// The models "Will it fit?" can be asked about: the ones that ran, then the ones only on disk.
    var choices: [String]
    /// The bytes of the files no request was seen for in `idleDays` days, every machine together.
    var idleBytes: Int
    /// True while the saved requests are still being read.
    var reading: Bool = false
}

/// `GET /models/fit?model=<name>[&context=<tokens>]`.
struct ModelFitReport: Codable, Equatable {
    var model: String
    /// The context asked about; nil for the one it was seen with.
    var context: Int?
    /// The contexts it has been seen loaded with, smallest first.
    var seenContexts: [Int]
    var fits: [ModelFit]
}

enum ModelsPage {
    /// The rows, busiest model first: the figures from the requests of the range, when each last ran and where
    /// from what every machine's own log says.
    static func rows(_ analysis: RequestAnalysis, machines: [ModelMachine]) -> [ModelRow] {
        let endings = Dictionary(analysis.reliability.models.map { ($0.id, $0.endings) }, uniquingKeysWith: { first, _ in first })
        return analysis.models.map { group in
            let holders = machines.filter { $0.ran[group.id] != nil }
            return ModelRow(name: group.id, requests: group.requests, typicalWrite: group.typicalWrite, typicalFirstToken: group.typicalFirstToken,
                            cacheRate: group.cacheRate, tokensPerWattHour: group.tokensPerWattHour, known: endings[group.id]?.known ?? 0,
                            notFinished: endings[group.id]?.share, lastRan: holders.compactMap { $0.ran[group.id] }.max(),
                            machines: holders.map(\.name))
        }
    }

    /// Whether a file hasn't answered a request in `days` days: it never ran and was downloaded longer ago than
    /// that, or last ran longer ago.
    static func idle(_ file: ModelFile, now: Double, days: Double = ModelFiles.idleDays) -> Bool {
        now - (file.lastRan ?? file.modified) > days * 86400
    }

    static func idleBytes(_ machines: [ModelMachine], now: Double) -> Int {
        machines.flatMap(\.files).filter { idle($0, now: now) }.reduce(0) { $0 + $1.bytes }
    }

    /// The contexts a model has been seen loaded with on any of the machines.
    static func contexts(_ model: String, machines: [ModelMachine]) -> [Int] {
        Set(machines.flatMap(\.footprints).filter { ($0.model == model || ModelFiles.same($0.model, model)) && $0.context > 0 }.map(\.context)).sorted()
    }

    /// When each model in the log last finished a request, over everything saved.
    static func lastRan(_ requests: [LoggedRequest]) -> [String: Double] {
        var last: [String: Double] = [:]
        for row in requests { last[row.model] = max(last[row.model] ?? 0, row.time) }
        return last
    }

    /// The names "Will it fit?" offers: models that ran, then files nothing in the log matches, without repeats.
    static func choices(rows: [ModelRow], machines: [ModelMachine]) -> [String] {
        var names = rows.map(\.name)
        for file in machines.flatMap(\.files).sorted(by: { $0.name < $1.name }) where !names.contains(where: { ModelFiles.same(file.name, $0) || $0 == file.name }) {
            names.append(file.name)
        }
        return names
    }

    /// "32.4 GB", "274 MB": a file's size.
    static func size(_ bytes: Int) -> String {
        let value = Double(bytes)
        if value >= 1e11 { return String(format: "%.0f GB", value / 1e9) }
        if value >= 1e8 { return String(format: "%.1f GB", value / 1e9) }
        return "\(max(1, Int((value / 1e6).rounded()))) MB"
    }

    /// "just now", "12 minutes ago", "3 hours ago", "yesterday", "48 days ago".
    static func ago(_ time: Double, now: Double = Date().timeIntervalSince1970) -> String {
        let seconds = max(0, now - time)
        if seconds < 90 { return "just now" }
        if seconds < 3600 { return "\(Int((seconds / 60).rounded())) minutes ago" }
        let hours = Int((seconds / 3600).rounded()), days = Int((seconds / 86400).rounded())
        if seconds < 86400 { return hours == 1 ? "an hour ago" : "\(hours) hours ago" }
        return days == 1 ? "yesterday" : "\(days) days ago"
    }

    static func gigabytes(_ value: Double) -> String { String(format: value >= 100 ? "%.0f GB" : "%.1f GB", value) }
    static func tokens(_ count: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal) }
}

enum ModelFootprints {
    static let most = 300

    /// The footprints with what the servers report now added: for each model, engine and context the most memory
    /// seen. A server with several models counted, or none loaded, says nothing about one model and is left out.
    static func noted(_ old: [ModelFootprint], servers: [StatusReport.Server], now: Double) -> [ModelFootprint] {
        var kept = old
        for server in servers where server.status == "online" {
            guard let memory = server.memoryUsedGB, memory > 0.1, !server.model.isEmpty, !server.model.hasSuffix(" models"),
                  server.model != "No model loaded" else { continue }
            let context = server.usableContext ?? server.contextTokens ?? 0
            if let index = kept.firstIndex(where: { $0.model == server.model && $0.engine == server.engine && $0.context == context }) {
                kept[index].memoryGB = max(kept[index].memoryGB, memory)
                kept[index].seen = now
            } else {
                kept.append(ModelFootprint(model: server.model, engine: server.engine, context: context, memoryGB: memory, seen: now))
            }
        }
        if kept.count > most { kept = Array(kept.sorted { $0.seen > $1.seen }.prefix(most)) }
        return kept
    }
}

enum ModelFitting {
    /// From 90% of the room a model counts as tight: the rest is what the system and other programs hold.
    static let comfortable = 0.9
    /// A file-size estimate adds this much for what a loaded model holds besides its weights.
    static let beside = 1.1

    /// Whether `model` would fit on `machine` at `context` tokens (nil: at whatever context it was seen with).
    static func fit(model: String, context: Int?, on machine: ModelMachine, everywhere: [ModelMachine]) -> ModelFit {
        // The names that stand for the model: its own where something carries it, else the closest of the names
        // that match it (the fewest pieces apart), so "qwen3:30b" isn't answered from "qwen3-coder:30b" while
        // its own figures are there.
        func apart(_ name: String) -> Int? {
            if name == model { return 0 }
            guard ModelFiles.same(name, model) else { return nil }
            return 1 + ModelFiles.pieces(name).symmetricDifference(ModelFiles.pieces(model)).count
        }
        func nearest(_ names: [String]) -> Set<String> {
            let known = names.compactMap { name in apart(name).map { (name, $0) } }
            guard let least = known.map(\.1).min() else { return [] }
            return Set(known.filter { $0.1 == least }.map(\.0))
        }
        let printed = nearest(everywhere.flatMap(\.footprints).map(\.model))
        let filed = nearest(everywhere.flatMap(\.files).map(\.name))
        /// " (matched to …)" where the figures are another name's.
        func matched(_ name: String) -> String { name == model ? "" : " Matched to \(name)." }
        func closest(_ prints: [ModelFootprint]) -> ModelFootprint? {
            guard let context else { return prints.max { $0.memoryGB < $1.memoryGB } }
            // The smallest context that covers the one asked for, else the largest seen.
            return prints.filter { $0.context >= context }.min { $0.context < $1.context } ?? prints.max { $0.context < $1.context }
        }
        let own = machine.footprints.filter { printed.contains($0.model) }
        let others = everywhere.filter { $0.id != machine.id }
        let elsewhere = others.flatMap { other in other.footprints.filter { printed.contains($0.model) }.map { (print: $0, machine: other.name) } }
        let files = ([machine] + others).flatMap(\.files).filter { filed.contains($0.name) }
        let fileGB = files.map { Double($0.bytes) / 1e9 }.max()

        var need: Double?, grade = "estimate", basis = ""
        func scaled(_ print: ModelFootprint, _ place: String) -> Bool {
            guard let context, print.context > 0, print.context != context, let fileGB, print.memoryGB > fileGB else { return false }
            let each = (print.memoryGB - fileGB) / Double(print.context)
            need = fileGB + each * Double(context)
            grade = "calculated"
            basis = "\(place) it took \(ModelsPage.gigabytes(print.memoryGB)) at \(ModelsPage.tokens(print.context)) tokens of context, and its file is \(ModelsPage.gigabytes(fileGB)): the rest is scaled to \(ModelsPage.tokens(context)) tokens." + matched(print.model)
            return true
        }
        if let print = closest(own) {
            if context == nil || print.context == 0 || print.context >= (context ?? 0) {
                need = print.memoryGB
                grade = "measured"
                basis = "It ran here" + (print.context > 0 ? " at \(ModelsPage.tokens(print.context)) tokens of context" : "") + " and took \(ModelsPage.gigabytes(print.memoryGB))." + matched(print.model)
            } else if !scaled(print, "Here") {
                need = print.memoryGB
                grade = "calculated"
                basis = "It ran here at \(ModelsPage.tokens(print.context)) tokens of context and took \(ModelsPage.gigabytes(print.memoryGB)); a larger context takes more, and how much isn't known." + matched(print.model)
            }
        } else if let found = closest(elsewhere.map(\.print)), let place = elsewhere.first(where: { $0.print == found })?.machine {
            if !scaled(found, "On \(place)") {
                need = found.memoryGB
                grade = "calculated"
                basis = "On \(place) it took \(ModelsPage.gigabytes(found.memoryGB))" + (found.context > 0 ? " at \(ModelsPage.tokens(found.context)) tokens of context." : ".") + matched(found.model)
            }
        } else if let fileGB {
            need = fileGB * beside
            basis = "From its file size alone (\(ModelsPage.gigabytes(fileGB))). What the context takes on top isn't known until it has run once."
        }
        guard let need, machine.room > 0 else {
            return ModelFit(machineID: machine.id, machine: machine.name, verdict: "unknown", needGB: need, roomGB: machine.room, roomName: machine.roomName,
                            grade: "estimate", basis: need == nil ? "It hasn't run on any machine and no file of it was found, so there is nothing to go by." : "This machine hasn't said how much memory it has.")
        }
        let verdict = need <= machine.room * comfortable ? "fits" : need <= machine.room ? "tight" : "no"
        return ModelFit(machineID: machine.id, machine: machine.name, verdict: verdict, needGB: need, roomGB: machine.room, roomName: machine.roomName,
                        grade: grade, basis: basis)
    }
}

/// Keeps the footprints: fed the servers at each look the service takes at them, saved in the history database
/// (a note of a few kilobytes) when something new was seen, at most once a minute.
@MainActor
final class ModelFootprintStore {
    static let shared = ModelFootprintStore()
    static let noteName = "model footprints"

    private(set) var footprints: [ModelFootprint] = []
    private var loaded = false
    private var saved = Date.distantPast

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let text = Database.shared?.note(Self.noteName), let kept = try? JSONDecoder().decode([ModelFootprint].self, from: Data(text.utf8)) {
            footprints = kept
        }
    }

    var current: [ModelFootprint] {
        load()
        return footprints
    }

    func note(_ servers: [StatusReport.Server], now: Date = Date()) {
        load()
        let before = footprints.map { ModelFootprint(model: $0.model, engine: $0.engine, context: $0.context, memoryGB: $0.memoryGB, seen: 0) }
        footprints = ModelFootprints.noted(footprints, servers: servers, now: now.timeIntervalSince1970)
        let after = footprints.map { ModelFootprint(model: $0.model, engine: $0.engine, context: $0.context, memoryGB: $0.memoryGB, seen: 0) }
        // Only a new model, context or a higher mark is worth writing; when each was last seen can wait for one.
        guard after != before, now.timeIntervalSince(saved) >= 60 || saved == .distantPast else { return }
        saved = now
        if let data = try? JSONEncoder().encode(footprints) { Database.shared?.setNote(Self.noteName, String(decoding: data, as: UTF8.self)) }
    }
}
