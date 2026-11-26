#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The viewers' side of the service's local server (see App/MeshViewers.swift).
///
/// - `POST /viewer/pair`: a phone, tablet or browser pairs with the code this machine shows. Answered to any machine.
/// - `POST /viewer/session`: a paired app, signing as its viewer, gets a cookie for its web view.
/// - `POST /viewer/signout`: takes a browser's cookie away.
/// - `GET /viewer`: the viewer asking, and the mesh's machines with their addresses. Viewers and this machine.
/// - `GET /viewer/pass`: a pass the web dashboard keeps, for a viewer only (`ViewerLogic.pass`).
/// - `POST /viewer/pass`: another member's dashboard trades that pass for a cookie of this machine's, so a browser
///   whose machine stopped answering carries on with the next one. Answered to any machine; the pass is checked.
///
/// "Add a Viewer", the code and removing a viewer go through `POST /mesh` (`viewerCode`, `cancelViewerCode`,
/// `removeViewer`), from this machine only.
enum ViewerRoutes {
    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        let mesh = MeshStore.shared

        endpoint.route("POST", "/viewer/pair") { request in
            let fields = request.fields
            guard let code = fields["code"] as? String else { return .text("Send JSON with code (the six digits shown) and name.\n", code: 400) }
            switch mesh.pair(code: code, name: fields["name"] as? String ?? "") {
            case .failure(let problem):
                return .text(problem.text + "\n", code: 403)
            case .success(let viewer):
                let until = Date().timeIntervalSince1970 + ViewerLogic.cookieLife
                // A browser gets the cookie only; an app keeps the key and signs with it.
                let browser = fields["browser"] as? Bool ?? false
                var response = TokenmeterService.json(Paired(id: viewer.id, token: browser ? nil : viewer.token, name: viewer.name,
                                                             machine: StatusReport.machineName, machineID: mesh.state.machineID,
                                                             members: Self.members(), cookieUntil: until))
                response.headers["Set-Cookie"] = ViewerLogic.setCookie(ViewerLogic.cookie(id: viewer.id, token: viewer.token, until: until), until: until,
                                                                        secure: ViewerLogic.overHTTPS(request.headers))
                return response
            }
        }
        endpoint.route("POST", "/viewer/session") { request in
            guard request.headers[ViewerLogic.viewerHeader] != nil, let viewer = mesh.viewer(for: request) else {
                return .text("Sign this as a paired viewer.\n", code: 403)
            }
            let until = Date().timeIntervalSince1970 + ViewerLogic.cookieLife
            var response = TokenmeterService.json(["until": until])
            response.headers["Set-Cookie"] = ViewerLogic.setCookie(ViewerLogic.cookie(id: viewer.id, token: viewer.token, until: until), until: until,
                                                                        secure: ViewerLogic.overHTTPS(request.headers))
            return response
        }
        endpoint.route("POST", "/viewer/signout") { request in
            var response = LocalResponse(code: 204)
            response.headers["Set-Cookie"] = ViewerLogic.setCookie("", until: 0, secure: ViewerLogic.overHTTPS(request.headers))
            return response
        }
        endpoint.route("GET", "/viewer/pass") { request in
            guard request.headers[LocalServer.peerHeader] == "viewer", let id = request.headers[ViewerLogic.viewerIDHeader],
                  let viewer = mesh.viewers.first(where: { $0.id == id && !$0.removed }) else {
                return .text("Viewers of this mesh only.\n", code: 403)
            }
            let until = Date().timeIntervalSince1970 + ViewerLogic.passLife
            return TokenmeterService.json(Pass(pass: ViewerLogic.pass(id: viewer.id, token: viewer.token, until: until), until: until))
        }
        endpoint.route("POST", "/viewer/pass") { request in
            guard let pass = request.fields["pass"] as? String, let parts = ViewerLogic.cookieParts(pass),
                  let viewer = mesh.viewers.first(where: { $0.id == parts.id && !$0.removed }),
                  ViewerLogic.passHolds(pass, token: viewer.token) else {
                return .text("That pass doesn't work (any more). Pair again with a code from a Mesh page.\n", code: 403)
            }
            let until = Date().timeIntervalSince1970 + ViewerLogic.cookieLife
            var response = TokenmeterService.json(["until": until])
            response.headers["Set-Cookie"] = ViewerLogic.setCookie(ViewerLogic.cookie(id: viewer.id, token: viewer.token, until: until), until: until,
                                                                    secure: ViewerLogic.overHTTPS(request.headers))
            return response
        }
        endpoint.route("GET", "/viewer") { request in
            let local = request.headers[LocalServer.peerHeader] == "local"
            let id = request.headers[ViewerLogic.viewerIDHeader]
            guard local || id != nil else { return .text("Viewers of this mesh only.\n", code: 403) }
            let viewer = id.flatMap { id in mesh.viewers.first { $0.id == id } }
            return TokenmeterService.json(Who(id: viewer?.id, name: viewer?.name, pairedOn: viewer?.pairedOn,
                                              machine: StatusReport.machineName, machineID: mesh.state.machineID, members: Self.members()))
        }
    }

    /// One decision about viewers from the window or the command, or nil when `fields` holds none.
    /// Returns what was wrong, or "" when it was done.
    @MainActor static func act(_ fields: [String: Any]) -> String? {
        let mesh = MeshStore.shared
        if fields["viewerCode"] as? Bool == true {
            // Read once now, so the link names the machine by its Tailscale name when it has one.
            _ = TailscaleSelf.current()
            _ = mesh.newPairingCode()
            return ""
        }
        if fields["cancelViewerCode"] as? Bool == true {
            mesh.cancelPairing()
            return ""
        }
        if let name = (fields["removeViewer"] as? String)?.trimmingCharacters(in: .whitespaces) {
            switch MeshRoutes.pick(name, from: mesh.viewers.map { ($0.id, $0.name) }, what: "viewer") {
            case .success(let id): return mesh.removeViewer(id) ? "" : "That viewer is gone already."
            case .failure(let problem): return problem.text
            }
        }
        return nil
    }

    /// The mesh's machines as a viewer needs them: where to reach each.
    @MainActor static func members() -> [Member] {
        let mesh = MeshStore.shared
        let own = ownAddresses()
        let https = TailscaleSelf.cached()?.served[TokenmeterService.statusPort]
        var list = [Member(id: mesh.state.machineID, name: StatusReport.machineName, addresses: own, me: true,
                           dashboards: ViewerLogic.dashboards(https: https, addresses: own))]
        for member in mesh.others.sorted(by: { $0.name.lowercased() < $1.name.lowercased() }) {
            var addresses = member.addresses
            if let key = mesh.state.keys[member.id], !addresses.contains(where: { MeshLogic.same($0, key) }) { addresses.insert(key, at: 0) }
            list.append(Member(id: member.id, name: member.name, addresses: addresses, me: false,
                               dashboards: ViewerLogic.dashboards(https: member.dashboard, addresses: addresses)))
        }
        return list
    }

    /// This machine's addresses, its Tailscale name and address first.
    @MainActor static func ownAddresses() -> [String] {
        let port = TokenmeterService.statusPort
        var list: [String] = []
        if let tailscale = TailscaleSelf.cached() {
            if let name = tailscale.name { list.append("\(name):\(port)") }
            if let address = tailscale.address { list.append("\(address):\(port)") }
        }
        for address in MeshStore.shared.me.addresses where !list.contains(address) { list.append(address) }
        return list
    }

    struct Member: Encodable {
        let id: String
        let name: String
        let addresses: [String]
        let me: Bool
        /// Where its web dashboard answers, the likeliest first (`ViewerLogic.dashboards`), without "/view/".
        let dashboards: [String]
    }

    struct Pass: Encodable {
        let pass: String
        let until: Double
    }

    struct Paired: Encodable {
        let id: String
        /// The viewer's key, for an app to sign with; left out for a browser.
        let token: String?
        let name: String
        let machine: String
        let machineID: String
        let members: [Member]
        let cookieUntil: Double
    }

    struct Who: Encodable {
        let id: String?
        let name: String?
        let pairedOn: String?
        let machine: String
        let machineID: String
        let members: [Member]
    }
}
#endif
