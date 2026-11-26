import Foundation

/// The rate limit, the summary of held alerts, duplicates across the mesh, and which machine sends.
extension Tests {
    @MainActor static func alertDelivery() {
        let start = Date(timeIntervalSince1970: 3_000_000)
        func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
        func alert(_ id: String, _ title: String, machine: String = "studio", severity: AlertSeverity = .warning, resolved: Bool = false) -> MonitorAlert {
            MonitorAlert(id: id, title: title, body: "", severity: severity, resolved: resolved, machine: machine)
        }
        let limit = AlertThrottle.Limit(count: 1, minutes: 2)

        // MARK: The limit's words and bounds.
        equal(AlertThrottle.Limit.clamped(count: 0, minutes: 90), AlertThrottle.Limit(count: 1, minutes: 60), "kept within bounds")
        equal(limit.text, "1 alert every 2 minutes", "the default in words")
        equal(AlertThrottle.Limit(count: 3, minutes: 1).text, "3 alerts every minute", "plural, one minute")
        equal(AlertThrottle.Limit(count: 3, minutes: 0).text, "No limit", "0 minutes")

        // MARK: One every two minutes; the rest held, then one summary.
        var throttle = AlertThrottle()
        equal(throttle.offer(alert("down:a", "qwen stopped", severity: .critical), limit: limit, now: at(0)), .send, "the first goes")
        equal(throttle.offer(alert("hot:a", "studio is running hot"), limit: limit, now: at(10)), .held, "the second waits")
        equal(throttle.offer(alert("disk:a", "studio's disk is nearly full"), limit: limit, now: at(20)), .held, "and the third")
        expect(throttle.due(limit: limit, now: at(60)) == nil, "nothing before the window opens")
        let due = throttle.due(limit: limit, now: at(121))
        equal(due?.covers.count, 2, "both held ones")
        equal(due?.alert.title, "2 alerts held back by the rate limit", "as one summary")
        expect(due?.alert.body.contains("• studio is running hot (studio)") == true, "a line each, with the machine")
        equal(due?.alert.machine, "studio", "about one machine")
        expect(throttle.due(limit: limit, now: at(122)) == nil, "nothing left")
        equal(throttle.offer(alert("x", "another"), limit: limit, now: at(130)), .held, "the summary counted against the limit")

        // One held alone goes out as it is.
        var single = AlertThrottle()
        _ = single.offer(alert("a", "first"), limit: limit, now: at(0))
        _ = single.offer(alert("b", "second", severity: .critical), limit: limit, now: at(5))
        equal(single.due(limit: limit, now: at(125))?.alert.title, "second", "a lone held alert is sent as it is")

        // The summary is as loud as the loudest.
        equal(AlertThrottle.summary([alert("a", "a", severity: .info), alert("b", "b", severity: .critical)], now: at(0)).severity, .critical, "loudest")

        // MARK: An all clear for a held alert cancels both.
        var eased = AlertThrottle()
        _ = eased.offer(alert("a", "first"), limit: limit, now: at(0))
        equal(eased.offer(alert("hot:a", "hot"), limit: limit, now: at(5)), .held, "held")
        equal(eased.offer(alert("hot:a", "cooled", resolved: true), limit: limit, now: at(50)), .eased, "its all clear cancels it")
        expect(eased.held.isEmpty, "neither goes out")

        // MARK: Duplicates: the same machine seen stopping from two machines.
        var mesh = AlertThrottle()
        let unlimited = AlertThrottle.Limit(count: 1, minutes: 0)
        equal(mesh.offer(alert("offline:spark", "spark stopped answering", machine: "studio"), limit: unlimited, now: at(0)), .send, "from studio")
        equal(mesh.offer(alert("offline:spark", "spark stopped answering", machine: "mini"), limit: unlimited, now: at(20)), .duplicate, "from mini: a duplicate")
        equal(mesh.offer(alert("down:k:127.0.0.1:8080", "qwen stopped", machine: "studio"), limit: unlimited, now: at(30)), .send, "a server on studio")
        equal(mesh.offer(alert("down:k:127.0.0.1:8080", "qwen stopped", machine: "mini"), limit: unlimited, now: at(31)), .send, "is not the same as one on mini")
        equal(mesh.offer(alert("offline:spark", "spark answers", machine: "studio", resolved: true), limit: unlimited, now: at(60)), .send, "the all clear is news")
        equal(mesh.offer(alert("offline:spark", "spark stopped answering", machine: "studio"), limit: unlimited, now: at(90)), .send, "stopping again after it is too")
        equal(mesh.offer(alert("offline:spark", "spark stopped answering", machine: "studio"), limit: unlimited, now: at(700)), .send, "ten minutes on, not a duplicate")

        // MARK: Which machine sends.
        typealias C = AlertSender.Candidate
        let me = C(id: "m", name: "mini", address: nil, reachable: true)
        let studio = C(id: "s", name: "Studio", address: "studio.local:7733", reachable: true)
        let air = C(id: "a", name: "air", address: "air.local:7733", reachable: true)
        let spark = C(id: "p", name: "spark", address: "spark.local:7733", reachable: true)
        equal(AlertSender.tries([studio, me, spark, air], me: "m").map(\.name), ["air", "mini"], "by name: air first, then this one")
        var down = air
        down.reachable = false
        equal(AlertSender.tries([studio, me, down], me: "m").map(\.name), ["mini"], "air down: this one takes over")
        equal(AlertSender.tries([me], me: "m").map(\.name), ["mini"], "alone: this one")
        let mini = C(id: "m", name: "mini", address: "mini.local:7733", reachable: true)
        equal(AlertSender.tries([spark, studio, mini], me: "p").map(\.name), ["mini", "spark"], "spark hands to mini, else sends itself")

        // MARK: The log's words.
        let sent = AlertLogEntry(id: 1, time: 0, alert: alert("a", "a"), outcome: .sent, to: nil,
                                 channels: [ChannelResult(channel: "ntfy", problem: nil)])
        equal(sent.outcomeText, "Sent to ntfy", "sent")
        var failed = sent
        failed.channels = [ChannelResult(channel: "ntfy", problem: "The server answered HTTP 500")]
        equal(failed.outcomeText, "ntfy: The server answered HTTP 500", "what failed")
        equal(AlertLogEntry(id: 2, time: 0, alert: alert("a", "a"), outcome: .handed, to: "air", channels: []).outcomeText, "Handed to air", "handed")

        // MARK: On the wire, an older alert without the new fields still reads.
        let old = try? JSONDecoder().decode(MonitorAlert.self, from: Data(#"{"id":"x","title":"t","body":"b"}"#.utf8))
        equal(old?.severity, .warning, "Warning by default")
        equal(old?.resolved, false, "not an all clear")
        let round = try? JSONDecoder().decode(MonitorAlert.self, from: JSONEncoder().encode(alert("a", "b", severity: .critical, resolved: true)))
        equal(round, alert("a", "b", severity: .critical, resolved: true), "round trip")

        // MARK: ntfy's loudness.
        equal(PhoneAlerts.priority(alert("a", "a", severity: .critical)), 5, "Critical is urgent")
        equal(PhoneAlerts.priority(alert("a", "a", severity: .critical, resolved: true)), 3, "an all clear is quiet")
        equal(PhoneAlerts.tag(alert("a", "a", resolved: true)), "white_check_mark", "✅ for the all clear")
    }
}
