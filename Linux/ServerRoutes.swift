#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// What the KDE app's Servers section asks: the list of machines (this one first, then the ones added under
/// Other Machines), and one machine's page with its figures, charts and the inference servers on it.
extension TokenmeterService {
    @MainActor static func registerServerRoutes() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/servers") { _ in encoded(ServersAnswer()) }
        // The Monitor's GPU Load chart: a line for every machine, this one first, and this machine's memory.
        endpoint.route("GET", "/gpu") { request in
            let span = request.value("span") ?? "minutes"
            return encoded(GPUAnswer(lines: GPULoad.lines(span: ["minutes", "hour", "day"].contains(span) ? span : "minutes")))
        }
        endpoint.route("GET", "/server") { request in
            let id = request.value("id") ?? "here"
            guard let answer = ServerAnswer(id: id, span: request.value("span") ?? "minutes") else {
                return .text("No machine has that id. Use \"here\" or an address listed under Other Machines.\n", code: 404)
            }
            return encoded(answer)
        }
        // Asks one of this machine's servers to put a machine's findings into plain words. The answer comes with
        // the machine's page once it is written.
        endpoint.route("POST", "/doctor/explain") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            let id = fields["id"] as? String ?? "here"
            guard let place = fields["server"] as? String, let page = ServerAnswer(id: id, span: "minutes") else {
                return .text("Send JSON with id (\"here\" or a machine's address) and server (one of the page's narrators).\n", code: 400)
            }
            guard DoctorNarrator.shared.explain(machine: id, name: page.name, findings: page.doctor ?? [], stats: page.stats, server: place) else {
                return .text("Nothing to explain, that server isn't up, or an explanation is already being written.\n", code: 409)
            }
            return encoded(ServerAnswer(id: id, span: "minutes"))
        }
        // Dig Deeper: a machine's slowest requests lately, and one request's timeline and diagnosis.
        endpoint.route("GET", "/dig") { request in
            let id = request.value("id") ?? "here"
            let days = min(max(request.value("days").flatMap(Double.init) ?? 1, 0.04), Double(RequestLogStore.keepDays))
            let search = request.value("q") ?? ""
            return encoded(DigList(machine: id, days: days, search: search,
                                   requests: DigDeeperSource.slowest(machine: id, days: days, matching: search)))
        }
        endpoint.route("GET", "/dig/request") { request in
            guard let id = request.value("request"),
                  let report = DigDeeperSource.report(machine: request.value("id") ?? "here", id: id) else {
                return .text("No request has that id on that machine. Pick one from GET /dig.\n", code: 404)
            }
            return encoded(report)
        }
        // The price of electricity, which every machine's energy is costed at.
        endpoint.route("POST", "/servers") { request in
            if let refusal = refusal(request) { return refusal }
            let fields = request.fields
            guard let rate = JSONValue.double(fields["rate"]) ?? (fields["rate"] as? String).flatMap(Double.init), rate.isFinite, rate >= 0 else {
                return .text("Send JSON with rate: what a kilowatt-hour costs, and optionally currency.\n", code: 400)
            }
            ElectricityRate.set(rate, currency: fields["currency"] as? String)
            return encoded(ServersAnswer())
        }
    }

    /// `GET /gpu`: the GPU Load chart's lines.
    private struct GPUAnswer: Encodable {
        let lines: [GPULoadLine]
    }

    /// `GET /dig`: the requests to pick from.
    private struct DigList: Encodable {
        let machine: String
        let days: Double
        /// The words the list was searched by (model, server or date); empty for the slowest of all.
        let search: String
        let requests: [DigDeeper.Slow]
    }

    /// With the status report's encoder, so dates read as in `GET /status`.
    private static func encoded<T: Encodable>(_ value: T) -> LocalResponse {
        LocalResponse(body: (try? StatusReport.encode(value)) ?? Data("{}".utf8))
    }

    /// One row of the sidebar's Servers list.
    private struct ServerRow: Encodable {
        /// "here" for this machine, else the address it was added by.
        let id: String
        let name: String
        let chip: String?
        let address: String
        let local: Bool
        let online: Bool
        /// Whether it reports its own figures (a Tokenmeter from before the Servers page doesn't).
        let supported: Bool
        let watts: Double?
        let cpu: Double?
        let gpu: Double?
        let memory: Double?

        init(id: String, name: String, chip: String?, address: String, local: Bool, online: Bool, stats: MachineStats?) {
            self.id = id; self.name = name; self.chip = chip; self.address = address; self.local = local; self.online = online
            supported = stats != nil
            watts = stats?.power?.watts
            cpu = stats?.cpu.percent
            gpu = stats?.gpu?.percent
            memory = stats.flatMap { $0.memory.totalGB > 0 ? $0.memory.usedGB / $0.memory.totalGB * 100 : nil }
        }
    }

    /// `GET /servers`: this machine, then every other machine added in Settings, and the electricity price.
    private struct ServersAnswer: Encodable {
        let servers: [ServerRow]
        let rate: Double
        let currency: String

        @MainActor init() {
            let here = MachineMonitor.shared.current
            var rows = [ServerRow(id: "here", name: StatusReport.machineName, chip: here?.info.chip ?? GPUStats.chipName, address: "",
                                  local: true, online: true, stats: here)]
            for peer in FleetStore.shared.peers {
                rows.append(ServerRow(id: peer.address, name: peer.report?.host ?? peer.address, chip: peer.report?.chip, address: peer.address,
                                      local: false, online: peer.isOnline, stats: peer.isOnline ? peer.report?.machine : nil))
            }
            servers = rows
            rate = ElectricityRate.perKWh
            currency = ElectricityRate.currency
        }
    }

    /// `GET /server?id=<here|address>&span=<minutes|hour|day>`: one machine's page.
    private struct ServerAnswer: Encodable {
        /// A chart point; `t` in seconds since 1970, the rest as in `MachineSample`.
        struct Point: Encodable {
            let t: Double
            let cpu: Double?, gpu: Double?, memory: Double?
            let watts: Double?, cpuWatts: Double?, gpuWatts: Double?
            let cpuTemp: Double?, gpuTemp: Double?
            let read: Double?, write: Double?, received: Double?, sent: Double?
            let tps: Double?, requests: Double?

            init(_ sample: MachineSample) {
                t = sample.time.timeIntervalSince1970
                cpu = sample.cpu; gpu = sample.gpu; memory = sample.memory
                watts = sample.watts; cpuWatts = sample.cpuWatts; gpuWatts = sample.gpuWatts
                cpuTemp = sample.cpuTemp; gpuTemp = sample.gpuTemp
                read = sample.read; write = sample.write; received = sample.received; sent = sample.sent
                tps = sample.tps; requests = sample.requests
            }
        }
        /// An inference server on the machine, with its share of the memory (0 to 1) and of the power (watts).
        struct Engine: Encodable {
            let server: StatusReport.Server
            let memory: Double?
            let watts: Double?
        }

        let id: String
        let name: String
        let address: String
        let local: Bool
        let online: Bool
        let supported: Bool
        let seen: Date?
        /// Why that machine isn't answering, from its last ask.
        let problem: String?
        let stats: MachineStats?
        /// Each graphics card's own figures in words (`MachineStats.cardFacts`).
        let cards: [GPUCardFacts]
        /// The rest of what the machine says, in words and by group (`MachineStats.detailFacts`).
        let details: [MachineFactGroup]
        let points: [Point]
        let engines: [Engine]
        let rate: Double
        let currency: String
        /// Tokens written and read today on that machine, for tokens per watt-hour over the day.
        let todayOutput: Int
        let todayPrompt: Int
        /// The cloud model chosen on the Usage page and what a million of its output tokens cost, in dollars.
        let cloudModel: String
        let cloudOutput: Double
        /// What the Doctor found slowing that machine's servers down, most serious first; left out when that
        /// machine's Tokenmeter is from before the Doctor. `doctorChecks` says what it looks at.
        let doctor: [DoctorFinding]?
        let doctorChecks: String
        /// The servers here that can put the findings into words, the one asked last time, and the latest
        /// explanation with whether the findings have changed since it was written.
        struct Narrator: Encodable {
            let id: String
            let title: String
        }
        let narrators: [Narrator]
        let narrator: String
        let explanation: DoctorExplanation?
        let explanationStale: Bool

        @MainActor init?(id: String, span: String) {
            let servers: [StatusReport.Server]
            let history: MachineHistory?
            self.id = id
            if id == "here" {
                name = StatusReport.machineName
                address = ""
                local = true
                online = true
                seen = Date()
                problem = nil
                stats = MachineMonitor.shared.current
                history = MachineMonitor.shared.history
                servers = EngineMonitor.shared.servers.map(StatusReport.server)
                let today = UsageStore.shared.usage(on: Date())
                todayOutput = today?.output ?? 0
                todayPrompt = today?.prompt ?? 0
                doctor = DoctorStore.shared.findings
            } else {
                guard let peer = FleetStore.shared.peers.first(where: { $0.address == id }) else { return nil }
                name = peer.report?.host ?? peer.address
                address = peer.address
                local = false
                online = peer.isOnline
                seen = peer.seen
                problem = peer.problem
                stats = peer.report?.machine
                history = FleetStore.shared.machineHistories[peer.address]
                servers = peer.report?.servers ?? []
                todayOutput = peer.report?.today.output ?? 0
                todayPrompt = peer.report?.today.prompt ?? 0
                doctor = peer.isOnline ? peer.report?.doctor : nil
            }
            doctorChecks = Doctor.checks
            let narrator = DoctorNarrator.shared
            narrators = narrator.choices.map { Narrator(id: $0.placeKey, title: "\($0.model) · \($0.engine)") }
            self.narrator = narrators.first { $0.id == narrator.preferred }?.id ?? narrators.first?.id ?? ""
            let written = narrator.explanations[id], found = (doctor ?? []).map(\.id)
            explanation = written
            explanationStale = written.map { $0.status == "done" && $0.findings != found } ?? false
            supported = stats != nil
            cards = stats?.cardFacts ?? []
            details = stats?.detailFacts ?? []
            points = (history?.samples(span) ?? []).map(Point.init)
            engines = EngineShare.shares(servers, memoryTotalGB: stats?.memory.totalGB ?? 0, watts: online ? stats?.power?.watts : nil)
                .map { Engine(server: $0.server, memory: $0.memory, watts: $0.watts) }
            rate = ElectricityRate.perKWh
            currency = ElectricityRate.currency
            let cloud = CloudPrices.shared.model(Prefs.defaults.string(forKey: TokenmeterService.costModelKey) ?? "sonnet")
            cloudModel = cloud.name
            cloudOutput = cloud.output
        }
    }
}
#endif
