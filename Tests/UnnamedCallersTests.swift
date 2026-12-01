import Foundation

/// Insights' "isn't named" finding: a container or another computer that uses a model through an Engine Proxy
/// while no agent there reports.
extension Tests {
    static func unnamedCallers() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func called(_ list: [ProxyCaller], _ address: String, _ minutesAgo: Double, model: String = "qwen3-coder", port: Int = 18080) -> [ProxyCaller] {
            UnnamedCallers.noted(list, address: address, listenPort: port, server: "localhost:8080", model: model, at: now.addingTimeInterval(-minutesAgo * 60))
        }
        func find(_ callers: [ProxyCaller], agents: [ElsewhereAgent] = [], known: Set<String> = []) -> [Insight] {
            UnnamedCallers.findings(callers: callers, agents: agents, known: { known.contains($0) }, now: now)
        }

        // MARK: A container that calls a model, with no reporter.
        var callers: [ProxyCaller] = []
        callers = called(callers, "172.17.0.2", 20)
        callers = called(callers, "172.17.0.2", 10)
        equal(find(callers).count, 0, "two requests are somebody trying an address")
        callers = called(callers, "::ffff:172.17.0.2", 5)
        equal(callers.count, 1, "an IPv4 address written as IPv6 is the same caller")
        equal(callers.first?.requests, 3, "its requests are counted")
        let found = find(callers)
        equal(found.count, 1, "three requests from a container without a reporter open a finding")
        equal(found.first?.title, "A container is using qwen3-coder but isn't named", "it names the model")
        equal(found.first?.action, "connect-agent:docker", "its button opens Connect an Agent for a container")
        equal(found.first?.kind, "unnamed", "its kind")
        equal(found.first?.source, "engine", "a fact, not a drift: it can't be marked normal")
        equal(found.first?.server, "localhost:8080", "the server the proxy passes on to")
        equal(found.first?.evidence.observed.first?.value, "3, the last 5 min ago", "the count and how fresh it is")
        equal(found.first?.evidence.inferred.first?.grade, .inferred, "that it is a container is a guess from the address")

        // MARK: Who is left alone.
        let hello = ElsewhereAgent(agent: "claude-code", machine: "devbox", place: "docker", setUp: now.addingTimeInterval(-600), address: "172.17.0.2")
        equal(find(callers, agents: [hello]).count, 0, "a reporter said hello from there: it is named")
        var folder = ElsewhereAgent(agent: "oh-my-pi", machine: "colima", place: "docker", setUp: now.addingTimeInterval(-86_400))
        equal(find(callers, agents: [folder]).count, 1, "a reporter elsewhere that sent nothing lately doesn't cover it")
        folder.lastRequest = now.addingTimeInterval(-120)
        equal(find(callers, agents: [folder]).count, 0, "a reporter that writes to a shared folder and just named a request may be the one")
        equal(find(callers, known: ["172.17.0.2"]).count, 0, "this machine and the mesh's machines are left alone")
        equal(UnnamedCallers.findings(callers: callers, agents: [], known: { _ in false }, now: now.addingTimeInterval(3_700)).count, 0,
              "an hour without a request and it stops using the model")

        // MARK: A VM, with two models.
        var vm: [ProxyCaller] = []
        for minute in [9.0, 8.0, 7.0] { vm = called(vm, "192.168.64.5", minute, model: "gemma-3") }
        vm = called(vm, "192.168.64.5", 6, model: "qwen3")
        let other = find(vm + callers)
        equal(other.count, 2, "each address is its own finding")
        let remote = other.first { $0.rule == "unnamed|192.168.64.5" }
        equal(remote?.title, "A VM or another computer is using gemma-3 but isn't named", "the model it asks most")
        equal(remote?.action, "connect-agent:remote", "its button opens Connect an Agent for another computer")
        expect(remote?.summary.contains("4 requests came from 192.168.64.5") == true, "the summary counts all its requests")
        expect(remote?.evidence.observed.contains { $0.label == "Models" && $0.value == "gemma-3, qwen3" } == true, "both models are listed")

        // MARK: Kept a day.
        let old = called([], "172.17.0.9", 25 * 60)
        equal(called(old, "172.17.0.2", 0).map(\.address), ["172.17.0.2"], "a caller silent for a day is forgotten")
        equal(UnnamedCallers.place("172.31.4.4").place, "docker", "Docker's range ends at 172.31")
        equal(UnnamedCallers.place("172.32.0.1").place, "remote", "past it is another computer")
        equal(UnnamedCallers.place("10.0.2.15").place, "remote", "so is a VM's address")

        // MARK: A finding that goes when the reporter arrives.
        let opened = InsightStore.merge([], found, now: now)
        let closed = InsightStore.merge(opened, [], now: now.addingTimeInterval(60))
        equal(closed.first?.state, "resolved", "once named, the finding resolves")
    }
}
