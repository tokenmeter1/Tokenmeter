import Foundation

/// The Mac app shown from the background service: every part goes there and back, long histories send only
/// their tail, and the feed asks with each part's hash.
extension Tests {
    @MainActor static func serviceMirror() {
        // Each part as the service writes it is read back by the app's same store.
        let was = ServiceLink.isClient
        ServiceLink.isClient = true
        for part in ServiceMirror.parts {
            guard let data = part.encode(nil) else {
                expect(false, "\(part.name) is written")
                continue
            }
            expect(part.adopt(data).ok, "\(part.name) is read back")
        }
        ServiceLink.isClient = was

        // Not-a-number figures (a speed not measured yet) survive the trip.
        let figures = try? ServiceMirror.decoder.decode([Double].self, from: ServiceMirror.encoder.encode([1.5, .nan, .infinity]))
        equal(figures?.count, 3, "odd figures are written as text")
        expect(figures?[1].isNaN == true, "and read back as not a number")

        struct Row: Codable, Equatable { let time: Double; let text: String }
        let now = Date(timeIntervalSince1970: 100_000)
        let service = (0..<20).map { Row(time: 99_000 + Double($0) * 60, text: "r\($0)") }
        var mirror = Tail.mirror(service, since: nil, time: \.time, now: now)
        equal(mirror.cutoff, 100_000 - Tail.overlap, "at first, the last ten minutes")
        expect(mirror.rows.allSatisfy { $0.time > mirror.cutoff }, "only rows after the cutoff are sent")
        var app = Array(service.prefix(12))
        app.append(Row(time: 99_000 + 11.5 * 60, text: "stale"))
        app = Tail.adopt(mirror, into: app, time: \.time) ?? app
        equal(app, service, "the app's own copy ends as the service's")
        expect(Tail.adopt(mirror, into: app, time: \.time) == nil, "the same tail again changes nothing")
        let since = Tail.next(app, mirror, time: \.time)
        equal(since, service.last!.time, "next time, after the newest row")
        mirror = Tail.mirror(service, since: since, time: \.time, now: now)
        equal(mirror.rows.count, 10, "then the rows of the ten minutes before it")
        equal(Tail.next(app, mirror, time: \.time), since, "which keeps asking the same until a row arrives")

        let query = ServiceClient.feedQuery(["monitor", "requests"], hashes: ["monitor": "ab", "requests": "cd"],
                                            since: ["requests": 12.5], revision: 7, wait: 10, watched: false)
        equal(query, "p=%2Fmirror%2Fmonitor&h=ab&p=%2Fmirror%2Frequests%3Fsince%3D12%2E5&h=cd&r=7&wait=10&watch=0",
              "the feed asks for every part with the hash it has")
        equal(ServiceMirror.since("since=12.5"), 12.5, "and the service reads the since back")

        expect(WorkLock.take(), "the work lock is taken")
        expect(WorkLock.take(), "taking it again in the same process is fine")
        expect(!WorkLock.heldElsewhere, "this process holds it, not another")
    }
}
