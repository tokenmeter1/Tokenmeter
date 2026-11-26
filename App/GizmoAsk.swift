import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Combine)
import Combine
#endif

// Ask Gizmo: a question about the page showing, in your own words, answered by one of the models being monitored,
// as the Doctor's Explain button is (App/DoctorNarrator.swift). It is off until switched on (Settings, Gizmo on
// Pages) and never runs by itself. The model gets only what Gizmo knows about the page: what each of its figures is
// (App/GizmoGlossary.swift) and his notes on it now. Nothing leaves the machine but the request to its own server.
struct GizmoAnswerToQuestion: Codable, Equatable {
    /// "working", "done" or "failed".
    var status: String
    var page: String
    var question: String
    /// The model that answered, and its engine.
    var model: String
    var engine: String
    /// The answer, or why there is none.
    var text: String
    var at: Date
}

enum GizmoAsking {
    static let system = """
        You are Gizmo, the small android guide of Tokenmeter, a monitor for local AI inference servers. The user is looking \
        at one page of the app and asks you about it. Below are the figures on that page, each with what it means, and your \
        notes about the page right now. Answer the question in plain English in at most 80 words, using only what is below; \
        say which figure to look at when it helps. If the answer isn't there, say so and point to the figure closest to it. \
        Do not invent numbers or settings. No preamble.
        """

    /// The longest question sent.
    static let questionLimit = 300

    static func user(page: String, question: String, notes: [GizmoNote]) -> String {
        var lines = ["Page: \(GizmoGuide.title(page))", "", "Figures on the page:"]
        for figure in GizmoGlossary.figures(on: page) { lines.append("- \(figure.title): \(figure.what)") }
        lines.append("")
        lines.append(notes.isEmpty ? "Your notes: nothing stands out right now." : "Your notes:")
        for note in notes { lines.append("- \(note.text)") }
        lines.append("")
        lines.append("Question: \(String(question.prefix(questionLimit)))")
        return lines.joined(separator: "\n")
    }

    static func body(model: String, page: String, question: String, notes: [GizmoNote]) -> Data {
        let body: [String: Any] = [
            "model": model, "stream": false, "temperature": 0.2, "max_tokens": 400,
            "messages": [["role": "system", "content": system],
                         ["role": "user", "content": user(page: page, question: question, notes: notes)]],
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }
}

/// Asks a server and keeps the latest answer. Nothing is asked unless Ask Gizmo is on and a question is sent.
@MainActor
final class GizmoAsker: ObservableObject {
    static let shared = GizmoAsker()
    nonisolated static let client = "Tokenmeter Gizmo"

    @Published private(set) var latest: GizmoAnswerToQuestion?

    private init() {}

    /// Starts an answer, on the server the Doctor's Explain last used, else the first one up. Nil when it started,
    /// else why not.
    func ask(page: String, question: String) -> String? {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard GizmoStore.shared.state.guide.ask else { return "Ask Gizmo is off. Switch it on under Settings, Gizmo on Pages." }
        guard !question.isEmpty else { return "Ask a question." }
        guard latest?.status != "working" else { return "Gizmo is still answering the last question." }
        let choices = DoctorNarrator.shared.choices
        guard let server = choices.first(where: { $0.placeKey == DoctorNarrator.shared.preferred }) ?? choices.first else {
            return "No model is loaded on this machine's servers to answer with."
        }
        let page = GizmoGuide.page(page)
        let notes = GizmoStore.shared.guideNotes(page)
        latest = GizmoAnswerToQuestion(status: "working", page: page, question: question, model: server.model, engine: server.engine,
                                       text: "", at: Date())
        let key = DoctorNarrator.apiKey(for: server)
        let body = GizmoAsking.body(model: server.model, page: page, question: question, notes: notes)
        let url = server.apiURL + "/chat/completions"
        Task {
            let answer = await Self.send(url: url, key: key, body: body)
            self.latest = GizmoAnswerToQuestion(status: answer.text == nil ? "failed" : "done", page: page, question: question,
                                                model: server.model, engine: server.engine,
                                                text: answer.text ?? answer.problem ?? "No answer.", at: Date())
        }
        return nil
    }

    private nonisolated static func send(url: String, key: String, body: Data) async -> (text: String?, problem: String?) {
        guard let url = URL(string: url) else { return (nil, "The server's address isn't a valid URL.") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("TokenmeterGizmo/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(client, forHTTPHeaderField: "X-Title")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await HTTPFetch.data(for: request)
            return DoctorNarration.parse(data, code: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            return (nil, "The server didn't answer: \(error.localizedDescription)")
        }
    }
}
