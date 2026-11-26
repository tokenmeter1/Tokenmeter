import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The channels besides ntfy: what each is sent, quiet hours and lowest severity, and what a channel must be given.
extension Tests {
    @MainActor static func alertChannels() {
        let now = Date(timeIntervalSince1970: 3_000_000)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int, _ minute: Int) -> Date {
            utc.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: hour, minute: minute))!
        }
        let down = MonitorAlert(id: "down:vllm", title: "vLLM stopped", body: "It stopped answering on port 8000.", severity: .critical, machine: "spark")
        let hot = MonitorAlert(id: "hot:here", title: "spark is running hot", body: "92 °C", severity: .warning, machine: "spark")
        let cooled = MonitorAlert(id: "hot:here", title: "spark cooled down", body: "", severity: .warning, resolved: true, machine: "spark")
        let forecast = MonitorAlert(id: "forecast:disk", title: "Disk fills in 6 days", body: "", severity: .info, machine: "spark")

        // MARK: Quiet hours and the lowest severity.
        expect(AlertChannel.inQuiet("23:00", "07:00", now: at(2, 0), calendar: utc), "quiet past midnight")
        expect(AlertChannel.inQuiet("23:00", "07:00", now: at(23, 0), calendar: utc), "quiet from the start")
        expect(!AlertChannel.inQuiet("23:00", "07:00", now: at(7, 0), calendar: utc), "not at the end")
        expect(!AlertChannel.inQuiet("23:00", "07:00", now: at(12, 0), calendar: utc), "not at noon")
        expect(AlertChannel.inQuiet("12:00", "13:30", now: at(13, 29), calendar: utc), "within a day")
        expect(!AlertChannel.inQuiet("12:00", "12:00", now: at(12, 0), calendar: utc), "same times are no quiet hours")
        expect(!AlertChannel.inQuiet("25:00", "07:00", now: at(2, 0), calendar: utc), "not a time")
        equal(AlertChannel.skip(hot, minSeverity: .info, quietFrom: "23:00", quietTo: "07:00", now: at(2, 0), calendar: utc), "Quiet hours", "warning held back at night")
        equal(AlertChannel.skip(down, minSeverity: .info, quietFrom: "23:00", quietTo: "07:00", now: at(2, 0), calendar: utc), nil, "critical goes anyway")
        equal(AlertChannel.skip(forecast, minSeverity: .warning, quietFrom: nil, quietTo: nil, now: at(12, 0), calendar: utc), "Below Warning", "below the lowest")
        equal(AlertChannel.skip(cooled, minSeverity: .warning, quietFrom: nil, quietTo: nil, now: at(12, 0), calendar: utc), nil, "an all clear goes where its alert went")

        // MARK: What a channel must be given.
        func make(_ input: AlertChannelInput) -> String? {
            switch AlertChannel.make(input, id: "x") { case .success: return nil; case .failure(let problem): return problem.text }
        }
        func input(_ kind: String) -> AlertChannelInput {
            AlertChannelInput(kind: kind, name: nil, minSeverity: nil, quietFrom: nil, quietTo: nil, url: nil, format: nil, user: nil,
                              server: nil, port: nil, security: nil, from: nil, to: nil, secret: nil)
        }
        expect(make(input("sms"))?.contains("email, webhook") == true, "unknown kind")
        var hook = input("webhook")
        expect(make(hook) != nil, "a webhook needs its address")
        hook.url = "ftp://example.com/x"
        expect(make(hook) != nil, "only http and https")
        hook.url = "https://hooks.slack.com/services/T0/B0/xyz"
        hook.format = "slack"
        equal(make(hook), nil, "a Slack webhook")
        hook.format = "teams"
        expect(make(hook) != nil, "unknown format")
        hook.format = nil
        hook.quietFrom = "23:00"
        expect(make(hook)?.contains("Quiet hours") == true, "quiet hours need both times")
        hook.quietTo = "7:00"
        equal(make(hook), nil, "both times")
        hook.minSeverity = "loud"
        expect(make(hook) != nil, "unknown severity")

        var push = input("pushover")
        push.user = "uQiRzpo4DXghDmr9QzzfQu27cmVRsG"
        expect(make(push)?.contains("API token") == true, "Pushover needs its token")
        push.secret = "azGDORePK8gMaC0QOYAMyEEuzJnyUi"
        equal(make(push), nil, "Pushover with both keys")
        push.user = "short"
        expect(make(push)?.contains("user key") == true, "a user key is 20 to 40 letters and digits")

        var gotify = input("gotify")
        gotify.url = "https://gotify.example.com"
        expect(make(gotify) != nil, "Gotify needs its token")
        gotify.secret = "AbCdEf123"
        equal(make(gotify), nil, "Gotify")

        var mail = input("email")
        expect(make(mail)?.contains("mail server") == true, "email needs its server")
        mail.server = "smtp.example.com"
        mail.from = "spark@example.com"
        expect(make(mail)?.contains("send to") == true, "email needs someone to send to")
        mail.to = ["me@example.com", " "]
        equal(make(mail), nil, "email")
        if case .success(let channel) = AlertChannel.make(mail, id: "m") {
            equal(channel.port, 587, "STARTTLS on 587 by default")
            equal(channel.security, .starttls, "STARTTLS by default")
            equal(channel.to, ["me@example.com"], "blank recipients dropped")
            equal(channel.name, "Email", "named after its kind")
        } else { expect(false, "email made") }
        mail.security = "tls"
        if case .success(let channel) = AlertChannel.make(mail, id: "m") { equal(channel.port, 465, "TLS on 465") }
        mail.to = ["not an address"]
        expect(make(mail) != nil, "a bad recipient")

        // MARK: What each is sent.
        let webhook = AlertChannel(id: "w", kind: .webhook, name: "Hook", url: "https://example.com/hook", format: .generic)
        let request = webhook.webhookRequest(down, secret: "s3cret", sender: "studio", link: "http://studio:7777/view/", now: now)
        let body = request?.httpBody ?? Data()
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        equal(json["status"] as? String, "firing", "firing")
        equal(json["severity"] as? String, "critical", "severity")
        equal(json["machine"] as? String, "spark", "about spark")
        equal(json["sentBy"] as? String, "studio", "sent by studio")
        equal(json["link"] as? String, "http://studio:7777/view/", "the dashboard")
        equal(request?.value(forHTTPHeaderField: "X-Tokenmeter-Signature"),
              "sha256=" + MeshCrypto.hex(MeshCrypto.hmac(key: Array("s3cret".utf8), message: Array(body))), "signed with the secret")
        expect(webhook.webhookRequest(down, secret: "", sender: "studio", link: nil, now: now)?.value(forHTTPHeaderField: "X-Tokenmeter-Signature") == nil,
               "unsigned without one")
        let resolved = (try? JSONSerialization.jsonObject(with: webhook.webhookRequest(cooled, secret: "", sender: "studio", link: nil, now: now)?.httpBody ?? Data())) as? [String: Any]
        equal(resolved?["status"] as? String, "resolved", "an all clear is resolved")

        var slack = webhook
        slack.format = .slack
        let slackText = ((try? JSONSerialization.jsonObject(with: slack.webhookRequest(down, secret: "", sender: "studio", link: "http://x/", now: now)?.httpBody ?? Data())) as? [String: Any])?["text"] as? String
        expect(slackText?.hasPrefix("🚨 *vLLM stopped* (spark)") == true, "Slack's text")
        expect(slackText?.contains("<http://x/|Open the dashboard>") == true, "Slack's link")
        var discord = webhook
        discord.format = .discord
        let long = MonitorAlert(id: "a", title: "t", body: String(repeating: "x", count: 3000), severity: .warning)
        let content = ((try? JSONSerialization.jsonObject(with: discord.webhookRequest(long, secret: "", sender: "studio", link: nil, now: now)?.httpBody ?? Data())) as? [String: Any])?["content"] as? String
        equal(content?.count, 1900, "Discord's 2000 limit kept")

        let pushover = AlertChannel(id: "p", kind: .pushover, name: "Pushover", user: "uKEY")
        func form(_ request: URLRequest?) -> String { String(decoding: request?.httpBody ?? Data(), as: UTF8.self) }
        let emergency = form(pushover.pushoverRequest(down, token: "tok", sender: "studio", link: nil))
        expect(emergency.contains("priority=2") && emergency.contains("retry=300") && emergency.contains("expire=3600"), "critical is an emergency, repeated")
        expect(emergency.contains("token=tok") && emergency.contains("user=uKEY"), "token and user")
        expect(emergency.contains("title=vLLM%20stopped%20%28spark%29"), "title encoded")
        expect(form(pushover.pushoverRequest(hot, token: "tok", sender: "studio", link: nil)).contains("priority=0"), "warning is normal")
        let quiet = form(pushover.pushoverRequest(cooled, token: "tok", sender: "studio", link: nil))
        expect(quiet.contains("priority=-1") && !quiet.contains("retry"), "an all clear is quiet")

        let gotifyChannel = AlertChannel(id: "g", kind: .gotify, name: "Gotify", url: "https://gotify.example.com/")
        let gotifyRequest = gotifyChannel.gotifyRequest(down, token: "AbC", sender: "studio", link: nil)
        equal(gotifyRequest?.url?.absoluteString, "https://gotify.example.com/message", "Gotify's message path")
        equal(gotifyRequest?.value(forHTTPHeaderField: "X-Gotify-Key"), "AbC", "token in a header, not the address")
        equal(((try? JSONSerialization.jsonObject(with: gotifyRequest?.httpBody ?? Data())) as? [String: Any])?["priority"] as? Int, 8, "critical is 8")

        let email = AlertChannel(id: "e", kind: .email, name: "Email", server: "smtp.example.com", port: 587, security: .starttls,
                                 from: "spark@example.com", to: ["a@example.com", "b@example.com"])
        let message = email.emailMessage(down, sender: "studio", link: "http://studio:7777/view/", now: now)
        expect(message.contains("Subject: [Critical] spark: vLLM stopped\r\n"), "the subject")
        expect(message.contains("To: a@example.com, b@example.com\r\n"), "the recipients")
        expect(message.contains("\r\n\r\nIt stopped answering on port 8000.\r\n"), "the body after a blank line")
        expect(message.contains("Open the dashboard: http://studio:7777/view/"), "the link")
        expect(email.emailMessage(cooled, sender: "studio", link: nil, now: now).contains("Subject: [Clear] spark: spark cooled down"), "an all clear's subject")
        equal(AlertChannel.header("Ünïcode"), "=?UTF-8?B?" + Data("Ünïcode".utf8).base64EncodedString() + "?=", "encoded header")
        equal(AlertChannel.header("a\r\nBcc: x@y.z"), "a  Bcc: x@y.z", "no header injection")
        let config = email.curlConfig(password: "p\"w", file: "/tmp/m.eml")
        expect(config.contains("url = \"smtp://smtp.example.com:587\""), "smtp with STARTTLS")
        expect(config.contains("ssl-reqd"), "STARTTLS required")
        expect(config.contains("mail-rcpt = \"a@example.com\"\nmail-rcpt = \"b@example.com\""), "each recipient")
        expect(!config.contains("user ="), "no login without a user")
        var login = email
        login.user = "spark"
        login.security = .tls
        login.port = 465
        let loginConfig = login.curlConfig(password: "p\"w", file: "/tmp/m.eml")
        expect(loginConfig.contains("user = \"spark:p\\\"w\""), "user and password, quoted")
        expect(loginConfig.contains("url = \"smtps://smtp.example.com:465\"") && !loginConfig.contains("ssl-reqd"), "TLS from the start")

        // MARK: Sealed between members.
        let secretBody = Data(#"{"secret":"hunter2","note":"\#(String(repeating: "x", count: 100))"}"#.utf8)
        let sealed = MeshCrypto.seal(secretBody, key: "member-token")
        expect(!sealed.contains("hunter2") && !(Data(base64Encoded: sealed).map { String(decoding: $0, as: UTF8.self).contains("hunter2") } ?? true), "the secret isn't readable sealed")
        equal(MeshCrypto.open(sealed, key: "member-token"), secretBody, "opened with the same key")
        expect(MeshCrypto.open(sealed, key: "another-token") == nil, "not with another key")
        expect(MeshCrypto.seal(secretBody, key: "member-token") != sealed, "a fresh nonce each time")
        var tampered = Array(Data(base64Encoded: sealed) ?? Data())
        tampered[20] ^= 1
        expect(MeshCrypto.open(Data(tampered).base64EncodedString(), key: "member-token") == nil, "a changed byte is refused")
        expect(MeshCrypto.open("bm90IHNlYWxlZA==", key: "member-token") == nil, "too short")
        equal(MeshCrypto.open(MeshCrypto.seal(Data(), key: "k"), key: "k"), Data(), "empty")

        // MARK: Summaries never show a secret.
        equal(pushover.summary, "user key …uKEY", "Pushover's summary")
        equal(email.summary, "smtp.example.com:587 → a@example.com, b@example.com", "email's summary")
        equal(webhook.summary, "example.com · Generic JSON", "webhook's summary")
    }
}
