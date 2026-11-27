#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The alerts' settings as routes: this machine's own (`POST /settings`, `POST /alerts/channels`, `POST /alerts/test`
/// in Linux/Endpoints.swift call in here), and another member's from this machine's window:
///
/// - `POST /mesh/alerts`: a member reads or changes this machine's alert settings. Members only; the body and the
///   answer are sealed with the asking member's key (`MeshCrypto.seal`), since they can hold a channel's password.
/// - `POST /alerts/remote` `{"machine": <id or name>, "action": "get" | "settings" | "channels" | "test", "fields": {…}}`:
///   the window asks a member through this machine. This machine only.
/// - `POST /alerts/copy`: "Use These Channels on Every Machine": this machine's channels, ntfy topic and rate limit,
///   secrets included, go to every member it reaches. This machine only.
enum AlertRoutes {
    static let meshPath = "/mesh/alerts"
    static let remotePath = "/alerts/remote"
    static let copyPath = "/alerts/copy"
    /// A sealed question older than this is refused, so one seen on the way can't be sent again later.
    static let freshFor: TimeInterval = 300

    // MARK: This machine's settings

    /// Applies the alert settings among `fields` (switches, ntfy topic and token, rate limit, heartbeat); nil
    /// when they were kept, else what is wrong.
    @MainActor static func applySettings(_ fields: [String: Any]) -> String? {
        let defaults = Prefs.defaults
        if let address = fields[PhoneAlerts.urlKey] as? String {
            let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard address.isEmpty || PhoneAlerts.target(address) != nil else {
                return "That isn't a ntfy topic's address. It looks like https://ntfy.sh/your-topic: a server, then a topic of letters, digits, - and _."
            }
        }
        if let address = fields[AlertHeartbeat.key] as? String {
            let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard address.isEmpty || AlertChannel.web(address) != nil else {
                return "The heartbeat's address starts with https:// (or http://), such as https://hc-ping.com/your-check."
            }
        }
        var limit: AlertThrottle.Limit?
        if fields[AlertThrottle.countKey] != nil || fields[AlertThrottle.minutesKey] != nil {
            let now = AlertThrottle.limit
            let count: Int? = fields[AlertThrottle.countKey] == nil ? now.count : JSONValue.int(fields[AlertThrottle.countKey])
            let minutes: Double? = fields[AlertThrottle.minutesKey] == nil ? now.minutes : JSONValue.double(fields[AlertThrottle.minutesKey])
            guard let count, let minutes, (1...60).contains(count), (0...60).contains(minutes) else {
                return "The rate limit takes 1 to 60 alerts every 0 to 60 minutes (0 sends each as it comes)."
            }
            limit = AlertThrottle.Limit(count: count, minutes: minutes)
        }
        // Everything checked: now it is kept.
        for key in AlertCenter.Key.allCases {
            if let on = fields[key.rawValue] as? Bool { defaults.set(on, forKey: key.rawValue) }
        }
        if let address = fields[PhoneAlerts.urlKey] as? String {
            defaults.set(address.trimmingCharacters(in: .whitespacesAndNewlines), forKey: PhoneAlerts.urlKey)
        }
        // The token is never read back.
        if let token = fields[PhoneAlerts.tokenKey] as? String {
            defaults.set(token.trimmingCharacters(in: .whitespacesAndNewlines), forKey: PhoneAlerts.tokenKey)
        }
        if let limit {
            defaults.set(limit.count, forKey: AlertThrottle.countKey)
            defaults.set(limit.minutes, forKey: AlertThrottle.minutesKey)
        }
        if let address = fields[AlertHeartbeat.key] as? String {
            defaults.set(address.trimmingCharacters(in: .whitespacesAndNewlines), forKey: AlertHeartbeat.key)
            AlertHeartbeat.callSoon()
        }
        defaults.synchronize()
        return nil
    }

    /// Adds, changes or removes a channel (`{"action": "add" | "update" | "remove", …}`); nil when done.
    @MainActor static func applyChannels(_ fields: [String: Any], body: Data) -> String? {
        let id = (fields["id"] as? String) ?? ""
        switch (fields["action"] as? String ?? "").lowercased() {
        case "add":
            guard let input = try? JSONDecoder().decode(AlertChannelInput.self, from: body) else {
                return "A channel needs its kind: email, webhook, pushover or gotify."
            }
            return AlertChannelStore.add(input)
        case "update":
            return AlertChannelStore.update(id, name: fields["name"] as? String, minSeverity: fields["minSeverity"] as? String,
                                            quietFrom: fields["quietFrom"] as? String, quietTo: fields["quietTo"] as? String,
                                            secret: fields["secret"] as? String)
        case "remove":
            return AlertChannelStore.remove(id)
        default:
            return "The action is add, update or remove."
        }
    }

    /// Starts a test alert to one channel (`{"channel": …}`) or to ntfy; nil when it is on its way.
    @MainActor static func test(_ fields: [String: Any]) -> (text: String, code: Int)? {
        let channel = (fields["channel"] as? String).map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if !channel.isEmpty && channel.lowercased() != "ntfy" {
            guard AlertChannelStore.channels.contains(where: { $0.id == channel || $0.name.lowercased() == channel.lowercased() }) else {
                return ("No channel is called \(channel).", 404)
            }
            Task { @MainActor in _ = await AlertChannels.test(channel) }
            return nil
        }
        guard PhoneAlerts.target(Prefs.defaults.string(forKey: PhoneAlerts.urlKey) ?? "") != nil else {
            return ("Set the topic's address first, such as https://ntfy.sh/your-topic.", 400)
        }
        Task { @MainActor in _ = await PhoneAlerts.test() }
        return nil
    }

    // MARK: Between members

    /// What one member asks another, sealed.
    struct Question: Codable {
        var action: String
        /// The change, as `POST /settings` or `POST /alerts/channels` take it, in JSON.
        var fields: Data?
        var copy: AlertChannelCopy?
        var time: Double
    }

    /// The answer: the settings after the change, or why it wasn't made.
    struct Reply: Encodable {
        var problem: String?
        var settings: AlertSettingsAnswer
    }

    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        let mesh = MeshStore.shared
        endpoint.route("POST", meshPath) { request in
            guard let member = mesh.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            guard let sealed = request.fields["sealed"] as? String, let opened = MeshCrypto.open(sealed, key: member.token),
                  let question = try? JSONDecoder().decode(Question.self, from: opened) else {
                return .text("Send the question sealed with your key.\n", code: 400)
            }
            guard abs(Date().timeIntervalSince1970 - question.time) < freshFor else { return .text("That question is too old.\n", code: 400) }
            let fields = question.fields.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
            var problem: String?
            switch question.action {
            case "get": break
            case "settings": problem = applySettings(fields)
            case "channels": problem = applyChannels(fields, body: question.fields ?? Data())
            case "test": problem = test(fields)?.text
            case "copy":
                guard let copy = question.copy else { return .text("Send the channels to take.\n", code: 400) }
                problem = AlertChannelStore.take(copy)
            default: return .text("The action is get, settings, channels, test or copy.\n", code: 400)
            }
            if problem == nil, question.action != "get" { print("Alerts: \(member.name) changed this machine's alert settings (\(question.action)).") }
            let reply = (try? JSONEncoder().encode(Reply(problem: problem, settings: AlertSettingsAnswer()))) ?? Data()
            return TokenmeterService.json(["sealed": MeshCrypto.seal(reply, key: member.token)])
        }
        // Settings › Alerts › Settings For: another member's alerts, asked through this machine. The answer is
        // that member's settings (as GET /settings has them) or why it couldn't be asked.
        // `POST /alerts/remote` and `POST /alerts/copy` wait for the members, so the server calls `remote` and
        // `copyToAll` for them (Linux/Service.swift).
        endpoint.route("GET", "/alerts/machines") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            return TokenmeterService.json(MachinesAnswer())
        }
    }

    /// The machines whose alerts this window can set: this one, then each member.
    struct MachinesAnswer: Encodable {
        struct Machine: Encodable { let id: String; let name: String; let here: Bool; let reachable: Bool }
        let machines: [Machine]

        @MainActor init() {
            let mesh = MeshStore.shared
            machines = [Machine(id: mesh.state.machineID, name: StatusReport.machineName, here: true, reachable: true)]
                + mesh.others.sorted { $0.name.lowercased() < $1.name.lowercased() }
                    .map { Machine(id: $0.id, name: $0.name, here: false, reachable: mesh.reaches($0.id)) }
        }
    }

    /// Asks `member` a sealed question; its reply (still JSON) or what went wrong.
    @MainActor static func ask(_ member: MeshMember, _ question: Question) async -> (reply: Data?, problem: String?) {
        guard let plain = try? JSONEncoder().encode(question) else { return (nil, "The question couldn't be written.") }
        return await askSealed(member, path: meshPath, plain: plain,
                               tooOld: "\(member.name) runs a Tokenmeter from before alerts could be set from another machine. Update it first.")
    }

    /// Sends `plain` to `member`'s `path` sealed with this machine's key, and opens its sealed reply; the reply
    /// (still JSON) or what went wrong. `tooOld` is said when the member doesn't know the path.
    @MainActor static func askSealed(_ member: MeshMember, path: String, plain: Data, tooOld: String,
                                     timeout: TimeInterval = 10) async -> (reply: Data?, problem: String?) {
        let mesh = MeshStore.shared
        let address = mesh.state.keys[member.id] ?? member.addresses.first ?? ""
        guard let base = FleetStore.url(for: address), var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return (nil, "\(member.name) has no address this machine knows.")
        }
        parts.path = path
        parts.query = nil
        guard let url = parts.url else { return (nil, "The question couldn't be written.") }
        let key = mesh.state.token
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["sealed": MeshCrypto.seal(plain, key: key)])
        do {
            let (data, response) = try await MeshFetch.data(for: request, peer: address)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                if code == 404 { return (nil, tooOld) }
                let said = String(decoding: data.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return (nil, "\(member.name) answered HTTP \(code)" + (said.isEmpty ? "." : ": \(said)"))
            }
            guard let sealed = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["sealed"] as? String,
                  let reply = MeshCrypto.open(sealed, key: key) else {
                return (nil, "\(member.name)'s answer couldn't be opened.")
            }
            return (reply, nil)
        } catch {
            return (nil, "Couldn't reach \(member.name): \(error.localizedDescription)")
        }
    }

    /// `POST /alerts/remote`: one member's alert settings, read or changed.
    @MainActor static func remote(_ request: LocalRequest) async -> LocalResponse {
        if let refusal = TokenmeterService.refusal(request) { return refusal }
        let fields = request.fields
        let wanted = (fields["machine"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let mesh = MeshStore.shared
        guard let member = mesh.others.first(where: { $0.id == wanted || $0.name.lowercased() == wanted.lowercased() }) else {
            return .text("No machine of the mesh is called \(wanted).\n", code: 404)
        }
        let action = (fields["action"] as? String ?? "get").lowercased()
        guard ["get", "settings", "channels", "test"].contains(action) else { return .text("The action is get, settings, channels or test.\n", code: 400) }
        let change = (fields["fields"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let (reply, problem) = await ask(member, Question(action: action, fields: change, copy: nil, time: Date().timeIntervalSince1970))
        guard let reply else { return .text((problem ?? "No answer.") + "\n", code: 502) }
        // The member's own refusal (a bad address, say) is passed on as one; else its settings.
        let object = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
        if let refused = object["problem"] as? String { return .text(refused + "\n", code: 400) }
        guard let settings = object["settings"], let body = try? JSONSerialization.data(withJSONObject: settings) else {
            return .text("\(member.name)'s answer couldn't be read.\n", code: 502)
        }
        return LocalResponse(body: body)
    }

    /// What became of the copy on each member.
    struct CopyAnswer: Encodable {
        struct Machine: Encodable { let name: String; let done: Bool; let problem: String? }
        let machines: [Machine]
    }

    /// `POST /alerts/copy`: this machine's channels on every member it reaches.
    @MainActor static func copyToAll(_ request: LocalRequest) async -> LocalResponse {
        if let refusal = TokenmeterService.refusal(request) { return refusal }
        let mesh = MeshStore.shared
        let members = mesh.others.sorted { $0.name.lowercased() < $1.name.lowercased() }
        guard !members.isEmpty else { return .text("This machine is in no mesh, so there is no other machine to copy to.\n", code: 400) }
        let copy = AlertChannelStore.copy()
        var results: [CopyAnswer.Machine] = []
        for member in members {
            let (reply, problem) = await ask(member, Question(action: "copy", fields: nil, copy: copy, time: Date().timeIntervalSince1970))
            let refused = reply.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["problem"] as? String
            results.append(.init(name: member.name, done: reply != nil && refused == nil, problem: refused ?? problem))
        }
        return TokenmeterService.json(CopyAnswer(machines: results))
    }
}

/// One channel as Settings shows it: everything but its secret.
struct AlertChannelRow: Encodable {
    let channel: AlertChannel
    let secretSet: Bool
    let summary: String
    let status: String?

    @MainActor init(_ channel: AlertChannel) {
        self.channel = channel
        secretSet = AlertChannelStore.hasSecret(channel.id)
        summary = channel.summary
        status = AlertChannelStore.statusText(channel.id)
    }

    enum Keys: String, CodingKey { case secretSet, summary, status }

    func encode(to encoder: Encoder) throws {
        try channel.encode(to: encoder)
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(secretSet, forKey: .secretSet)
        try container.encode(summary, forKey: .summary)
        try container.encodeIfPresent(status, forKey: .status)
    }
}

/// One machine's alert settings, under the names `GET /settings` gives them, for another member's window.
/// Secrets are never in it, only whether one is set.
struct AlertSettingsAnswer: Encodable {
    let machine: String
    let alertServerDown: Bool, alertMemoryPressure: Bool, alertSwapGrowth: Bool
    let alertTooHot: Bool, alertDiskFull: Bool, alertMachineOffline: Bool
    let alertInsights: Bool, alertForecasts: Bool
    let alertNtfyURL: String
    let alertNtfyTokenSet: Bool
    let alertNtfyStatus: String?
    let alertNtfyMinSeverity: String
    let alertNtfyQuietFrom: String
    let alertNtfyQuietTo: String
    let alertRateCount: Int
    let alertRateMinutes: Double
    let alertSender: String
    let alertSenderIsHere: Bool
    let alertChannels: [AlertChannelRow]
    let alertHeartbeatURL: String
    let alertHeartbeatStatus: String?
    let notifications: Bool

    @MainActor init() {
        machine = StatusReport.machineName
        let options = AlertCenter.shared.options
        alertServerDown = options.serverDown
        alertMemoryPressure = options.memoryPressure
        alertSwapGrowth = options.swapGrowth
        alertTooHot = options.tooHot
        alertDiskFull = options.diskFull
        alertMachineOffline = options.machineOffline
        alertInsights = Prefs.defaults.bool(forKey: AlertCenter.Key.insights.rawValue)
        alertForecasts = Prefs.defaults.bool(forKey: AlertCenter.Key.forecasts.rawValue)
        alertNtfyURL = Prefs.defaults.string(forKey: PhoneAlerts.urlKey) ?? ""
        alertNtfyTokenSet = !(Prefs.defaults.string(forKey: PhoneAlerts.tokenKey) ?? "").isEmpty
        alertNtfyStatus = PhoneAlerts.status
        alertNtfyMinSeverity = AlertChannelStore.ntfySeverity.rawValue
        alertNtfyQuietFrom = AlertChannelStore.ntfyQuiet.from ?? ""
        alertNtfyQuietTo = AlertChannelStore.ntfyQuiet.to ?? ""
        let limit = AlertThrottle.limit
        alertRateCount = limit.count
        alertRateMinutes = limit.minutes
        alertSender = AlertCenter.shared.sender
        alertSenderIsHere = alertSender == StatusReport.machineName
        alertChannels = AlertChannelStore.channels.map(AlertChannelRow.init)
        alertHeartbeatURL = AlertHeartbeat.url
        alertHeartbeatStatus = AlertHeartbeat.status
        notifications = DesktopNotification.available
    }
}
#endif
