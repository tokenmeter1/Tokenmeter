import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One place alerts go besides this desktop and ntfy (App/PhoneAlerts.swift): an email address, a webhook (as it
/// is, or shaped for Slack or Discord), Pushover or Gotify. Its secret (the mail password, the webhook's signing
/// secret, the Pushover or Gotify app token) is kept apart, in `AlertChannelStore`, and never read back.
struct AlertChannel: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case email, webhook, pushover, gotify
        var title: String {
            switch self {
            case .email: return "Email"
            case .webhook: return "Webhook"
            case .pushover: return "Pushover"
            case .gotify: return "Gotify"
            }
        }
    }

    /// What a webhook is sent: Tokenmeter's own JSON, or the message Slack's or Discord's incoming webhooks take.
    enum Format: String, Codable, CaseIterable, Sendable {
        case generic, slack, discord
        var title: String { self == .generic ? "Generic JSON" : self == .slack ? "Slack" : "Discord" }
    }

    /// How the mail server is reached: STARTTLS (usually port 587), TLS from the start (465), or neither.
    enum Security: String, Codable, CaseIterable, Sendable {
        case starttls, tls, none
    }

    var id: String
    var kind: Kind
    var name: String
    /// The lowest severity it takes.
    var minSeverity: AlertSeverity = .info
    /// Quiet hours, "23:00" to "07:00" in this machine's time: only Critical alerts go then.
    var quietFrom: String?
    var quietTo: String?
    /// The webhook's address, or the Gotify server's.
    var url: String?
    var format: Format?
    /// The Pushover user key, or the mail server's user name.
    var user: String?
    /// The mail server, its port and how it is reached, the sender and the recipients.
    var server: String?
    var port: Int?
    var security: Security?
    var from: String?
    var to: [String]?

    /// One line for Settings and the command: where it goes, without the secret.
    var summary: String {
        switch kind {
        case .email: return "\(server ?? ""):\(port ?? 0) → \((to ?? []).joined(separator: ", "))"
        case .webhook: return (URL(string: url ?? "")?.host ?? url ?? "") + " · " + (format ?? .generic).title
        case .pushover: return "user key …" + String((user ?? "").suffix(4))
        case .gotify: return URL(string: url ?? "")?.host ?? url ?? ""
        }
    }
}

/// What a channel was given: everything an `AlertChannel` holds, and its secret.
struct AlertChannelInput: Codable, Sendable {
    var kind: String
    var name: String?
    var minSeverity: String?
    var quietFrom: String?
    var quietTo: String?
    var url: String?
    var format: String?
    var user: String?
    var server: String?
    var port: Int?
    var security: String?
    var from: String?
    var to: [String]?
    var secret: String?
}

// MARK: Rules

extension AlertChannel {
    /// Why `alert` isn't for this channel now (quiet hours, or below its lowest severity), or nil when it is.
    /// An all clear goes wherever its alert went: it is judged by the alert's severity.
    static func skip(_ alert: MonitorAlert, minSeverity: AlertSeverity, quietFrom: String?, quietTo: String?, now: Date,
                     calendar: Calendar = .current) -> String? {
        if alert.severity < minSeverity { return "Below \(minSeverity.label)" }
        if alert.severity != .critical, inQuiet(quietFrom, quietTo, now: now, calendar: calendar) { return "Quiet hours" }
        return nil
    }

    /// Minutes after midnight in "HH:MM", or nil when it isn't a time.
    static func minutes(_ text: String?) -> Int? {
        guard let parts = text?.split(separator: ":"), parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]),
              (0..<24).contains(hours), (0..<60).contains(minutes) else { return nil }
        return hours * 60 + minutes
    }

    /// Whether `now` falls within quiet hours, which may run past midnight.
    static func inQuiet(_ from: String?, _ to: String?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let start = minutes(from), let end = minutes(to), start != end else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let at = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return start < end ? (at >= start && at < end) : (at >= start || at < end)
    }

    /// The channel `input` describes, with a new id, or what is wrong with it.
    static func make(_ input: AlertChannelInput, id: String) -> Result<AlertChannel, AlertChannelProblem> {
        guard let kind = Kind(rawValue: input.kind.lowercased()) else {
            return .failure(.init("A channel is email, webhook, pushover or gotify."))
        }
        func text(_ value: String?) -> String { (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var channel = AlertChannel(id: id, kind: kind, name: text(input.name).isEmpty ? kind.title : text(input.name))
        if let problem = channel.apply(minSeverity: input.minSeverity, quietFrom: input.quietFrom, quietTo: input.quietTo) { return .failure(problem) }
        let secret = text(input.secret)
        switch kind {
        case .webhook:
            guard let url = web(text(input.url)) else { return .failure(.init("A webhook needs its address, starting with https:// (or http://).")) }
            channel.url = url
            guard let format = Format(rawValue: text(input.format).isEmpty ? "generic" : text(input.format).lowercased()) else {
                return .failure(.init("A webhook's format is generic, slack or discord."))
            }
            channel.format = format
        case .pushover:
            guard key(text(input.user)) else { return .failure(.init("Pushover needs your user key (letters and digits, from pushover.net).")) }
            guard key(secret) else { return .failure(.init("Pushover needs an application's API token (letters and digits, from pushover.net/apps).")) }
            channel.user = text(input.user)
        case .gotify:
            guard let url = web(text(input.url)) else { return .failure(.init("Gotify needs its server's address, such as https://gotify.example.com.")) }
            guard !secret.isEmpty else { return .failure(.init("Gotify needs an application's token, from its Apps page.")) }
            channel.url = url
        case .email:
            let server = text(input.server)
            guard !server.isEmpty, !server.contains(" "), !server.contains("/") else { return .failure(.init("Email needs the mail server's name, such as smtp.gmail.com.")) }
            let security = Security(rawValue: text(input.security).isEmpty ? "starttls" : text(input.security).lowercased())
            guard let security else { return .failure(.init("The mail server is reached with starttls, tls or none.")) }
            let port = input.port ?? (security == .tls ? 465 : security == .starttls ? 587 : 25)
            guard (1...65535).contains(port) else { return .failure(.init("The mail server's port is from 1 to 65535.")) }
            let from = text(input.from), to = (input.to ?? []).map(text).filter { !$0.isEmpty }
            guard address(from) else { return .failure(.init("Email needs the address it is sent from.")) }
            guard !to.isEmpty, to.allSatisfy(address) else { return .failure(.init("Email needs one or more addresses to send to.")) }
            channel.server = server
            channel.port = port
            channel.security = security
            channel.user = text(input.user).isEmpty ? nil : text(input.user)
            channel.from = from
            channel.to = to
        }
        return .success(channel)
    }

    /// Sets the lowest severity and quiet hours, or says what is wrong.
    mutating func apply(minSeverity: String?, quietFrom: String?, quietTo: String?) -> AlertChannelProblem? {
        if let minSeverity {
            guard let severity = AlertSeverity(rawValue: minSeverity.lowercased()) else { return .init("The lowest severity is critical, warning or info.") }
            self.minSeverity = severity
        }
        if quietFrom != nil || quietTo != nil {
            let from = quietFrom ?? self.quietFrom ?? "", to = quietTo ?? self.quietTo ?? ""
            if from.isEmpty && to.isEmpty {
                self.quietFrom = nil
                self.quietTo = nil
            } else {
                guard Self.minutes(from) != nil, Self.minutes(to) != nil else { return .init("Quiet hours are two times such as 23:00 and 07:00.") }
                self.quietFrom = from
                self.quietTo = to
            }
        }
        return nil
    }

    static func web(_ text: String) -> String? {
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        return text
    }

    static func key(_ text: String) -> Bool { (20...40).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }

    static func address(_ text: String) -> Bool {
        let parts = text.split(separator: "@")
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.contains(" ") && !text.contains("\n")
    }
}

struct AlertChannelProblem: Error, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
}

// MARK: Messages

extension AlertChannel {
    /// "🚨", "⚠️", "ℹ️" or "✅".
    static func mark(_ alert: MonitorAlert) -> String {
        alert.resolved ? "✅" : alert.severity == .critical ? "🚨" : alert.severity == .warning ? "⚠️" : "ℹ️"
    }

    /// "Critical", or "Clear" for an all clear.
    static func word(_ alert: MonitorAlert) -> String { alert.resolved ? "Clear" : alert.severity.label }

    /// The webhook's request: Tokenmeter's JSON, or Slack's or Discord's, signed with the secret when there is one
    /// (`X-Tokenmeter-Signature: sha256=<HMAC-SHA-256 of the body, in hex>`).
    func webhookRequest(_ alert: MonitorAlert, secret: String, sender: String, link: String?, now: Date) -> URLRequest? {
        guard let url = URL(string: url ?? "") else { return nil }
        let machine = alert.machine ?? sender
        let fields: [String: Any]
        switch format ?? .generic {
        case .generic:
            var generic: [String: Any] = ["status": alert.resolved ? "resolved" : "firing", "id": alert.id, "severity": alert.severity.rawValue,
                                          "title": alert.title, "body": alert.body, "machine": machine, "sentBy": sender,
                                          "time": ISO8601DateFormatter().string(from: now), "source": "tokenmeter"]
            if let link { generic["link"] = link }
            fields = generic
        case .slack:
            fields = ["text": "\(Self.mark(alert)) *\(alert.title)* (\(machine))\n\(alert.body)" + (link.map { "\n<\($0)|Open the dashboard>" } ?? "")]
        case .discord:
            let text = "\(Self.mark(alert)) **\(alert.title)** (\(machine))\n\(alert.body)" + (link.map { "\n\($0)" } ?? "")
            fields = ["content": String(text.prefix(1900)), "username": "Tokenmeter"]
        }
        guard let body = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Tokenmeter", forHTTPHeaderField: "User-Agent")
        if !secret.isEmpty {
            request.setValue("sha256=" + MeshCrypto.hex(MeshCrypto.hmac(key: Array(secret.utf8), message: Array(body))), forHTTPHeaderField: "X-Tokenmeter-Signature")
        }
        request.httpBody = body
        return request
    }

    /// Pushover's request. Critical is its emergency priority (2), repeated every 5 minutes for an hour until
    /// acknowledged; Warning is normal (0); Info and every all clear are quiet (-1).
    func pushoverRequest(_ alert: MonitorAlert, token: String, sender: String, link: String?) -> URLRequest? {
        guard let url = URL(string: "https://api.pushover.net/1/messages.json") else { return nil }
        let priority = alert.resolved ? -1 : alert.severity == .critical ? 2 : alert.severity == .warning ? 0 : -1
        var fields: [(String, String)] = [("token", token), ("user", user ?? ""), ("title", "\(alert.title) (\(alert.machine ?? sender))"),
                                          ("message", alert.body.isEmpty ? alert.title : alert.body), ("priority", String(priority))]
        if priority == 2 { fields += [("retry", "300"), ("expire", "3600")] }
        if let link { fields += [("url", link), ("url_title", "Open the dashboard")] }
        return Self.form(url, fields)
    }

    /// Gotify's request: priority 8 for Critical, 5 for Warning, 2 for Info and every all clear.
    func gotifyRequest(_ alert: MonitorAlert, token: String, sender: String, link: String?) -> URLRequest? {
        guard var parts = URLComponents(string: url ?? "") else { return nil }
        parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + "/message"
        guard let url = parts.url else { return nil }
        let priority = alert.resolved ? 2 : alert.severity == .critical ? 8 : alert.severity == .warning ? 5 : 2
        var fields: [String: Any] = ["title": "\(Self.mark(alert)) \(alert.title) (\(alert.machine ?? sender))", "message": alert.body.isEmpty ? alert.title : alert.body,
                                     "priority": priority]
        if let link { fields["extras"] = ["client::notification": ["click": ["url": link]]] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Gotify-Key")
        request.httpBody = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        return request
    }

    static func form(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return request
    }

    /// The email as sent (RFC 5322, plain text in UTF-8): "[Critical] spark-1234: vLLM stopped".
    func emailMessage(_ alert: MonitorAlert, sender: String, link: String?, now: Date) -> String {
        let machine = alert.machine ?? sender
        let subject = "[\(Self.word(alert))] \(machine): \(alert.title)"
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        var lines = ["From: Tokenmeter <\(from ?? "")>", "To: " + (to ?? []).joined(separator: ", "),
                     "Subject: " + Self.header(subject), "Date: " + date.string(from: now),
                     "MIME-Version: 1.0", "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: 8bit", ""]
        lines.append(alert.body.isEmpty ? alert.title : alert.body)
        lines.append("")
        if let link { lines.append("Open the dashboard: \(link)") }
        lines.append("Sent by Tokenmeter on \(sender).")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// A header's text, encoded (RFC 2047) when it isn't plain ASCII.
    static func header(_ text: String) -> String {
        let clean = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        guard !clean.allSatisfy(\.isASCII) else { return clean }
        return "=?UTF-8?B?" + Data(clean.utf8).base64EncodedString() + "?="
    }

    /// curl's settings for sending `file` through the mail server, read from a file so the password is never on
    /// a command line another user could see.
    func curlConfig(password: String, file: String) -> String {
        func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let scheme = security == .tls ? "smtps" : "smtp"
        var lines = ["url = " + quoted("\(scheme)://\(server ?? ""):\(port ?? 587)"), "mail-from = " + quoted(from ?? "")]
        for recipient in to ?? [] { lines.append("mail-rcpt = " + quoted(recipient)) }
        if security == .starttls { lines.append("ssl-reqd") }
        if let user, !user.isEmpty { lines.append("user = " + quoted("\(user):\(password)")) }
        lines += ["upload-file = " + quoted(file), "silent", "show-error", "max-time = 30"]
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: Keeping and sending

/// The channels set on this machine (`alertChannels`) and their secrets (`alertChannelSecrets`, never read back),
/// and what each said last.
@MainActor
enum AlertChannelStore {
    nonisolated static let key = "alertChannels"
    nonisolated static let secretsKey = "alertChannelSecrets"
    /// ntfy's own lowest severity and quiet hours (its topic and token are `PhoneAlerts`').
    nonisolated static let ntfyMinKey = "alertNtfyMinSeverity"
    nonisolated static let ntfyQuietFromKey = "alertNtfyQuietFrom"
    nonisolated static let ntfyQuietToKey = "alertNtfyQuietTo"
    nonisolated static let mostChannels = 12

    static var channels: [AlertChannel] {
        guard let data = Prefs.defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([AlertChannel].self, from: data)) ?? []
    }

    private static var secrets: [String: String] {
        Prefs.defaults.dictionary(forKey: secretsKey) as? [String: String] ?? [:]
    }

    static func secret(_ id: String) -> String { secrets[id] ?? "" }
    static func hasSecret(_ id: String) -> Bool { !secret(id).isEmpty }

    private static func save(_ channels: [AlertChannel], secrets: [String: String]) {
        Prefs.defaults.set(try? JSONEncoder().encode(channels), forKey: key)
        Prefs.defaults.set(secrets, forKey: secretsKey)
        Prefs.defaults.synchronize()
    }

    /// Adds a channel; nil when it was kept, else what is wrong.
    static func add(_ input: AlertChannelInput) -> String? {
        var list = channels
        guard list.count < mostChannels else { return "At most \(mostChannels) channels." }
        switch AlertChannel.make(input, id: String(MeshCrypto.random().prefix(12))) {
        case .failure(let problem): return problem.text
        case .success(let channel):
            list.append(channel)
            var kept = secrets
            let secret = (input.secret ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !secret.isEmpty { kept[channel.id] = secret }
            save(list, secrets: kept)
            return nil
        }
    }

    /// Changes a channel's name, lowest severity, quiet hours or secret ("ntfy" for the phone's topic).
    static func update(_ id: String, name: String?, minSeverity: String?, quietFrom: String?, quietTo: String?, secret: String?) -> String? {
        if id == "ntfy" {
            var ntfy = AlertChannel(id: "ntfy", kind: .webhook, name: "ntfy", minSeverity: ntfySeverity, quietFrom: ntfyQuiet.from, quietTo: ntfyQuiet.to)
            if let problem = ntfy.apply(minSeverity: minSeverity, quietFrom: quietFrom, quietTo: quietTo) { return problem.text }
            Prefs.defaults.set(ntfy.minSeverity.rawValue, forKey: ntfyMinKey)
            Prefs.defaults.set(ntfy.quietFrom ?? "", forKey: ntfyQuietFromKey)
            Prefs.defaults.set(ntfy.quietTo ?? "", forKey: ntfyQuietToKey)
            Prefs.defaults.synchronize()
            return nil
        }
        var list = channels
        guard let index = list.firstIndex(where: { $0.id == id || $0.name.lowercased() == id.lowercased() }) else { return "No channel is called \(id)." }
        if let problem = list[index].apply(minSeverity: minSeverity, quietFrom: quietFrom, quietTo: quietTo) { return problem.text }
        if let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { list[index].name = name }
        var kept = secrets
        if let secret { kept[list[index].id] = secret.trimmingCharacters(in: .whitespacesAndNewlines) }
        save(list, secrets: kept)
        return nil
    }

    static func remove(_ id: String) -> String? {
        var list = channels
        guard let index = list.firstIndex(where: { $0.id == id || $0.name.lowercased() == id.lowercased() }) else { return "No channel is called \(id)." }
        var kept = secrets
        kept[list[index].id] = nil
        list.remove(at: index)
        save(list, secrets: kept)
        status[id] = nil
        return nil
    }

    /// Everything that says where this machine's alerts go, secrets included, for "Use These Channels on Every
    /// Machine". It only ever leaves sealed (MeshCrypto.seal), to members of the mesh.
    static func copy() -> AlertChannelCopy {
        let quiet = ntfyQuiet, limit = AlertThrottle.limit
        return AlertChannelCopy(channels: channels, secrets: secrets, ntfyURL: Prefs.defaults.string(forKey: PhoneAlerts.urlKey) ?? "",
                                ntfyToken: Prefs.defaults.string(forKey: PhoneAlerts.tokenKey) ?? "", ntfyMinSeverity: ntfySeverity.rawValue,
                                ntfyQuietFrom: quiet.from ?? "", ntfyQuietTo: quiet.to ?? "", rateCount: limit.count, rateMinutes: limit.minutes)
    }

    /// Takes another machine's channels in place of this one's; nil when it did, else why not.
    static func take(_ copy: AlertChannelCopy) -> String? {
        guard copy.channels.count <= mostChannels else { return "At most \(mostChannels) channels." }
        guard copy.ntfyURL.isEmpty || PhoneAlerts.target(copy.ntfyURL) != nil else { return "The ntfy topic isn't one ntfy takes." }
        let ids = Set(copy.channels.map(\.id))
        save(copy.channels, secrets: copy.secrets.filter { ids.contains($0.key) })
        for id in status.keys where !ids.contains(id) { status[id] = nil }
        let limit = AlertThrottle.Limit.clamped(count: copy.rateCount, minutes: copy.rateMinutes)
        let defaults = Prefs.defaults
        defaults.set(copy.ntfyURL, forKey: PhoneAlerts.urlKey)
        defaults.set(copy.ntfyToken, forKey: PhoneAlerts.tokenKey)
        defaults.set(AlertSeverity(rawValue: copy.ntfyMinSeverity)?.rawValue ?? "info", forKey: ntfyMinKey)
        defaults.set(minutes(copy.ntfyQuietFrom) && minutes(copy.ntfyQuietTo) ? copy.ntfyQuietFrom : "", forKey: ntfyQuietFromKey)
        defaults.set(minutes(copy.ntfyQuietFrom) && minutes(copy.ntfyQuietTo) ? copy.ntfyQuietTo : "", forKey: ntfyQuietToKey)
        defaults.set(limit.count, forKey: AlertThrottle.countKey)
        defaults.set(limit.minutes, forKey: AlertThrottle.minutesKey)
        defaults.synchronize()
        return nil
    }

    private static func minutes(_ text: String) -> Bool { AlertChannel.minutes(text) != nil }

    static var ntfySeverity: AlertSeverity { AlertSeverity(rawValue: Prefs.defaults.string(forKey: ntfyMinKey) ?? "") ?? .info }
    static var ntfyQuiet: (from: String?, to: String?) {
        let from = Prefs.defaults.string(forKey: ntfyQuietFromKey) ?? "", to = Prefs.defaults.string(forKey: ntfyQuietToKey) ?? ""
        return (from.isEmpty ? nil : from, to.isEmpty ? nil : to)
    }

    /// What each channel did with the last alert, by id: "Last sent at 14:05." or why not.
    private(set) static var status: [String: (at: Date, problem: String?)] = [:]

    static func statusText(_ id: String) -> String? {
        guard let last = status[id] else { return nil }
        let time = DateFormatter.localizedString(from: last.at, dateStyle: .none, timeStyle: .short)
        return last.problem.map { "Last try at \(time): \($0)." } ?? "Last sent at \(time)."
    }

    /// Sends `alert` to one channel and says what went wrong, or nil.
    static func send(_ alert: MonitorAlert, to channel: AlertChannel) async -> String? {
        let sender = StatusReport.machineName, link = PhoneAlerts.dashboard(), secret = secret(channel.id)
        let problem: String?
        switch channel.kind {
        case .webhook:
            problem = await deliver(channel.webhookRequest(alert, secret: secret, sender: sender, link: link, now: Date()))
        case .pushover:
            problem = await deliver(channel.pushoverRequest(alert, token: secret, sender: sender, link: link))
        case .gotify:
            problem = await deliver(channel.gotifyRequest(alert, token: secret, sender: sender, link: link))
        case .email:
            let message = channel.emailMessage(alert, sender: sender, link: link, now: Date())
            problem = await Task.detached { Self.mail(message, channel: channel, password: secret) }.value
        }
        status[channel.id] = (Date(), problem)
        return problem
    }

    private static func deliver(_ request: URLRequest?) async -> String? {
        guard let request else { return "Its address isn't one that can be sent to" }
        do {
            let (data, response) = try await HTTPFetch.data(for: request)
            guard let http = response as? HTTPURLResponse else { return "No answer" }
            if (200..<300).contains(http.statusCode) { return nil }
            let said = String(decoding: data.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            switch http.statusCode {
            case 401, 403: return "Refused (HTTP \(http.statusCode)): the token or key isn't one it takes"
            case 429: return "Too many sent: it takes them again later"
            default: return "It answered HTTP \(http.statusCode)" + (said.isEmpty ? "" : " (\(said))")
            }
        } catch {
            return "Couldn't reach \(request.url?.host ?? "it"): \(error.localizedDescription)"
        }
    }

    /// The system's curl, which sends mail (smtp:// and smtps://) on Linux, macOS and Windows alike.
    nonisolated static var curl: String? {
        ["/usr/bin/curl", "/usr/local/bin/curl", "/opt/homebrew/bin/curl", "C:\\Windows\\System32\\curl.exe"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Sends one email through curl; the message and curl's settings (with the password) are in files only this
    /// user can read, removed straight after.
    nonisolated static func mail(_ message: String, channel: AlertChannel, password: String) -> String? {
        guard let curl else { return "curl isn't installed, and it sends the mail" }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-mail-" + String(MeshCrypto.random().prefix(10)))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent("message.eml"), config = folder.appendingPathComponent("curl.conf")
            try Data(message.utf8).write(to: file)
            try Data(channel.curlConfig(password: password, file: file.path).utf8).write(to: config)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
            let answer = try Kapitsa.runSync(curl, ["-K", config.path], timeout: 40)
            if answer.code == 0 { return nil }
            let said = answer.output.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "curl: ", with: "")
            return answer.code == 67 ? "The mail server refused the user name or password" : "The mail server said: " + (said.isEmpty ? "curl ended with \(answer.code)" : said)
        } catch {
            return "Couldn't send the mail: \(error.localizedDescription)"
        }
    }
}

/// Where one machine's alerts go, secrets included, as "Use These Channels on Every Machine" hands it to the others.
struct AlertChannelCopy: Codable, Sendable {
    var channels: [AlertChannel]
    var secrets: [String: String]
    var ntfyURL: String
    var ntfyToken: String
    var ntfyMinSeverity: String
    var ntfyQuietFrom: String
    var ntfyQuietTo: String
    var rateCount: Int
    var rateMinutes: Double
}

/// The places alerts go besides this desktop: ntfy (App/PhoneAlerts.swift) and the channels above, each only
/// when the alert is at or above its lowest severity and, unless Critical, outside its quiet hours.
enum AlertChannels {
    /// Whether any channel is set, so a machine of the mesh with none hands its alerts on rather than taking them.
    @MainActor static var any: Bool { ntfySet || !AlertChannelStore.channels.isEmpty }

    @MainActor static var ntfySet: Bool { !(Prefs.defaults.string(forKey: PhoneAlerts.urlKey) ?? "").isEmpty }

    /// Names of the channels set, for Settings and the command.
    @MainActor static var names: [String] { (ntfySet ? ["ntfy"] : []) + AlertChannelStore.channels.map(\.name) }

    /// Sends `alert` to every channel set and says what each answered, or why it was skipped.
    @MainActor static func send(_ alert: MonitorAlert, now: Date = Date()) async -> [ChannelResult] {
        var results: [ChannelResult] = []
        if ntfySet {
            let quiet = AlertChannelStore.ntfyQuiet
            if let skip = AlertChannel.skip(alert, minSeverity: AlertChannelStore.ntfySeverity, quietFrom: quiet.from, quietTo: quiet.to, now: now) {
                results.append(ChannelResult(channel: "ntfy", skipped: skip))
            } else {
                results.append(ChannelResult(channel: "ntfy", problem: await PhoneAlerts.deliver(alert)))
            }
        }
        for channel in AlertChannelStore.channels {
            if let skip = AlertChannel.skip(alert, minSeverity: channel.minSeverity, quietFrom: channel.quietFrom, quietTo: channel.quietTo, now: now) {
                results.append(ChannelResult(channel: channel.name, skipped: skip))
            } else {
                results.append(ChannelResult(channel: channel.name, problem: await AlertChannelStore.send(alert, to: channel)))
            }
        }
        return results
    }

    /// Sends a test alert to one channel (by id or name, "ntfy" for the phone) and says what it answered.
    @MainActor static func test(_ id: String) async -> String? {
        let alert = MonitorAlert(id: "test", title: "Tokenmeter can reach you here", body: "Alerts from \(StatusReport.machineName) will arrive here.",
                                 severity: .info, machine: StatusReport.machineName)
        if id == "ntfy" { return await PhoneAlerts.test() }
        guard let channel = AlertChannelStore.channels.first(where: { $0.id == id || $0.name.lowercased() == id.lowercased() }) else {
            return "No channel is called \(id)."
        }
        return await AlertChannelStore.send(alert, to: channel)
    }
}

/// A heartbeat for a machine nobody watches (`alertHeartbeatURL`): every 5 minutes the service asks an address
/// at a monitoring service of your own (healthchecks.io, Uptime Kuma's push monitor, Better Stack), and when the
/// calls stop because the machine lost power or the service died, that service tells you. Nothing is sent to an
/// engine. Each machine calls its own.
@MainActor
enum AlertHeartbeat {
    nonisolated static let key = "alertHeartbeatURL"
    nonisolated static let every: TimeInterval = 300
    private(set) static var last: (at: Date, problem: String?)?
    private static var due = Date.distantPast

    static var url: String { Prefs.defaults.string(forKey: key) ?? "" }

    /// Called every few seconds; calls the address when 5 minutes have passed.
    static func tick(now: Date = Date()) {
        let address = url
        guard !address.isEmpty, now >= due, let target = URL(string: address) else { return }
        due = now.addingTimeInterval(every)
        Task { @MainActor in last = (Date(), await call(target)) }
    }

    /// Calls it now, after it was set, so Settings shows at once whether it works.
    static func callSoon() { due = .distantPast }

    private static func call(_ url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Tokenmeter", forHTTPHeaderField: "User-Agent")
        do {
            let (_, response) = try await HTTPFetch.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code) ? nil : "It answered HTTP \(code)"
        } catch {
            return "Couldn't reach \(url.host ?? "it"): \(error.localizedDescription)"
        }
    }

    static var status: String? {
        guard let last else { return nil }
        let time = DateFormatter.localizedString(from: last.at, dateStyle: .none, timeStyle: .short)
        return last.problem.map { "Last call at \(time): \($0)." } ?? "Last call at \(time)."
    }
}
