import Foundation

/// Resends per connection: the kernel's counts on the connections to machines Tokenmeter already calls (Linux),
/// the Mac's own resend share, and both on the campus's Wire side.
extension Tests {
    static func peerTraffic() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // MARK: `ss -tinH state established`, every connection.
        func ss(sent: Int, received: Int, segments: Int, resent: Int, port: Int = 41000) -> String {
            """
            0      0      192.168.1.5:\(port)    192.168.1.9:8080
            \t cubic wscale:7,7 rto:204 rtt:0.4/0.2 bytes_sent:\(sent) bytes_received:\(received) segs_out:\(segments) segs_in:90 retrans:0/\(resent) rcv_space:14600
            0      0      192.168.1.5:22    10.9.9.9:51000
            \t cubic bytes_sent:999999 bytes_received:5 segs_out:9999 retrans:0/9999
            0      0      [::ffff:192.168.1.5]:7733    [::ffff:192.168.1.9]:51234
            \t cubic bytes_sent:100 bytes_received:200 segs_out:10
            """
        }
        let before = PeerTraffic.sockets(fromSS: ss(sent: 1_000_000, received: 50_000, segments: 1000, resent: 10))
        equal(before.count, 3, "every established connection")
        equal(before.first.map { [$0.sent, $0.received, $0.segments, $0.resent] }, [1_000_000, 50_000, 1000, 10], "its counters, retrans by its total")
        equal(before.last?.resent, 0, "no retrans field is none")
        let after = PeerTraffic.sockets(fromSS: ss(sent: 11_000_000, received: 550_000, segments: 2000, resent: 40))
        let names = ["192.168.1.9": "studio.local"]
        let flows = PeerTraffic.flows(from: before, to: after, seconds: 5, names: names)
        equal(flows.map(\.peer), ["studio.local"], "only the machines Tokenmeter calls, under the name it calls them")
        equal(flows.first?.connections, 2, "both connections to it, on any port and either side")
        equal(flows.first.map { [$0.sentPerSecond, $0.receivedPerSecond] }, [2_000_000, 100_000], "bytes a second each way")
        equal(flows.first?.resendPercent, 3, "30 of 1000 segments sent again is 3%")
        let few = PeerTraffic.flows(from: before, to: PeerTraffic.sockets(fromSS: ss(sent: 1_001_000, received: 50_000, segments: 1100, resent: 20)),
                                    seconds: 5, names: names)
        equal(few.first?.resendPercent, nil, "under 200 segments, no share")
        let reopened = PeerTraffic.flows(from: after, to: before, seconds: 5, names: names)
        equal(reopened.first.map { [$0.sentPerSecond, $0.receivedPerSecond] }, [0, 0], "a connection whose counters went back starts over")
        equal(PeerTraffic.flows(from: before, to: after, seconds: 0.1, names: names).count, 0, "no rate from reads too close together")
        equal(PeerTraffic.literal("10.0.0.2"), "10.0.0.2", "an IPv4 address is its own")
        equal(PeerTraffic.literal("[fe80::1]"), "fe80::1", "an IPv6 one too, without brackets")
        equal(PeerTraffic.literal("studio.local"), nil, "a name is looked up")
        equal(PeerTraffic.literal("cafe"), nil, "a name of hex letters is a name")

        // MARK: The resend share over a window, on Linux and the Mac.
        var window = ResendWindow()
        equal(window.add(sent: 1000, again: 0, at: t0), nil, "one reading says nothing")
        equal(window.add(sent: 1100, again: 5, at: t0.addingTimeInterval(2)), nil, "nor under 5 s")
        equal(window.add(sent: 2000, again: 20, at: t0.addingTimeInterval(6)), 2, "20 of 1000 over 6 s is 2%")
        equal(window.add(sent: 10, again: 0, at: t0.addingTimeInterval(8)), nil, "counters that went back start over")
        var words = [UInt32](repeating: 0, count: 40)
        words[15] = 5000; words[18] = 7
        equal(TCPResends.counts(words).map { [$0.sent, $0.again] }, [5000, 7], "the Mac's sndtotal and sndrexmitpack")
        equal(TCPResends.counts([1, 2, 3]).map { [$0.sent, $0.again] }, nil, "a short answer is none")
        let mac = TCPResends()
        _ = mac.add(sent: UInt32.max - 499, again: 10, at: t0)
        equal(mac.add(sent: 500, again: 60, at: t0.addingTimeInterval(10)), 5, "a counter that wrapped still counts: 50 of 1000")

        // MARK: On the Wire side.
        let now = Date()
        func report(_ host: String, peers: [PeerFlow] = []) -> StatusReport {
            var report = StatusReport(host: host, time: now)
            var card = StatusReport.Server(id: "llama:8080:m", engine: "llama.cpp", model: "m", host: "127.0.0.1", port: 8080, status: "online")
            card.activeRequests = 1; card.slots = 2
            report.servers = [card]
            if !peers.isEmpty { report.system.peerTraffic = peers }
            return report
        }
        let resending = PeerFlow(peer: "10.0.0.2", sentPerSecond: 2_000_000, receivedPerSecond: 100_000, resendPercent: 3, connections: 2)
        var campus = CampusState(at: now)
        campus.plots = [Facility.plot(report("ada", peers: [resending]), id: "here", remote: false, now: now),
                        Facility.plot(report("bo"), id: "10.0.0.2:7733", remote: true, now: now)]
        campus.facilities = Facility.facilities(report("ada"), machineID: "here", now: now) + Facility.facilities(report("bo"), machineID: "10.0.0.2:7733", now: now)
        equal(campus.plots[0].wire?.peers, [resending], "a machine keeps its kernel's connection counts")
        let wired = CampusScene.of(campus).wired(campus)
        equal(wired.links.first?.tone, "amber", "3% resent on the connections to the other end makes its road amber, with no round trip known")
        let row = wired.plots[0].meters.first { $0.name == "To 10.0.0.2" }
        equal(row?.text, "↑ 2.0 MB/s ↓ 100 KB/s · resends 3.0%", "a row on the machine for the connections to it")
        expect(row?.detail.contains("Counted by the kernel") == true && row?.tone == "amber", "labelled as the kernel's count")
        campus.plots[0].wire?.peers = [PeerFlow(peer: "10.0.0.2", sentPerSecond: 1, receivedPerSecond: 1, resendPercent: 0.1, connections: 1)]
        equal(CampusScene.of(campus).wired(campus).links.first?.tone, "green", "a little resending is still a green road")
    }
}
