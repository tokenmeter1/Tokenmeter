import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Alerts on a phone, through ntfy (https://ntfy.sh, or a ntfy server of your own): the service sends each alert it
/// would show on the desktop to a topic (through `AlertChannels`, after the rate limit), and the ntfy app on an iPhone or Android phone shows it as a notification.
/// No push server of Tokenmeter's own is needed, and nothing is sent until a topic is set in Settings › Alerts.
///
/// A topic on ntfy.sh can be read by anyone who knows its name, so the name Tokenmeter suggests is long and random;
/// a server of your own can ask for an access token, which is sent as `Authorization: Bearer`.
enum PhoneAlerts {
    /// The topic's address, such as "https://ntfy.sh/tokenmeter-4k2q9x7m1c8v3b6n", and the access token if any.
    static let urlKey = "alertNtfyURL"
    static let tokenKey = "alertNtfyToken"

    /// Where alerts go: the ntfy server and the topic on it.
    struct Target: Equatable {
        /// The server's address with no path, such as "https://ntfy.sh".
        var server: String
        var topic: String
    }

    /// The server and topic in an address such as "https://ntfy.sh/mytopic" or "ntfy.example.com:8080/alerts"
    /// (HTTPS when no scheme is given); nil when it isn't one. A topic is 1 to 64 letters, digits, - and _.
    static func target(_ text: String) -> Target? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.query == nil, parts.fragment == nil, parts.user == nil else { return nil }
        let path = parts.path.split(separator: "/")
        guard path.count == 1, let topic = path.first.map(String.init), validTopic(topic) else { return nil }
        let port = parts.port.map { ":\($0)" } ?? ""
        return Target(server: "\(scheme)://\(host)\(port)", topic: topic)
    }

    static func validTopic(_ topic: String) -> Bool {
        (1...64).contains(topic.count) && topic.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// A new topic on ntfy.sh that nobody will guess: "https://ntfy.sh/tokenmeter-" and 20 random letters and digits.
    static func newTopic() -> String {
        let letters = Array("abcdefghijkmnopqrstuvwxyz23456789")
        var generator = SystemRandomNumberGenerator()
        return "https://ntfy.sh/tokenmeter-" + String((0..<20).map { _ in letters.randomElement(using: &generator)! })
    }

    /// The JSON ntfy takes at its server's root (its JSON form keeps any language's letters intact, where headers
    /// would not): the alert's title and text, this machine's name as a tag beside the ⚠️, and a link to the web
    /// dashboard when there is one that a phone away from home can open.
    static func message(_ alert: MonitorAlert, to target: Target, machine: String, link: String?) -> Data {
        var fields: [String: Any] = ["topic": target.topic, "title": alert.title, "message": alert.body,
                                     "priority": priority(alert), "tags": [tag(alert), alert.machine ?? machine]]
        if let link { fields["click"] = link }
        return (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
    }

    /// ntfy's priority: 5 (urgent) for Critical, 4 for Warning, 3 for Info and every all clear.
    static func priority(_ alert: MonitorAlert) -> Int {
        alert.resolved ? 3 : alert.severity == .critical ? 5 : alert.severity == .warning ? 4 : 3
    }

    /// The emoji ntfy shows beside the title: ✅ for an all clear, 🚨 Critical, ⚠️ Warning, ℹ️ Info.
    static func tag(_ alert: MonitorAlert) -> String {
        alert.resolved ? "white_check_mark" : alert.severity == .critical ? "rotating_light" : alert.severity == .warning ? "warning" : "information_source"
    }

    /// The request that sends `alert`, or nil when no topic is set (or the one set isn't valid).
    static func request(_ alert: MonitorAlert, address: String, token: String, machine: String, link: String?) -> URLRequest? {
        guard let target = target(address), let url = URL(string: target.server + "/") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = message(alert, to: target, machine: machine, link: link)
        return request
    }

    // MARK: Sending

    /// The web dashboard's address for a notification's link, set by the service (it knows its port and
    /// Tailscale's name for this machine); nil sends none.
    @MainActor static var dashboard: () -> String? = { nil }

    /// What happened to the last alert sent, for Settings: "Sent 14:05" or why it wasn't.
    @MainActor private(set) static var last: (at: Date, problem: String?)?

    /// Alerts sent in the last hour. A burst (Insights finding a dozen things at once) stops at `hourly`, so a
    /// public ntfy server doesn't start refusing the topic.
    @MainActor private static var sent: [Date] = []
    static let hourly = 20

    /// Sends `alert` to the phone and says what went wrong, or nil when ntfy took it (`AlertChannels`). The answer
    /// is noted in `last` for Settings.
    @MainActor static func deliver(_ alert: MonitorAlert) async -> String? {
        let defaults = Prefs.defaults
        let address = defaults.string(forKey: urlKey) ?? ""
        guard !address.isEmpty else { return "No topic is set" }
        let now = Date()
        sent.removeAll { now.timeIntervalSince($0) > 3600 }
        guard sent.count < hourly else { return "\(hourly) went to ntfy in the last hour, so this one wasn't sent" }
        guard let request = request(alert, address: address, token: defaults.string(forKey: tokenKey) ?? "",
                                    machine: StatusReport.machineName, link: dashboard()) else {
            last = (now, "The topic's address isn't one ntfy takes")
            return last?.problem
        }
        sent.append(now)
        let problem = await deliver(request)
        last = (Date(), problem)
        return problem
    }

    /// Sends a test alert now and says what came back: nil when ntfy took it.
    @MainActor static func test() async -> String? {
        let defaults = Prefs.defaults
        let alert = MonitorAlert(id: "test", title: "Tokenmeter can reach this phone",
                                 body: "Alerts from \(StatusReport.machineName) will show here.")
        guard let request = request(alert, address: defaults.string(forKey: urlKey) ?? "", token: defaults.string(forKey: tokenKey) ?? "",
                                    machine: StatusReport.machineName, link: dashboard()) else {
            return "Set the topic's address first, such as https://ntfy.sh/your-topic."
        }
        let problem = await deliver(request)
        last = (Date(), problem)
        return problem
    }

    /// Posts the request and says what went wrong, or nil.
    private static func deliver(_ request: URLRequest) async -> String? {
        do {
            let (data, response) = try await HTTPFetch.data(for: request)
            guard let http = response as? HTTPURLResponse else { return "No answer" }
            if (200..<300).contains(http.statusCode) { return nil }
            // ntfy explains a refusal in JSON: {"code": 40301, "error": "forbidden", …}.
            let said = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            return problem(status: http.statusCode, said: said)
        } catch {
            return "Couldn't reach \(request.url?.host ?? "the server"): \(error.localizedDescription)"
        }
    }

    /// A refusal in words.
    static func problem(status: Int, said: String?) -> String {
        switch status {
        case 401, 403: return "The server refused the topic: it needs an access token, or this one may not publish to it"
        case 429: return "The server says too many alerts were sent; it takes them again later"
        default: return "The server answered HTTP \(status)" + (said.map { " (\($0))" } ?? "")
        }
    }

    /// Settings' line about the last alert: "Last sent at 14:05." or "Last try at 14:05: …".
    @MainActor static var status: String? {
        guard let last else { return nil }
        let time = DateFormatter.localizedString(from: last.at, dateStyle: .none, timeStyle: .short)
        return last.problem.map { "Last try at \(time): \($0)." } ?? "Last sent at \(time)."
    }
}
