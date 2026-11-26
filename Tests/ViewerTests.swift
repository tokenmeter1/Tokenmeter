import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Viewers: which entry wins between two lists, what a viewer may read, signing and the browser's cookie, the
/// pairing link, Tailscale's answer, and the QR code's sizes.
extension Tests {
    @MainActor static func viewers() {
        // MARK: Merging the lists: a removal wins, then the newer entry; a removed viewer keeps no key.
        let phone = MeshViewer(id: "v1", name: "Phone", token: "k1", pairedOn: "ada", paired: 10, removed: false, changed: 10)
        var renamed = phone
        renamed.name = "J's phone"
        renamed.changed = 20
        var gone = phone
        gone.removed = true
        gone.changed = 15
        equal(ViewerLogic.merge([phone], into: []).viewers, [phone], "a new viewer is taken in")
        equal(ViewerLogic.merge([renamed], into: [phone]).viewers.first?.name, "J's phone", "the newer entry wins")
        expect(!ViewerLogic.merge([phone], into: [renamed]).changed, "an older entry changes nothing")
        let removed = ViewerLogic.merge([gone], into: [renamed]).viewers.first
        expect(removed?.removed == true && removed?.token == "", "a removal wins over a newer entry, and drops the key")
        expect(ViewerLogic.merge([renamed], into: [removed!]).viewers.first?.removed == true, "a viewer can't come back once removed")

        // MARK: What a viewer may read.
        for path in ["/monitor", "/room/campus", "/insights", "/xray", "/usage", "/mesh", "/feed"] { expect(ViewerLogic.mayRead(path), "a viewer reads \(path)") }
        for path in ["/settings", "/engines", "/proxies", "/agents", "/mcp-proxies", "/mcp", "/setup", "/mesh/relay", "/lab", "/mirror/monitor"] {
            expect(!ViewerLogic.mayRead(path), "a viewer doesn't read \(path)")
        }
        expect(ViewerLogic.mayFeed("p=%2Fmonitor&h=&p=%2Finsights%3Fx%3D1&h=abc&r=3&wait=10"), "a feed of readable pages")
        expect(!ViewerLogic.mayFeed("p=%2Fmonitor&h=&p=%2Fengines&h="), "a feed with saved engines in it")
        expect(!ViewerLogic.mayFeed("p=%2Ffeed&h="), "a feed inside a feed")

        // MARK: Signing, as the apps do, and the check.
        var asked = URLRequest(url: URL(string: "http://studio:7733/monitor?span=hour")!)
        ViewerLogic.sign(&asked, id: "v1", token: "k1", now: 1_000)
        func arrived(_ method: String = "GET", path: String = "/monitor", query: String = "span=hour") -> LocalRequest {
            var headers: [String: String] = [:]
            for (name, value) in asked.allHTTPHeaderFields ?? [:] { headers[name.lowercased()] = value }
            return LocalRequest(method: method, path: path, query: query, headers: headers, body: Data())
        }
        expect(ViewerLogic.verify(arrived(), token: "k1", now: 1_010), "a signed request is the viewer's")
        expect(!ViewerLogic.verify(arrived(), token: "k2", now: 1_010), "another key didn't sign it")
        expect(!ViewerLogic.verify(arrived(path: "/settings"), token: "k1", now: 1_010), "the signature is for one path")
        expect(!ViewerLogic.verify(arrived("POST"), token: "k1", now: 1_010), "the signature is for one method")
        expect(!ViewerLogic.verify(arrived(), token: "k1", now: 1_000 + MeshLogic.clockSlack + 1), "an old signature")
        expect(!ViewerLogic.verify(arrived(), token: "", now: 1_010), "a removed viewer's empty key signs nothing")

        // MARK: The browser's cookie.
        let cookie = ViewerLogic.cookie(id: "v1", token: "k1", until: 5_000)
        expect(ViewerLogic.cookieHolds(cookie, token: "k1", now: 4_000), "the cookie holds")
        expect(!ViewerLogic.cookieHolds(cookie, token: "k1", now: 5_001), "the cookie ends")
        expect(!ViewerLogic.cookieHolds(cookie, token: "k2", now: 4_000), "another viewer's key")
        expect(!ViewerLogic.cookieHolds(cookie.replacingOccurrences(of: ".5000.", with: ".9000."), token: "k1", now: 4_000), "a lengthened cookie")
        equal(ViewerLogic.cookieParts(cookie)?.id, "v1", "the cookie names its viewer")

        // MARK: The pass to another machine.
        let pass = ViewerLogic.pass(id: "v1", token: "k1", until: 5_000)
        expect(ViewerLogic.passHolds(pass, token: "k1", now: 4_000), "the pass holds")
        expect(!ViewerLogic.passHolds(pass, token: "k1", now: 5_001), "the pass ends")
        expect(!ViewerLogic.passHolds(pass, token: "k2", now: 4_000), "a pass under another viewer's key")
        expect(!ViewerLogic.passHolds(pass.replacingOccurrences(of: ".5000.", with: ".9000."), token: "k1", now: 4_000), "a lengthened pass")
        let far = ViewerLogic.pass(id: "v1", token: "k1", until: 4_000 + ViewerLogic.passLife * 2)
        expect(!ViewerLogic.passHolds(far, token: "k1", now: 4_000), "a pass longer than a pass lasts")
        expect(!ViewerLogic.cookieHolds(pass, token: "k1", now: 4_000), "a pass isn't a cookie")
        expect(!ViewerLogic.passHolds(cookie, token: "k1", now: 4_000), "a cookie isn't a pass")
        equal(ViewerLogic.dashboards(https: "https://bo.tail1.ts.net", addresses: ["bo.tail1.ts.net:7733", "192.168.1.9:7733", "http://192.168.1.9:7733"]),
              ["https://bo.tail1.ts.net", "http://bo.tail1.ts.net:7733", "http://192.168.1.9:7733"], "a member's dashboards, HTTPS first")
        equal(ViewerLogic.dashboards(https: nil, addresses: ["10.0.0.2:7733"]), ["http://10.0.0.2:7733"], "no HTTPS address")
        equal(ViewerLogic.origins(["https://bo.tail1.ts.net", "http://10.0.0.2:7733", "http://10.0.0.2:7733/x", "http://a b;script-src *",
                                   "ftp://x", "https://bo.tail1.ts.net:8443"]),
              ["https://bo.tail1.ts.net", "http://10.0.0.2:7733", "https://bo.tail1.ts.net:8443"], "origins fit for the page's policy")
        equal(ViewerLogic.cookieValue("theme=dark; tm_viewer=\(cookie); other=1"), cookie, "our cookie among others")
        expect(ViewerLogic.cookieValue("theme=dark") == nil, "no cookie of ours")
        expect(ViewerLogic.setCookie(cookie, until: 5_000, now: 4_000).hasSuffix("Max-Age=1000; HttpOnly; SameSite=Strict"), "the cookie is HttpOnly and strict")
        equal(ViewerLogic.cleanName("  J's\nphone  "), "J's phone", "a name on one line")
        equal(ViewerLogic.cleanName(""), "A viewer", "a viewer with no name")
        expect(ViewerLogic.newCode().count == 6, "a code is six digits")

        // MARK: The pairing link: the Tailscale name, else its address, else the local network.
        equal(ViewerLogic.pairingHost(tailscaleName: "studio.tail1.ts.net", tailscaleAddress: "100.64.0.2", addresses: ["192.168.1.2:7733"]),
              "studio.tail1.ts.net", "the Tailscale name first")
        equal(ViewerLogic.pairingHost(tailscaleName: nil, tailscaleAddress: "100.64.0.2", addresses: ["192.168.1.2:7733"]), "100.64.0.2", "then its address")
        equal(ViewerLogic.pairingHost(tailscaleName: nil, tailscaleAddress: nil, addresses: ["192.168.1.2:7733"]), "192.168.1.2", "then the local network")
        equal(ViewerLogic.pairingLink(host: "studio", port: 7733, code: "012345"), "http://studio:7733/view/#pair=012345", "the link")

        // MARK: Tailscale's own answer about this machine.
        let up = #"{"BackendState":"Running","Self":{"DNSName":"studio.tail1234.ts.net.","TailscaleIPs":["100.101.102.103","fd7a:115c:a1e0::1"]}}"#
        equal(TailscaleSelf.parse(up), TailscaleSelf.Info(name: "studio.tail1234.ts.net", address: "100.101.102.103"), "the name and IPv4 address")
        expect(TailscaleSelf.parse(#"{"BackendState":"Stopped","Self":{"DNSName":"a.b.ts.net."}}"#) == nil, "Tailscale stopped")
        expect(TailscaleSelf.parse("not json") == nil, "no answer")

        // MARK: What `tailscale serve` puts on HTTPS, and the pairing link that uses it.
        let serve = #"{"TCP":{"443":{"HTTPS":true},"8443":{"HTTPS":true},"80":{"HTTP":true}},"Web":{"studio.tail1234.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:7733"}}},"studio.tail1234.ts.net:8443":{"Handlers":{"/":{"Proxy":"localhost:9000/"}}},"studio.tail1234.ts.net:80":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:7000"}}},"other.tail1234.ts.net:443":{"Handlers":{"/files":{"Path":"/srv"}}}}}"#
        let served = TailscaleSelf.served(serve)
        equal(served[7733], "https://studio.tail1234.ts.net", "port 443 needs no number")
        equal(served[9000], "https://studio.tail1234.ts.net:8443", "another HTTPS port is named")
        expect(served[7000] == nil, "plain HTTP isn't offered")
        equal(served.count, 2, "only handlers for the whole site")
        expect(TailscaleSelf.served("{}").isEmpty && TailscaleSelf.served("not json").isEmpty, "nothing served")
        equal(ViewerLogic.pairingLink(host: "studio", port: 7733, code: "012345", https: "https://studio.tail1234.ts.net"),
              "https://studio.tail1234.ts.net/view/#pair=012345", "the HTTPS link when Tailscale serves one")
        expect(ViewerLogic.setCookie(cookie, until: 5_000, now: 4_000, secure: true).hasSuffix("SameSite=Strict; Secure"), "Secure over HTTPS")
        expect(ViewerLogic.overHTTPS(["x-forwarded-proto": "https"]) && !ViewerLogic.overHTTPS([:]), "HTTPS through a proxy")

        // MARK: A request a proxy on this machine passed on is another machine's.
        equal(LocalRequest.peer(loopback: true, headers: [:]), "local", "this machine")
        equal(LocalRequest.peer(loopback: false, headers: [:]), "remote", "another machine")
        equal(LocalRequest.peer(loopback: true, headers: ["x-forwarded-for": "100.64.0.9"]), "remote", "passed on by a proxy")
        equal(LocalRequest.peer(loopback: true, headers: ["tailscale-user-login": "j@example.com"]), "remote", "passed on by tailscale serve")

        // MARK: QR codes: the smallest version that holds the text, square, finder patterns in three corners.
        let small = QRCode.encode("A")!
        equal(small.count, 21, "one character is version 1")
        equal(QRCode.encode("http://studio.tail1234.ts.net:7733/view/#pair=123456")!.count, 33, "a pairing link is version 4")
        expect(QRCode.encode(String(repeating: "x", count: 700)) == nil, "too long for version 20")
        let big = QRCode.encode(String(repeating: "7", count: 300))!
        expect(big.allSatisfy { $0.count == big.count }, "a QR code is square")
        let finder = (0..<7).map { y in (0..<7).map { x in small[y][x] } }
        expect(finder[0].allSatisfy { $0 } && finder[3] == [true, false, true, true, true, false, true], "the top left finder pattern")
        expect(small[0][20] && small[20][0] && !small[7][7], "finder patterns in three corners and their light border")
        equal(QRCode.dataCodewords(1), 16, "version 1-M holds 16 data codewords")
        equal(QRCode.dataCodewords(10), 216, "version 10-M holds 216 data codewords")
        expect(QRCode.terminal("A")?.split(separator: "\n").count == 13, "the terminal picture is two rows to a line")
    }
}
