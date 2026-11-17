import Foundation

/// The session X-ray: replies grouped into sessions, the gaps told apart by why the reply before stopped, tasks
/// from your prompt to the final answer, and the engine's own rows told once.
extension Tests {
    static func xRay() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func reply(_ start: Double, _ seconds: Double, prompt: Int, stop: String?, error: String? = nil, model: String = "qwen3",
                   session: String? = "s1") -> SavedReply {
            SavedReply(time: t0.addingTimeInterval(start + seconds).timeIntervalSince1970, agent: "oh-my-pi", session: session,
                       project: "/home/j/tokenmeter", server: "localhost:8000", model: model, prompt: prompt, cached: prompt / 2,
                       output: 300, durationMs: seconds * 1000, ttftMs: 1500, stop: stop, error: error)
        }
        let replies = [
            // Task 1: two tool calls, then the answer.
            reply(0, 10, prompt: 10_000, stop: "toolUse"),
            reply(15, 10, prompt: 12_000, stop: "toolUse"),
            reply(28, 12, prompt: 14_000, stop: "stop"),
            // Two minutes of you reading, then task 2: an error, its retry, a compaction onto a bigger model.
            reply(160, 10, prompt: 15_000, stop: "error", error: "rate limited"),
            reply(172, 10, prompt: 15_100, stop: "toolUse"),
            reply(190, 10, prompt: 5_000, stop: "stop", model: "qwen3-big"),
        ]
        // The engine's row for the third reply (same server, same moment): told once, from the agent's side.
        var engineRow = LoggedRequest(server: "localhost:8000", engine: "oMLX", model: "qwen3", requests: 1, prompt: 14_000, cached: 7000,
                                      output: 300, at: t0.addingTimeInterval(41))
        engineRow.perRequest = true
        // Another server with no agent and no session: two bursts two hours apart, so two sessions by quiet time.
        func row(_ at: Double, server: String = "localhost:8080", session: String? = nil) -> LoggedRequest {
            var row = LoggedRequest(server: server, engine: "llama.cpp", model: "gemma", requests: 1, prompt: 800, cached: 0, output: 100,
                                    at: t0.addingTimeInterval(at))
            row.perRequest = true
            row.totalMs = 3000
            row.session = session
            row.finish = "stop"
            return row
        }
        let rows = [engineRow, row(0), row(30), row(60), row(7200), row(7260),
                    row(100, server: "localhost:8090", session: "abc"), row(400, server: "localhost:8090", session: "abc")]

        let groups = XRay.groups(replies: replies, rows: rows, since: t0.addingTimeInterval(-60))
        equal(groups.filter { $0.source == "agent" }.count, 1, "one agent session")
        equal(groups.filter { $0.source == "quiet" }.count, 2, "two quiet sessions two hours apart")
        equal(groups.filter { $0.source == "engine" }.count, 1, "one engine conversation")
        equal(groups.first { $0.source == "agent" }?.calls.count, 6, "the engine's row for a reply isn't a seventh call")
        expect(!groups.contains { $0.source != "agent" && $0.key.hasPrefix("localhost:8000") }, "the reported engine row joins no other session")

        // The machine: 20 W idle most of the hour, 50 W in the minutes around the session.
        let minutes = (0..<60).map { minute -> MachineSample in
            let time = t0.addingTimeInterval(Double(minute - 30) * 60)
            return MachineSample(time: time, watts: time >= t0.addingTimeInterval(-120) && time <= t0.addingTimeInterval(300) ? 50 : 20)
        }
        let power = XRay.Power(MachineHistory(recent: [], minutes: minutes))
        equal(power?.idle, 20, "idle draw is the low end of the hour")

        let story = XRay.story(groups.first { $0.source == "agent" }!, power: power, machine: "studio")
        let session = story.session
        equal(session.tasks, 2, "two prompts to a final answer")
        equal(session.finishedTasks, 2, "both finished")
        equal(session.knowsStops, true, "the agent says why each reply stopped")
        equal(story.tasks.first?.calls, 3, "task 1 took three requests")
        expect(abs((story.tasks.first?.modelSeconds ?? 0) - 32) < 0.01, "task 1: 32 s of model time, got \(story.tasks.first?.modelSeconds ?? -1)")
        expect(abs((story.tasks.first?.toolSeconds ?? 0) - 8) < 0.01, "task 1: 8 s of tools, got \(story.tasks.first?.toolSeconds ?? -1)")
        expect(abs(session.idleSeconds - 120) < 0.01, "two minutes waiting for you, got \(session.idleSeconds)")
        equal(story.gaps.map(\.kind), ["tool", "tool", "idle", "unknown", "tool"], "gaps told by the stop before them")
        equal(story.tasks.last?.retries, 1, "the error was retried")
        equal(session.retries, 1, "one retry")
        equal(session.errors, 1, "one error")
        equal(session.compactions, 1, "15k to 5k is a compaction")
        equal(session.switches, 1, "one model switch")
        equal(session.models, ["qwen3", "qwen3-big"], "models in order")
        equal(session.peakContext, 15_100, "the context peaked at 15,100")
        equal(session.evidence, .timed, "the agent clocked every request")
        equal(story.marks.map(\.kind), ["error", "retry", "switch", "compaction"], "what happened, in order")
        // 62 s of model time at 30 W above idle: about 0.52 Wh.
        expect(abs((session.energyWh ?? 0) - 62 * 30 / 3600) < 0.01, "energy above idle while the model ran, got \(session.energyWh ?? -1)")
        expect(story.notes.first?.contains("oh-my-pi's own session id") == true, "says how it was found")
        equal(story.machine, "studio", "whose watts")

        // Quiet-time sessions, with stop reasons from the engine.
        let quiet = XRay.story(groups.first { $0.source == "quiet" && $0.calls.count == 3 }!)
        equal(quiet.session.tasks, 3, "each reply ended a turn")
        expect(abs(quiet.session.idleSeconds - 54) < 0.01, "two gaps of 27 s waiting, got \(quiet.session.idleSeconds)")
        equal(quiet.session.energyWh, nil, "no power history, no energy")
        expect(quiet.notes.first?.hasPrefix("Guessed from quiet time") == true, "says it was guessed")

        // The list: newest first, with no hint when an agent reports.
        let list = XRay.list(replies: replies, rows: rows, days: 1, now: t0.addingTimeInterval(7300))
        equal(list.sessions.count, 4, "every session in the day")
        equal(list.sessions.first?.source, "quiet", "the latest burst first")
        equal(list.hint, nil, "no hint when an agent reports")
        let quietOnly = XRay.list(replies: [], rows: rows, days: 1, now: t0.addingTimeInterval(7300))
        expect(quietOnly.hint?.contains("Coding Agents") == true, "suggests an agent reporter")
        equal(XRay.quietBreak([]), 300, "at least five minutes of quiet")
    }
}
