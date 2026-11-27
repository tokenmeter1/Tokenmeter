import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Viewers: phones, tablets and browsers that look at the mesh and change nothing. A viewer is let in once, on
// any member, with a short code that member shows ("Add a Viewer" on the Mesh page, or `tokenmeter mesh viewer`).
// It gets a key of its own, which every member learns through the mesh's lists, so it can read any member.
//
// A viewer may only read: the GET paths in `ViewerLogic.paths`, and `/feed` with those paths inside. The service
// checks that on every request, so nothing a viewer runs (an app, a web page, a tampered copy of either) can change
// a setting, start a test or make a model run. Removing a viewer on any member shuts it out of all of them.
//
// An app signs each request with its key, as members do (`x-tokenmeter-viewer`, `-time`, `-sign`), so the key
// never crosses the network after pairing. A browser can't sign over plain http (its crypto needs https), so it
// gets a cookie instead, made from the viewer's key: any member can check it, and removing the viewer voids it.

/// One viewer, as every member keeps it.
struct MeshViewer: Codable, Equatable, Identifiable, Sendable {
    var id: String
    /// The name it gave when it paired, such as "J's iPhone".
    var name: String
    /// Its key. Emptied once it is removed.
    var token: String
    /// The member it paired with, by name, and when (seconds since 1970).
    var pairedOn: String
    var paired: Double
    var removed: Bool
    /// When this entry last changed: the newer one wins, but a removal always beats the viewer being there.
    var changed: Double
}

/// The rules about viewers, apart from any network or saved state, so they can be checked alone.
enum ViewerLogic {
    static let viewerHeader = "x-tokenmeter-viewer"
    /// Set by the service on a request it let a viewer make; a client's own header of this name is replaced.
    static let viewerIDHeader = "x-tokenmeter-viewer-id"
    static let cookieName = "tm_viewer"
    /// How long a browser's cookie lasts.
    static let cookieLife = 30 * 86_400.0
    /// How long a pairing code works, and how many wrong codes void it.
    static let codeLife = 600.0
    static let codeTries = 5
    static let nameLimit = 60

    /// What a viewer may read with GET: the pages the viewers show. Never settings, saved engines (their keys),
    /// proxies, agents' setup, the MCP endpoint, or anything that makes a model run.
    static let paths: Set<String> = Set<String>([
        "/", "/status", "/metrics", "/monitor", "/servers", "/server", "/gpu", "/machines", "/history", "/river", "/reading",
        "/room", "/room/campus", "/room/history", "/topology",
        "/performance", "/performance/history", "/usage", "/costs",
        "/insights", "/insights/history", "/insights/visibility",
        // The last alerts and what each channel answered (never the channels' settings or secrets).
        "/alerts/log",
        // Targets and how each stands (read only).
        "/targets",
        // What each key and model spent or would cost (key names, never the keys).
        "/spend",
        "/xray", "/xray/session", "/xray/compare", "/xray/similar", "/xray/tokens", "/xray/trace", "/xray/tools", "/live/streams", "/dig", "/gizmo",
        // Gizmo on the pages: his notes, and what each figure is for Explain mode (read only; the web viewer keeps
        // what he already said in the browser).
        "/gizmo/notes", "/gizmo/glossary", "/gizmo/explain",
        "/mesh", "/viewer", "/viewer/pass", "/feed", "/agents/live",
        // A picked stretch and the workload tests made from it, read only.
        "/room/stretch", "/lab/workloads", "/lab/workload/compare",
        // Standard runs kept on this machine, read only (no result files: those are signed for sharing on purpose).
        "/bench", "/bench/run", "/bench/compare",
        // Share cards, with machine names, own client names and request counts locked off for a viewer.
        "/share/card",
        // Gizmo's incident drills, which read only their own made-up recordings.
        "/drills", "/drill", "/drill/room/campus", "/drill/xray", "/drill/xray/session", "/drill/xray/trace", "/drill/reveal",
        "/shared/history", "/machine/history", "/shared/insights", "/shared/room",
    ]).union(webPaths)

    /// The web dashboard's own files (Linux/WebRoutes.swift), which hold no figures: anyone who can reach the port
    /// gets them (`StatusEndpoint.sharedPaths`), so a browser that isn't paired yet is shown the sign-in form.
    static let webPaths: Set<String> = [
        "/view", "/view/", "/view/app.js", "/view/style.css", "/view/campus.js", "/view/inside.js", "/view/live.js", "/view/figure.js", "/view/share.js",
        // What makes it a home-screen app: the manifest, the service worker and the icons.
        "/view/manifest.webmanifest", "/view/sw.js",
        "/view/icons/icon-180.png", "/view/icons/icon-192.png", "/view/icons/icon-512.png",
    ]

    /// Whether a viewer may read `path` (without its query).
    static func mayRead(_ path: String) -> Bool { paths.contains(path) }

    /// Whether every path a viewer's `/feed` names is one it may read. The query is `p=…&h=…&r=…`.
    static func mayFeed(_ query: String) -> Bool {
        for item in query.split(separator: "&") {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == "p" else { continue }
            let full = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            let path = String(full.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            if path == "/feed" || !mayRead(path) { return false }
        }
        return true
    }

    /// `incoming` merged into `mine`: a removal wins, then the newer entry. Removed entries are kept (without
    /// their key) so a member that was away can't bring a viewer back.
    static func merge(_ incoming: [MeshViewer], into mine: [MeshViewer]) -> (viewers: [MeshViewer], changed: Bool) {
        var result = mine
        var changed = false
        for entry in incoming where !entry.id.isEmpty {
            var entry = entry
            if entry.removed { entry.token = "" }
            if let index = result.firstIndex(where: { $0.id == entry.id }) {
                let kept = result[index]
                let wins = entry.removed != kept.removed ? entry.removed : entry.changed > kept.changed
                if wins, entry != kept {
                    result[index] = entry
                    changed = true
                }
            } else {
                result.append(entry)
                changed = true
            }
        }
        return (result, changed)
    }

    /// A name fit to show: one line, not too long.
    static func cleanName(_ name: String) -> String {
        let line = name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? "A viewer" : String(line.prefix(nameLimit))
    }

    /// A pairing code: six digits.
    static func newCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String(format: "%06d", Int.random(in: 0...999_999, using: &generator))
    }

    // MARK: Signing

    /// The headers that sign `request` as the viewer `id`: what the apps send.
    static func sign(_ request: inout URLRequest, id: String, token: String, now: Double = Date().timeIntervalSince1970) {
        guard let url = request.url else { return }
        let time = String(Int(now))
        request.setValue(id, forHTTPHeaderField: viewerHeader)
        request.setValue(time, forHTTPHeaderField: MeshLogic.timeHeader)
        request.setValue(MeshCrypto.sign(MeshLogic.message(method: request.httpMethod ?? "GET", target: MeshLogic.target(of: url), time: time, id: id), key: token),
                         forHTTPHeaderField: MeshLogic.signHeader)
    }

    /// Whether a request is signed with `token` as the viewer it names, within the clock slack.
    static func verify(_ request: LocalRequest, token: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard !token.isEmpty, let id = request.headers[viewerHeader], let time = request.headers[MeshLogic.timeHeader],
              let signature = request.headers[MeshLogic.signHeader], let stamp = Double(time), abs(now - stamp) <= MeshLogic.clockSlack else { return false }
        let target = request.query.isEmpty ? request.path : request.path + "?" + request.query
        return MeshCrypto.same(signature, MeshCrypto.sign(MeshLogic.message(method: request.method, target: target, time: time, id: id), key: token))
    }

    // MARK: The browser's cookie

    /// The cookie's value for a viewer: its id, when it ends, and a signature of both under its key.
    static func cookie(id: String, token: String, until: Double) -> String {
        let end = String(Int(until))
        return "\(id).\(end).\(MeshCrypto.sign("viewer-cookie\n\(id)\n\(end)", key: token))"
    }

    /// The viewer id and end a cookie's value claims; still to be checked with `cookieHolds`.
    static func cookieParts(_ value: String) -> (id: String, until: Double)? {
        let parts = value.split(separator: ".")
        guard parts.count == 3, let until = Double(parts[1]) else { return nil }
        return (String(parts[0]), until)
    }

    static func cookieHolds(_ value: String, token: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard !token.isEmpty, let parts = cookieParts(value), parts.until > now else { return false }
        return MeshCrypto.same(value, cookie(id: parts.id, token: token, until: parts.until))
    }

    // MARK: The pass to another machine

    /// How long a pass works. A browser's cookie belongs to the machine that set it, so the dashboard keeps a pass
    /// that any member takes in exchange for a cookie of its own: when its machine stops answering, it moves to the
    /// next one with it. Asked for again every hour while the dashboard is open.
    static let passLife = 7 * 86_400.0

    /// A pass for the viewer `id`: its id, when it ends, and a signature of both under its key, which every member
    /// knows. Signed apart from the cookie, so neither can stand in for the other.
    static func pass(id: String, token: String, until: Double) -> String {
        let end = String(Int(until))
        return "\(id).\(end).\(MeshCrypto.sign("viewer-pass\n\(id)\n\(end)", key: token))"
    }

    static func passHolds(_ value: String, token: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard !token.isEmpty, let parts = cookieParts(value), parts.until > now, parts.until <= now + passLife + 60 else { return false }
        return MeshCrypto.same(value, pass(id: parts.id, token: token, until: parts.until))
    }

    /// Where a member's web dashboard answers, the likeliest first: its HTTPS address from `tailscale serve`, then
    /// plain HTTP to each of its addresses. Without "/view/".
    static func dashboards(https: String?, addresses: [String]) -> [String] {
        var list: [String] = []
        if let https, !https.isEmpty { list.append(https) }
        for address in addresses {
            let base = address.hasPrefix("http://") || address.hasPrefix("https://") ? address : "http://" + address
            if !list.contains(base) { list.append(base) }
        }
        return list
    }

    /// The origins of `dashboards` fit for a Content-Security-Policy: scheme, host and port only, and nothing that
    /// could end the directive.
    static func origins(_ dashboards: [String]) -> [String] {
        var list: [String] = []
        for base in dashboards {
            guard let url = URLComponents(string: base), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host, !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-:[]".contains($0)) }) else { continue }
            let origin = "\(scheme)://\(host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host)" + (url.port.map { ":\($0)" } ?? "")
            if !list.contains(origin) { list.append(origin) }
        }
        return list
    }

    /// Our cookie's value among the ones a browser sent (`Cookie: a=1; tm_viewer=…`).
    static func cookieValue(_ header: String?) -> String? {
        guard let header else { return nil }
        for item in header.split(separator: ";") {
            let pair = item.trimmingCharacters(in: .whitespaces)
            if pair.hasPrefix(cookieName + "=") { return String(pair.dropFirst(cookieName.count + 1)) }
        }
        return nil
    }

    /// The Set-Cookie header that gives a browser its cookie (or, with an empty value, takes it away).
    static func setCookie(_ value: String, until: Double, now: Double = Date().timeIntervalSince1970, secure: Bool = false) -> String {
        let age = value.isEmpty ? 0 : max(0, Int(until - now))
        return "\(cookieName)=\(value); Path=/; Max-Age=\(age); HttpOnly; SameSite=Strict" + (secure ? "; Secure" : "")
    }

    // MARK: The pairing link

    /// The address a phone opens to pair: the machine's Tailscale name when it has one, else its Tailscale
    /// address, else its first address on the local network.
    static func pairingHost(tailscaleName: String?, tailscaleAddress: String?, addresses: [String]) -> String? {
        if let name = tailscaleName, !name.isEmpty { return name }
        if let address = tailscaleAddress, !address.isEmpty { return address }
        return addresses.first.map { String($0.split(separator: ":").first ?? Substring($0)) }
    }

    /// The link a phone opens to pair: the HTTPS address `tailscale serve` gives this service when it has one, which a
    /// home-screen web app on an iPhone needs to keep its offline copy, else plain HTTP to the host and port.
    static func pairingLink(host: String, port: Int, code: String, https: String? = nil) -> String {
        if let https { return "\(https)/view/#pair=\(code)" }
        return "http://\(host):\(port)/view/#pair=\(code)"
    }

    /// The cookie gets `Secure` when the browser reached the service over HTTPS through a proxy on this machine
    /// (`tailscale serve`), which says so in X-Forwarded-Proto.
    static func overHTTPS(_ headers: [String: String]) -> Bool {
        headers["x-forwarded-proto"]?.lowercased() == "https"
    }
}

/// This machine's Tailscale name and address, read from the Tailscale client on it (`tailscale status --json`),
/// which answers from what it already knows and sends nothing. Nil when Tailscale isn't installed or isn't up.
enum TailscaleSelf {
    struct Info: Equatable, Sendable {
        /// The MagicDNS name without its final dot, such as "studio.tail1234.ts.net".
        var name: String?
        /// Its IPv4 address on the tailnet (100.x.y.z).
        var address: String?
        /// What `tailscale serve` puts on HTTPS, by the port on this machine it passes requests to: such as
        /// 7733 → "https://studio.tail1234.ts.net".
        var served: [Int: String] = [:]
    }

    static let places = ["/usr/bin/tailscale", "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
                         "/run/current-system/sw/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"]

    private final class Kept: @unchecked Sendable {
        let lock = NSLock()
        var info: Info?
        var at: Date?
    }
    private static let kept = Kept()

    /// What `tailscale status --json` says about this machine, read at most once a minute.
    static func current() -> Info? {
        kept.lock.lock()
        if let at = kept.at, Date().timeIntervalSince(at) < 60 {
            defer { kept.lock.unlock() }
            return kept.info
        }
        kept.lock.unlock()
        var info: Info?
        if let tool = places.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
           let output = try? Kapitsa.runSync(tool, ["status", "--json", "--peers=false"], timeout: 3), output.code == 0 {
            info = parse(output.output)
            // What it serves on HTTPS, from its own settings (nothing is sent).
            if info != nil, let serve = try? Kapitsa.runSync(tool, ["serve", "status", "--json"], timeout: 3), serve.code == 0 {
                info?.served = served(serve.output)
            }
        }
        kept.lock.lock()
        kept.info = info
        kept.at = Date()
        kept.lock.unlock()
        return info
    }

    /// What was read last, without asking Tailscale again: for answers that are asked for often.
    static func cached() -> Info? {
        kept.lock.lock()
        defer { kept.lock.unlock() }
        return kept.info
    }

    /// The name and IPv4 address from `tailscale status --json`, when it is up.
    static func parse(_ text: String) -> Info? {
        guard let start = text.firstIndex(of: "{"),
              let object = (try? JSONSerialization.jsonObject(with: Data(text[start...].utf8))) as? [String: Any],
              let me = object["Self"] as? [String: Any] else { return nil }
        if let state = object["BackendState"] as? String, state != "Running" { return nil }
        var name = (me["DNSName"] as? String) ?? ""
        if name.hasSuffix(".") { name.removeLast() }
        let address = ((me["TailscaleIPs"] as? [String]) ?? []).first { !$0.contains(":") }
        guard !name.isEmpty || address != nil else { return nil }
        return Info(name: name.isEmpty ? nil : name, address: address)
    }
}

extension TailscaleSelf {
    /// The HTTPS addresses in `tailscale serve status --json`, by the port on this machine each passes requests to.
    /// Its answer looks like `{"TCP": {"443": {"HTTPS": true}}, "Web": {"studio.tail1234.ts.net:443": {"Handlers":
    /// {"/": {"Proxy": "http://127.0.0.1:7733"}}}}}`. Only a handler for the whole site counts, since the dashboard
    /// asks for /view/, /feed and the rest.
    static func served(_ text: String) -> [Int: String] {
        guard let start = text.firstIndex(of: "{"),
              let object = (try? JSONSerialization.jsonObject(with: Data(text[start...].utf8))) as? [String: Any],
              let web = object["Web"] as? [String: Any] else { return [:] }
        let tcp = object["TCP"] as? [String: Any] ?? [:]
        var found: [Int: String] = [:]
        for (site, value) in web.sorted(by: { $0.key < $1.key }) {
            guard let colon = site.lastIndex(of: ":"), let outer = Int(site[site.index(after: colon)...]),
                  (tcp[String(outer)] as? [String: Any])?["HTTPS"] as? Bool == true,
                  let handlers = (value as? [String: Any])?["Handlers"] as? [String: Any],
                  let proxy = (handlers["/"] as? [String: Any])?["Proxy"] as? String else { continue }
            // "http://127.0.0.1:7733", "http://localhost:7733/" or "127.0.0.1:7733".
            var target = proxy
            if let scheme = target.range(of: "://") { target = String(target[scheme.upperBound...]) }
            if let slash = target.firstIndex(of: "/") { target = String(target[..<slash]) }
            guard let inner = target.split(separator: ":").last.flatMap({ Int($0) }), found[inner] == nil else { continue }
            let host = String(site[..<colon])
            found[inner] = outer == 443 ? "https://\(host)" : "https://\(host):\(outer)"
        }
        return found
    }
}

/// What was wrong with a viewer's request, in words to show.
struct ViewerProblem: Error, Equatable {
    let text: String
}
