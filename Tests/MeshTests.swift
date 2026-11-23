import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The mesh's rules: signing, which entry of two lists wins, requests and their decisions, and who is reached
/// through whom.
extension Tests {
    @MainActor static func mesh() {
        // MARK: SHA-256 and HMAC, against the published vectors (FIPS 180-4, RFC 4231).
        func sha(_ text: String) -> String { MeshCrypto.hex(MeshCrypto.sha256(Array(text.utf8))) }
        equal(sha(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "SHA-256 of nothing")
        equal(sha("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256 of abc")
        equal(sha("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
              "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "SHA-256 over two blocks")
        equal(MeshCrypto.hex(MeshCrypto.sha256([UInt8](repeating: 0x61, count: 1_000_000))),
              "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0", "SHA-256 of a million a's")
        equal(MeshCrypto.hex(MeshCrypto.hmac(key: [UInt8](repeating: 0x0b, count: 20), message: Array("Hi There".utf8))),
              "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7", "HMAC, RFC 4231 case 1")
        equal(MeshCrypto.sign("what do ya want for nothing?", key: "Jefe"),
              "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843", "HMAC, RFC 4231 case 2")
        equal(MeshCrypto.hex(MeshCrypto.hmac(key: [UInt8](repeating: 0xaa, count: 131), message: Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8))),
              "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54", "HMAC with a key longer than a block")
        expect(MeshCrypto.same("abc", "abc") && !MeshCrypto.same("abc", "abd") && !MeshCrypto.same("abc", "abcd"), "comparing signatures")
        let one = MeshCrypto.random()
        expect(one.count == 64 && one != MeshCrypto.random(), "ids and keys are 32 random bytes in hex")

        // MARK: Signing a request and checking it.
        var asked = URLRequest(url: URL(string: "http://spark-2:7733/mesh/relay?to=abc&p=%2Fshared%2Fhistory%3Fsince%3D5")!)
        MeshLogic.sign(&asked, id: "me", token: "key", now: 1_000)
        func arrived(_ method: String = "GET", path: String = "/mesh/relay", query: String = "to=abc&p=%2Fshared%2Fhistory%3Fsince%3D5",
                     change: (inout [String: String]) -> Void = { _ in }) -> LocalRequest {
            var headers: [String: String] = [:]
            for (name, value) in asked.allHTTPHeaderFields ?? [:] { headers[name.lowercased()] = value }
            change(&headers)
            return LocalRequest(method: method, path: path, query: query, headers: headers, body: Data())
        }
        expect(MeshLogic.verify(arrived(), token: "key", now: 1_030), "a signed request is the member's")
        expect(!MeshLogic.verify(arrived(), token: "another key", now: 1_030), "another key didn't sign it")
        expect(!MeshLogic.verify(arrived("POST"), token: "key", now: 1_030), "the signature is for one method")
        expect(!MeshLogic.verify(arrived(path: "/mesh/sync"), token: "key", now: 1_030), "the signature is for one path")
        expect(!MeshLogic.verify(arrived(query: "to=abd&p=%2Fshared%2Fhistory%3Fsince%3D5"), token: "key", now: 1_030), "the signature is for one query")
        expect(!MeshLogic.verify(arrived { $0[MeshLogic.memberHeader] = "someone else" }, token: "key", now: 1_030), "the signature is for one member")
        expect(!MeshLogic.verify(arrived(), token: "key", now: 1_000 + MeshLogic.clockSlack + 1), "an old signature doesn't count")
        expect(!MeshLogic.verify(arrived { $0[MeshLogic.signHeader] = nil }, token: "key", now: 1_030), "an unsigned request isn't a member's")
        equal(MeshLogic.target(of: URL(string: "http://a:1")!), "/", "the target of a bare address")
        expect(MeshLogic.same("Spark-2", "spark-2:\(StatusReport.defaultPort)") && !MeshLogic.same("spark-2", "spark-2:7744"), "the same address, with and without its port")

        // MARK: Which entry wins when two lists disagree.
        func member(_ id: String, gen: Int = 1, removed: Bool = false, changed: Double = 0, name: String? = nil) -> MeshMember {
            MeshMember(id: id, name: name ?? id, addresses: ["\(id):7733"], token: "key-" + id, version: "0.7.8", gen: gen, removed: removed, changed: changed)
        }
        expect(MeshLogic.wins(member("b", gen: 2, removed: true), over: member("b", gen: 1, changed: 99)), "a removal beats what the machine said before")
        expect(MeshLogic.wins(member("b", gen: 3), over: member("b", gen: 2, removed: true, changed: 99)), "letting it back in beats the removal")
        expect(MeshLogic.wins(member("b", removed: true), over: member("b", changed: 99)), "between equal counts the removal wins")
        expect(MeshLogic.wins(member("b", changed: 2), over: member("b", changed: 1)) && !MeshLogic.wins(member("b", changed: 1), over: member("b", changed: 1)),
               "between equal counts the newer entry wins, and the same entry changes nothing")
        let mine = [member("me"), member("b", changed: 5)]
        var merged = MeshLogic.merge([member("b", changed: 9, name: "renamed"), member("c"), member("me", gen: 2, removed: true), member("")], into: mine, me: "me")
        equal(merged.members.map(\.name), ["me", "renamed", "c"], "a newer entry and a new member are taken, this machine's own entry isn't")
        expect(merged.changed && merged.aboutMe?.removed == true, "what others say about this machine comes back apart")
        merged = MeshLogic.merge([member("b", changed: 1)], into: mine, me: "me")
        expect(!merged.changed && merged.members == mine, "an older entry changes nothing")

        // MARK: Requests and what was decided about them.
        func request(_ id: String, _ state: MeshRequest.State = .waiting, asked: Double = 100, until: Double = 0, changed: Double = 100) -> MeshRequest {
            MeshRequest(id: id, name: id, addresses: [], token: "key-" + id, version: "0.7.8", asked: asked, state: state, until: until, changed: changed)
        }
        expect(request("n").isOpen(at: 200) && !request("n").isOpen(at: 100 + MeshLogic.requestLife), "a request shows until a week passes without asking")
        expect(!request("n", .later, until: 500).isOpen(at: 300) && request("n", .later, until: 500).isOpen(at: 500), "Not Now puts it away for a while")
        expect(!request("n", .later, asked: 100, until: 500).isOpen(at: 500 + MeshLogic.askingWithin), "and it only comes back if the machine still asks")
        expect(!request("n", .ignored).isOpen(at: 200) && !request("n", .allowed).isOpen(at: 200), "ignored and allowed requests don't show as waiting")
        var requests = MeshLogic.merge([request("n", .ignored, asked: 100, changed: 150)], into: [request("n", asked: 180)], members: mine, me: "me", now: 200)
        expect(requests.changed && requests.requests == [request("n", .ignored, asked: 180, changed: 150)], "the later decision wins and the later asking is kept")
        requests = MeshLogic.merge([request("n", .waiting, changed: 160)], into: requests.requests, members: mine, me: "me", now: 200)
        equal(requests.requests.map(\.state), [.waiting], "taking a decision back is a later decision")
        requests = MeshLogic.merge([request("n", .waiting, changed: 100)], into: [request("n", .ignored, changed: 150)], members: mine, me: "me", now: 200)
        expect(!requests.changed && requests.requests.map(\.state) == [.ignored], "an earlier state doesn't undo a decision")
        requests = MeshLogic.merge([request("b"), request("me"), request("")], into: [], members: mine, me: "me", now: 200)
        equal(requests.requests, [], "no request is kept from a member, from this machine or without an id")
        requests = MeshLogic.merge([], into: [request("old"), request("kept", .ignored), request("done", .allowed, changed: 100)], members: mine, me: "me",
                                   now: 100 + MeshLogic.requestLife + 1)
        expect(requests.changed && requests.requests.map(\.id) == ["kept"], "old requests go, ignored ones stay until someone allows them after all")
        let removedMember = [member("me"), member("b", gen: 2, removed: true)]
        equal(MeshLogic.merge([request("b")], into: [], members: removedMember, me: "me", now: 200).requests.map(\.id), ["b"], "a removed machine may ask again")

        // MARK: Who is reached, directly and through others.
        equal(MeshLogic.reach(direct: ["b"], reported: ["b": ["c": 1, "me": 1, "d": 2, "e": 3]], me: "me"), ["b": 1, "c": 2, "d": 3],
              "members a neighbour reaches are reached through it, up to three away")
        equal(MeshLogic.reach(direct: ["b", "c"], reported: ["b": ["c": 1], "c": ["d": 2], "x": ["y": 1]], me: "me"), ["b": 1, "c": 1, "d": 3],
              "a direct answer counts before a longer way, and only neighbours that answer are believed")
        equal(MeshLogic.reach(direct: [], reported: ["b": ["c": 1]], me: "me"), [:], "nobody answers: nobody is reached")

        // MARK: What an earlier version saved still loads.
        let saved = Data(#"{"machineID":"me","token":"key","members":[]}"#.utf8)
        let loaded = try? JSONDecoder().decode(MeshState.self, from: saved)
        expect(loaded?.machineID == "me" && loaded?.requests == [] && loaded?.keys == [:], "a saved mesh without the later fields loads")

        #if os(Linux) || TOKENMETER_SERVICE
        // MARK: Naming a machine in a command.
        let machines = [(id: "aaaaaaaa1111", name: "Spark"), (id: "aaaaaaaa2222", name: "spark"), (id: "bbbbbbbb3333", name: "Studio")]
        func pick(_ name: String) -> String {
            switch MeshRoutes.pick(name, from: machines, what: "member") {
            case .success(let id): return id
            case .failure(let problem): return problem.text
            }
        }
        equal(pick("studio"), "bbbbbbbb3333", "by its name, whatever the case")
        equal(pick("aaaaaaaa2222"), "aaaaaaaa2222", "by its id")
        equal(pick("bbbbbb"), "bbbbbbbb3333", "by the start of its id")
        expect(pick("Spark").hasPrefix("2 are called “Spark”"), "two with one name must be named by id")
        expect(pick("aaaaaaaa").hasPrefix("2 are called"), "and the start of an id must be enough to tell them apart")
        equal(pick("nobody"), "No member is called “nobody”.", "a name nobody has")
        #endif
    }
}

/// Finding other services on the local network: the multicast DNS messages Tokenmeter writes and reads.
extension Tests {
    static func meshDNS() {
        let id = "5b1f0c7ad2e94c1e8f3a6b9d0c2e4f6a8b1d3f5a7c9e0b2d4f6a8c0e2b4d6f80"
        let spark = MeshDNS.Announcement(name: "Spark.2 – atelier", id: id, port: 7744, version: "0.7.9", members: 3, addresses: ["192.168.1.61", "10.0.0.2", "nonsense"])

        // MARK: What is written reads back.
        let question = MeshDNS.parse(MeshDNS.query())
        expect(question?.response == false && question?.questions == [MeshDNS.Message.Question(name: "_tokenmeter._tcp.local", type: MeshDNS.typePTR)], "the question asks who offers Tokenmeter")
        expect(question.map { MeshDNS.asks($0) == (true, false) } ?? false, "and a service knows it is asked")
        let message = MeshDNS.parse(MeshDNS.response(spark, listing: true))
        equal(message?.records.map(\.type) ?? [], [MeshDNS.typePTR, MeshDNS.typePTR, MeshDNS.typeSRV, MeshDNS.typeTXT, MeshDNS.typeA, MeshDNS.typeA], "an announcement's records, without the address that isn't one")
        equal(message?.records.first?.target ?? "", "_tokenmeter._tcp.local", "the list of services names Tokenmeter's")
        equal(message?.records.filter { $0.type == MeshDNS.typeA }.map(\.address) ?? [], ["192.168.1.61", "10.0.0.2"], "its addresses")
        expect(message.map { MeshDNS.asks($0) == (false, false) } ?? false, "an announcement isn't a question")
        let heard = message.map { MeshDNS.found(in: $0, from: "192.168.1.61", now: 500) }
        equal(heard?.found ?? [], [MeshFound(id: id, name: "Spark.2 – atelier", address: "192.168.1.61:7744", version: "0.7.9", members: 3, seen: 500)],
              "a service is found with its name, where the announcement came from, its port, its version and its mesh's size")
        expect(spark.instance.hasSuffix(" 5b1f0c") && !spark.instance.contains("."), "the service's label is one label, and two machines with one name differ")
        let goodbye = MeshDNS.parse(MeshDNS.response(spark, ttl: 0)).map { MeshDNS.found(in: $0, from: "192.168.1.61", now: 500) }
        expect(goodbye?.found == [] && goodbye?.gone == [id], "a goodbye takes the service off the list")
        let long = MeshDNS.Announcement(name: String(repeating: "é", count: 80), id: id, port: 1, version: "", members: 1, addresses: [])
        expect(long.instance.utf8.count <= 63 && MeshDNS.parse(MeshDNS.response(long)) != nil, "a long name still fits a label")

        // MARK: What other programs write: compressed names, other services, nonsense.
        func word(_ value: Int) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xff)] }
        // PTR _tokenmeter._tcp.local -> Studio._tokenmeter._tcp.local, then SRV and TXT naming it by pointer, as Avahi and Bonjour do.
        var packet: [UInt8] = [0, 0, 0x84, 0, 0, 0, 0, 3, 0, 0, 0, 0]
        let serviceAt = packet.count
        packet += MeshDNS.encoded("_tokenmeter._tcp.local")
        packet += [0, 12, 0, 1, 0, 0, 0, 120]
        var instance: [UInt8] = [6]
        instance += Array("Studio".utf8)
        instance += [0xC0, UInt8(serviceAt)]
        packet += word(instance.count)
        let instanceAt = packet.count
        packet += instance
        var target: [UInt8] = [6]
        target += Array("studio".utf8)
        target += [0xC0, UInt8(serviceAt + 17)]   // "local", inside the first name
        packet += [0xC0, UInt8(instanceAt), 0, 33, 0x80, 1, 0, 0, 0, 120]
        packet += word(6 + target.count)
        packet += [0, 0, 0, 0]
        packet += word(7733)
        packet += target
        var entries: [UInt8] = []
        for entry in ["id=\(id)", "V=0.7.9", "novalue", "m=x"] {
            entries.append(UInt8(entry.utf8.count))
            entries += Array(entry.utf8)
        }
        packet += [0xC0, UInt8(instanceAt), 0, 16, 0x80, 1, 0, 0, 0, 120]
        packet += word(entries.count)
        packet += entries
        let compressed = MeshDNS.parse(packet)
        equal(compressed?.records.map(\.name) ?? [], ["_tokenmeter._tcp.local", "studio._tokenmeter._tcp.local", "studio._tokenmeter._tcp.local"], "names written with pointers are read whole")
        equal(compressed?.records[1].target ?? "", "studio.local", "a target that points into another name")
        equal(compressed.map { MeshDNS.found(in: $0, from: "10.0.0.9", now: 1).found } ?? [],
              [MeshFound(id: id, name: "studio", address: "10.0.0.9:7733", version: "0.7.9", members: 1, seen: 1)],
              "a service another program announced is found, by its label when it gives no name")
        var loop = packet
        loop[instanceAt + 7] = 0xC0
        loop[instanceAt + 8] = UInt8(instanceAt)
        expect(MeshDNS.parse(loop) == nil, "a name that points at itself ends the reading")
        expect(MeshDNS.parse(Array(packet.prefix(40))) == nil && MeshDNS.parse([]) == nil, "a message cut short isn't read")
        var noID = MeshDNS.Announcement(name: "Printer", id: "", port: 631, version: "", members: 1, addresses: [])
        expect(MeshDNS.parse(MeshDNS.response(noID)).map { MeshDNS.found(in: $0, from: "10.0.0.3", now: 1).found.isEmpty } ?? false, "a service without an id isn't Tokenmeter's")
        noID.id = "not hex at all, though long enough"
        expect(MeshDNS.parse(MeshDNS.response(noID)).map { MeshDNS.found(in: $0, from: "10.0.0.3", now: 1).found.isEmpty } ?? false, "nor one whose id isn't an id")
        func asking(_ name: String) -> [UInt8] {
            var bytes: [UInt8] = [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]
            bytes += MeshDNS.encoded(name)
            bytes += [0, 12, 0, 1]
            return bytes
        }
        let other = MeshDNS.parse(asking("_ipp._tcp.local"))
        expect(other.map { MeshDNS.asks($0) == (false, false) } ?? false, "a question about another service isn't answered")
        let all = MeshDNS.parse(asking("_services._dns-sd._udp.local"))
        expect(all.map { MeshDNS.asks($0) == (false, true) } ?? false, "a question about every service is")
    }
}
