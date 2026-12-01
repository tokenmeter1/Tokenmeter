import SwiftUI

// Models: a row for each model that answered a request, on any machine; "Will it fit?", whether a model would fit
// on each machine before it is loaded there; and the model files each machine keeps on disk, with the ones nothing
// has asked for in a month marked. Laid out in App/ModelsPage.swift and shared with the KDE window
// (Linux/kde/ui/ModelsPage.qml); the background service answers it as `GET /models` and `GET /models/fit`.

/// Reads the Models page from the service.
enum ModelsLink {
    static func read(range: UsageRange) async -> ModelsReport? {
        let path = "/models?range=" + range.rawValue
        return await Task.detached { () -> ModelsReport? in
            guard let reply = ServiceLink.request("GET", path, timeout: 8), reply.code == 200 else { return nil }
            return try? JSONDecoder().decode(ModelsReport.self, from: reply.body)
        }.value
    }

    static func fit(model: String, context: Int) async -> ModelFitReport? {
        let name = model.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? model
        let path = "/models/fit?model=" + name + (context > 0 ? "&context=\(context)" : "")
        return await Task.detached { () -> ModelFitReport? in
            guard let reply = ServiceLink.request("GET", path, timeout: 8), reply.code == 200 else { return nil }
            return try? JSONDecoder().decode(ModelFitReport.self, from: reply.body)
        }.value
    }
}

struct ModelsView: View {
    /// The range picked last here, and the one picked last on any history page (`SharedRange`), which wins.
    @AppStorage("modelsRange") private var ownRange: UsageRange = .last30Days
    @AppStorage(SharedRange.key) private var sharedRange = ""
    private var range: UsageRange { UsageRange(rawValue: sharedRange) ?? ownRange }
    private var rangePicked: Binding<UsageRange> {
        Binding(get: { range }, set: { ownRange = $0; sharedRange = $0.rawValue })
    }

    @State private var report: ModelsReport?
    /// The model "Will it fit?" is asked about ("" until one is picked: the busiest), and the context (0: as loaded).
    @State private var asked = ""
    @State private var context = 0
    @State private var fit: ModelFitReport?

    private static let contexts = [0, 8192, 16384, 32768, 65536, 131_072, 262_144]
    private var model: String { asked.isEmpty ? report?.choices.first ?? "" : asked }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let report {
                    modelsCard(report).card()
                    if !report.choices.isEmpty { fitCard(report).card() }
                    ForEach(report.machines) { machine in
                        filesCard(machine, idleDays: report.idleDays).card()
                    }
                    Text("Model files are found by listing the folders of Ollama, LM Studio, the Hugging Face cache and llama.cpp and reading their sizes; no model file is opened, and Tokenmeter never deletes one. A file counts as run when a request named a model it matches.")
                        .font(.sized(.caption)).foregroundStyle(RoomColors.faint).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("The Tokenmeter service hasn't answered yet.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task(id: range) {
            while !Task.isCancelled {
                if let now = await ModelsLink.read(range: range) { report = now }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .task(id: "\(model)|\(context)") {
            guard !model.isEmpty else { return }
            if let now = await ModelsLink.fit(model: model, context: context) { fit = now }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Models").font(.system(size: TextLook.pt(26), weight: .bold))
            Text("Every model that answered a request, whether one would fit on a machine, and the model files on disk")
                .font(.system(size: TextLook.pt(15))).foregroundStyle(RoomColors.blue)
        }
    }

    // MARK: The models

    private func modelsCard(_ report: ModelsReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Label("Models", systemImage: "square.stack.3d.up").font(.sized(.headline))
                Picker("Time Range", selection: rangePicked) {
                    ForEach(UsageRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                if report.reading {
                    Text("Reading saved history…").font(.sized(.caption)).foregroundStyle(RoomColors.amber)
                }
            }
            if report.rows.isEmpty {
                Text("No model finished a request in this range.").foregroundStyle(.secondary)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text("Model").gridColumnAlignment(.leading)
                        Text("Requests"); Text("Write tok/s"); Text("First Token"); Text("Cache"); Text("Tok/Wh"); Text("Not Finished"); Text("Last Ran")
                        Text("Machines").gridColumnAlignment(.leading)
                    }.foregroundStyle(.secondary)
                    ForEach(report.rows) { row in modelRow(row) }
                }.font(.sized(.callout).monospacedDigit())
            }
            Text("One row for each model, over every machine that shares its history. Write speed and first token are the middle request; Not Finished is the share of requests that were cut off, aborted or failed, among those that say how they ended.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func modelRow(_ row: ModelRow) -> some View {
        let troubled = row.known >= 5 && (row.notFinished ?? 0) >= 0.1
        let write: String = row.typicalWrite.map { String(format: "%.1f", $0) } ?? "—"
        let first: String = row.typicalFirstToken.map(shortDuration) ?? "—"
        let cache: String = row.cacheRate.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
        let energy: String = row.tokensPerWattHour.map { compactTokens(Int($0)) } ?? "—"
        let ended: String = row.notFinished.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
        let last: String = row.lastRan.map { ModelsPage.ago($0) } ?? "—"
        let machines: String = row.machines.isEmpty ? "—" : row.machines.joined(separator: ", ")
        return GridRow {
            Text(row.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .leading)
            Text(row.requests.formatted())
            Text(write).fontWeight(.semibold)
            Text(first)
            Text(cache)
            Text(energy)
            Text(ended).foregroundStyle(troubled ? RoomColors.amber : RoomColors.ink)
            Text(last)
            Text(machines).lineLimit(1).truncationMode(.tail).frame(maxWidth: 200, alignment: .leading)
        }
    }

    // MARK: Will it fit?

    private func fitCard(_ report: ModelsReport) -> some View {
        let picked = Binding<String>(get: { model }, set: { asked = $0 })
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("Will It Fit?", systemImage: "arrow.down.to.line.compact").font(.sized(.headline))
                Spacer(minLength: 12)
                Picker("Model", selection: picked) {
                    ForEach(report.choices, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 340)
                Picker("Context", selection: $context) {
                    ForEach(Self.contexts, id: \.self) { size in
                        Text(size == 0 ? "Context as it was loaded" : "\(size.formatted()) tokens of context").tag(size)
                    }
                }
                .labelsHidden().frame(width: 230)
            }
            ForEach(fit?.fits ?? []) { one in fitRow(one) }
            Text("Worked out from the memory each server reported while the model was loaded, and from the size of its file where it never ran. Nothing is loaded to find out. Tight means over nine tenths of the memory; a model that fits may still be slow if other programs hold memory too.")
                .font(.sized(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func word(_ verdict: String) -> String {
        switch verdict {
        case "fits": return "Fits"
        case "tight": return "Tight"
        case "no": return "Won't fit"
        default: return "Can't say"
        }
    }

    private static func colour(_ verdict: String) -> Color {
        switch verdict {
        case "fits": return RoomColors.green
        case "tight": return RoomColors.amber
        case "no": return RoomColors.red
        default: return RoomColors.grey
        }
    }

    private static func gradeWord(_ grade: String) -> String {
        grade == "measured" ? "measured here" : grade == "calculated" ? "worked out" : "rough estimate"
    }

    private func fitRow(_ one: ModelFit) -> some View {
        let colour = Self.colour(one.verdict)
        let share: Double = one.roomGB > 0 ? min(1, (one.needGB ?? 0) / one.roomGB) : 0
        let figure: String = one.needGB.map { "about \(ModelsPage.gigabytes($0)) of \(ModelsPage.gigabytes(one.roomGB)) \(one.roomName)" } ?? ""
        return HStack(alignment: .top, spacing: 12) {
            Text(Self.word(one.verdict)).font(.sized(.caption).weight(.bold)).foregroundStyle(colour)
                .frame(width: 86, height: 22)
                .background(colour.opacity(0.16), in: Capsule())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(one.machine).fontWeight(.semibold)
                    if one.needGB != nil && one.roomGB > 0 {
                        Text(figure).foregroundStyle(RoomColors.soft)
                    }
                    if one.needGB != nil {
                        Text("· " + Self.gradeWord(one.grade)).font(.sized(.caption)).foregroundStyle(RoomColors.muted)
                    }
                }
                if one.needGB != nil && one.roomGB > 0 {
                    GeometryReader { space in
                        ZStack(alignment: .leading) {
                            Capsule().fill(RoomColors.raised)
                            Capsule().fill(colour).frame(width: space.size.width * share)
                        }
                    }
                    .frame(height: 5)
                }
                Text(one.basis).font(.sized(.caption)).foregroundStyle(RoomColors.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoomColors.field, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(RoomColors.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(one.machine): \(Self.word(one.verdict)). \(one.basis)")
    }

    // MARK: The files

    private func filesCard(_ machine: ModelMachine, idleDays: Int) -> some View {
        let now = Date().timeIntervalSince1970
        let unused: Int = machine.files.filter { ModelsPage.idle($0, now: now, days: Double(idleDays)) }.reduce(0) { $0 + $1.bytes }
        let count: String = "\(machine.files.count) " + (machine.files.count == 1 ? "model" : "models") + ", " + ModelsPage.size(machine.bytes)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("Model Files on \(machine.name)", systemImage: "internaldrive").font(.sized(.headline))
                if !machine.files.isEmpty {
                    Text(count).font(.sized(.caption)).foregroundStyle(RoomColors.muted)
                }
                Spacer(minLength: 0)
                if unused > 0 {
                    Text("\(ModelsPage.size(unused)) not used in \(idleDays) days").font(.sized(.caption)).foregroundStyle(RoomColors.amber)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(RoomColors.amber.opacity(0.14), in: Capsule())
                }
            }
            if machine.files.isEmpty {
                Text(Self.noFiles(machine)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text("Model").gridColumnAlignment(.leading)
                        Text("Kept By").gridColumnAlignment(.leading)
                        Text("Size"); Text("Downloaded"); Text("Last Ran")
                    }.foregroundStyle(.secondary)
                    ForEach(machine.files) { file in fileRow(file, now: now, idleDays: idleDays) }
                }.font(.sized(.callout).monospacedDigit())
            }
        }
    }

    private static func noFiles(_ machine: ModelMachine) -> String {
        if machine.scanned != nil { return "No model files found in the folders of Ollama, LM Studio, Hugging Face or llama.cpp." }
        return machine.id == "here" ? "Looking through the model folders…" : "Waiting for \(machine.name) to answer. It needs Tokenmeter 0.9.10 or later."
    }

    private func fileRow(_ file: ModelFile, now: Double, idleDays: Int) -> some View {
        let idle = ModelsPage.idle(file, now: now, days: Double(idleDays))
        let last: String = file.lastRan.map { ModelsPage.ago($0, now: now) } ?? "no request seen"
        let downloaded: String = file.modified > 0 ? ModelsPage.ago(file.modified, now: now) : "—"
        return GridRow {
            Text(file.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 380, alignment: .leading).help(file.path)
            Text(file.source)
            Text(ModelsPage.size(file.bytes))
            Text(downloaded)
            Text(last).foregroundStyle(idle ? RoomColors.amber : RoomColors.ink)
        }
    }
}
