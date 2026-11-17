import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Combine)
import Combine
#endif

/// The Doctor's findings put into plain words by one of the models being monitored: a monitor using a model
/// to explain model serving. It never runs by itself. The Doctor's rules stay the facts; the model only gets
/// the findings and a few figures about the machine (no prompts, which Tokenmeter doesn't keep anyway), is
/// asked on the machine's own server, and its answer is shown as the model's words beside the findings.
struct DoctorExplanation: Codable, Equatable {
    /// "working", "done" or "failed".
    var status: String
    /// The machine whose findings were explained: "here" or its address.
    var machine: String
    /// The model that wrote it, and the engine serving it.
    var model: String
    var engine: String
    /// The explanation, or why there is none.
    var text: String
    var at: Date
    /// The findings it was written for, so the page can say when they have changed since.
    var findings: [String]
}

enum DoctorNarration {
    /// What is sent, so the model's part is small and the facts are fixed.
    static let system = """
        You are Gizmo, the mechanic of a monitoring tool for local AI inference servers. Below are findings a rules engine \
        measured on one machine, each with its evidence and a suggested fix. Explain to the machine's owner, in plain English, \
        why inference is slow and what to do first. Use only what the findings say: do not invent causes, numbers or settings. \
        If findings are related, say how. Write at most 120 words, as one short paragraph followed by the steps in order. No preamble.
        """

    static func user(findings: [DoctorFinding], machine: String, stats: MachineStats?) -> String {
        var lines = ["Machine: \(machine)" + (stats?.info.chip.map { ", \($0)" } ?? "")
                     + (stats.map { String(format: ", %.0f GB memory", $0.memory.totalGB) } ?? "")]
        if let card = stats?.info.gpuName { lines.append("Graphics: \(card)") }
        lines.append("")
        for (index, finding) in findings.enumerated() {
            let severity = finding.severity >= 3 ? "serious" : finding.severity >= 2 ? "slowing things down" : "worth knowing"
            lines.append("Finding \(index + 1) (\(severity)): \(finding.title)" + (finding.subject.map { " [\($0)]" } ?? ""))
            lines.append("Evidence: \(finding.evidence)")
            lines.append("Suggested fix: \(finding.advice)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// The model's answer without its thinking, which some models write out first.
    static func clean(_ text: String) -> String {
        var text = text
        while let open = text.range(of: "<think>") {
            if let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                // Cut off while still thinking: nothing after it is an answer.
                text.removeSubrange(open.lowerBound..<text.endIndex)
            }
        }
        if let close = text.range(of: "</think>") { text.removeSubrange(text.startIndex..<close.upperBound) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text of a chat completion's answer, or what the server said was wrong.
    static func parse(_ data: Data, code: Int) -> (text: String?, problem: String?) {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if code == 200, let choices = object?["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any] {
            let text = clean(message["content"] as? String ?? "")
            return text.isEmpty ? (nil, "The model answered with nothing, or only with its thinking.") : (text, nil)
        }
        let error = (object?["error"] as? [String: Any])?["message"] as? String ?? object?["error"] as? String ?? object?["detail"] as? String
        return (nil, "The server answered \(code)" + (error.map { ": \($0)" } ?? "."))
    }

    static func body(model: String, findings: [DoctorFinding], machine: String, stats: MachineStats?) -> Data {
        let body: [String: Any] = [
            "model": model, "stream": false, "temperature": 0.2, "max_tokens": 600,
            "messages": [["role": "system", "content": system],
                         ["role": "user", "content": user(findings: findings, machine: machine, stats: stats)]],
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }
}

/// Asks a server for an explanation and keeps the latest one per machine. Nothing is asked until the user
/// presses Explain.
@MainActor
final class DoctorNarrator: ObservableObject {
    static let shared = DoctorNarrator()
    /// The server asked last time, as its place key, so the menu opens on it.
    static let serverKey = "doctorNarratorServer"
    /// Names the request to servers that list their clients.
    nonisolated static let client = "Tokenmeter Doctor"

    @Published private(set) var explanations: [String: DoctorExplanation] = [:]

    private init() {}

    /// The servers that can be asked: the ones up now, on this machine or saved here.
    var choices: [ServerSnapshot] { EngineMonitor.shared.servers.filter { $0.isUp && !$0.model.isEmpty } }

    var preferred: String? { Prefs.defaults.string(forKey: Self.serverKey) }

    /// Starts an explanation of `findings` (the machine's own, or a connected machine's) on the server with
    /// that place key. Answers false when the server isn't up or one is already being written.
    @discardableResult
    func explain(machine: String, name: String, findings: [DoctorFinding], stats: MachineStats?, server place: String) -> Bool {
        guard !findings.isEmpty, explanations[machine]?.status != "working",
              let server = choices.first(where: { $0.placeKey == place }) else { return false }
        Prefs.defaults.set(place, forKey: Self.serverKey)
        let ids = findings.map(\.id)
        explanations[machine] = DoctorExplanation(status: "working", machine: machine, model: server.model, engine: server.engine,
                                                  text: "", at: Date(), findings: ids)
        let key = Self.apiKey(for: server)
        let body = DoctorNarration.body(model: server.model, findings: findings, machine: name, stats: stats)
        let url = server.apiURL + "/chat/completions"
        Task {
            let answer = await Self.ask(url: url, key: key, body: body)
            self.explanations[machine] = DoctorExplanation(status: answer.text == nil ? "failed" : "done", machine: machine, model: server.model,
                                                           engine: server.engine, text: answer.text ?? answer.problem ?? "No answer.",
                                                           at: Date(), findings: ids)
        }
        return true
    }

    func clear(_ machine: String) { explanations[machine] = nil }

    private nonisolated static func ask(url: String, key: String, body: Data) async -> (text: String?, problem: String?) {
        guard let url = URL(string: url) else { return (nil, "The server's address isn't a valid URL.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        // A big model on a busy machine can take a while to start.
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("TokenmeterDoctor/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(client, forHTTPHeaderField: "X-Title")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return DoctorNarration.parse(data, code: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            return (nil, "The server didn't answer: \(error.localizedDescription)")
        }
    }

    /// The key the server wants: the saved engine's, else the one the engine found in this machine's settings.
    static func apiKey(for server: ServerSnapshot) -> String {
        if let saved = EngineConfigStore.shared.engines.first(where: { $0.server == server.host && $0.port == server.port }),
           let key = saved.apiKey, !key.isEmpty { return key }
        for engine in EngineMonitor.shared.engines {
            if let http = engine as? HTTPEngine, let key = http.apiKey(host: server.host, port: server.port), !key.isEmpty { return key }
            if let omlx = engine as? OMLXEngine, OMLX.isLoopback(server.host), let key = omlx.localKey(port: server.port), !key.isEmpty { return key }
        }
        if server.engine == "Kapitsa", OMLX.isLoopback(server.host) { return Prefs.apiKey }
        return ""
    }
}
