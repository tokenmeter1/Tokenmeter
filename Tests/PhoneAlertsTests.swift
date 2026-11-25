import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Alerts on a phone through ntfy: which addresses are a topic, the message sent, and a refusal in words.
extension Tests {
    @MainActor static func phoneAlerts() {
        // MARK: A topic's address.
        equal(PhoneAlerts.target("https://ntfy.sh/tokenmeter-abc"), PhoneAlerts.Target(server: "https://ntfy.sh", topic: "tokenmeter-abc"), "ntfy.sh")
        equal(PhoneAlerts.target(" ntfy.example.com:8080/alerts_1/ "), PhoneAlerts.Target(server: "https://ntfy.example.com:8080", topic: "alerts_1"),
              "no scheme means HTTPS, the port is kept, a last slash is fine")
        equal(PhoneAlerts.target("http://192.168.1.5/home")?.server, "http://192.168.1.5", "a server at home over HTTP")
        for wrong in ["", "https://ntfy.sh", "https://ntfy.sh/", "https://ntfy.sh/a/b", "https://ntfy.sh/a b", "ftp://ntfy.sh/a",
                      "https://ntfy.sh/a?x=1", "https://user@ntfy.sh/a", "https://ntfy.sh/" + String(repeating: "a", count: 65), "https://ntfy.sh/tópico"] {
            expect(PhoneAlerts.target(wrong) == nil, "not a topic: \(wrong)")
        }
        let made = PhoneAlerts.newTopic()
        expect(made.hasPrefix("https://ntfy.sh/tokenmeter-") && made.count == "https://ntfy.sh/tokenmeter-".count + 20 && PhoneAlerts.target(made) != nil,
               "a new private topic is long, random and valid")
        expect(made != PhoneAlerts.newTopic(), "each new topic is another")

        // MARK: What is sent.
        let alert = MonitorAlert(id: "down", title: "Server stopped", body: "Qwen3 on studio:8080 stopped answering. Ça arrive.")
        let request = PhoneAlerts.request(alert, address: "https://ntfy.sh/tm-x", token: " tk_1 ", machine: "studio", link: "https://studio.tail1.ts.net/view/#/insights")
        equal(request?.url?.absoluteString, "https://ntfy.sh/", "JSON goes to the server's root")
        equal(request?.httpMethod, "POST", "posted")
        equal(request?.value(forHTTPHeaderField: "Authorization"), "Bearer tk_1", "the access token, trimmed")
        let fields = request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        equal(fields["topic"] as? String, "tm-x", "the topic")
        equal(fields["title"] as? String, "Server stopped", "the title")
        equal(fields["message"] as? String, alert.body, "the text, letters intact")
        equal(fields["tags"] as? [String], ["warning", "studio"], "a warning sign and the machine")
        equal(fields["click"] as? String, "https://studio.tail1.ts.net/view/#/insights", "a link to the dashboard")
        let plain = PhoneAlerts.request(alert, address: "ntfy.sh/tm-x", token: "", machine: "studio", link: nil)
        expect(plain?.value(forHTTPHeaderField: "Authorization") == nil, "no token, no header")
        expect(plain?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["click"] == nil, "no link, no click")
        expect(PhoneAlerts.request(alert, address: "", token: "", machine: "studio", link: nil) == nil, "nothing set, nothing sent")

        // MARK: A refusal in words.
        expect(PhoneAlerts.problem(status: 403, said: "forbidden").contains("access token"), "a refused topic")
        expect(PhoneAlerts.problem(status: 429, said: nil).contains("too many"), "rate limited")
        equal(PhoneAlerts.problem(status: 500, said: "boom"), "The server answered HTTP 500 (boom)", "anything else")
    }
}
