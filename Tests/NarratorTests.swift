import Foundation

/// The Doctor's narrator: what is sent to the model, and what is made of its answer.
extension Tests {
    static func narrator() {
        let finding = DoctorFinding(id: "thermal", kind: "thermal", severity: 2, title: "Slowing down to cool off",
                                    evidence: "CPU 97 °C.", advice: "Give it air.", subject: nil)
        let queue = DoctorFinding(id: "queue:a", kind: "queue", severity: 1, title: "Requests are waiting in line",
                                  evidence: "2 requests are waiting.", advice: "Add slots.", subject: "qwen3")
        var stats = MachineStats(time: Date())
        stats.info.chip = "Apple M3 Max"
        stats.memory.totalGB = 64
        let user = DoctorNarration.user(findings: [finding, queue], machine: "studio", stats: stats)
        expect(user.hasPrefix("Machine: studio, Apple M3 Max, 64 GB memory"), "the machine comes first: \(user)")
        expect(user.contains("Finding 1 (slowing things down): Slowing down to cool off\nEvidence: CPU 97 °C.\nSuggested fix: Give it air."), "each finding with its evidence and fix")
        expect(user.contains("Finding 2 (worth knowing): Requests are waiting in line [qwen3]"), "and the model it is about")

        let body = (try? JSONSerialization.jsonObject(with: DoctorNarration.body(model: "qwen3", findings: [finding], machine: "studio", stats: nil))) as? [String: Any]
        equal(body?["model"] as? String, "qwen3", "the request names the model")
        equal(body?["stream"] as? Bool, false, "and isn't streamed")
        equal((body?["messages"] as? [[String: Any]])?.count, 2, "a system and a user message")

        equal(DoctorNarration.clean("<think>hmm\nhot</think>\n\nIt is too hot. "), "It is too hot.", "thinking is dropped")
        equal(DoctorNarration.clean("reasoning…</think>Clear the vents."), "Clear the vents.", "a closing tag alone too")
        equal(DoctorNarration.clean("<think>still going"), "", "an answer cut off while thinking is no answer")

        let good = Data(#"{"choices":[{"message":{"role":"assistant","content":"<think>x</think>Your Mac is throttling."}}]}"#.utf8)
        equal(DoctorNarration.parse(good, code: 200).text, "Your Mac is throttling.", "the answer's text")
        let empty = Data(#"{"choices":[{"message":{"content":"<think>only thinking"}}]}"#.utf8)
        expect(DoctorNarration.parse(empty, code: 200).problem?.contains("nothing") == true, "an empty answer is a failure")
        let refused = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
        equal(DoctorNarration.parse(refused, code: 401).problem, "The server answered 401: Invalid API key", "the server's own error is passed on")
        equal(DoctorNarration.parse(Data("oops".utf8), code: 500).problem, "The server answered 500.", "anything else gives the code")
    }
}
