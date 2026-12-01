#if os(Linux) || TOKENMETER_SERVICE
import Foundation

/// The web dashboard: a read-only look at the mesh from a phone, tablet or any browser, at `/view/`.
///
/// The files are under web/ and embedded by scripts/embed-web.sh (`WebSources`). Anyone who can reach the status
/// port gets them, since they hold no figures; the pages they read ask as a paired viewer (App/MeshViewers.swift),
/// and a browser that isn't paired yet is shown the sign-in form, which pairs with the code from the Mesh page.
enum WebRoutes {
    /// Headers every file is sent with: only this service's own files run, no page may frame the dashboard, and
    /// nothing is guessed from the content.
    static let headers = [
        "Content-Security-Policy": policy(connect: []),
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "no-referrer",
    ]

    @MainActor static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/view") { _ in
            var response = LocalResponse(code: 302, type: "text/plain; charset=utf-8", body: Data("See /view/.\n".utf8))
            response.headers["Location"] = "/view/"
            return response
        }
        endpoint.route("GET", "/view/") { _ in
            // The page may also ask the other members' dashboards whether they answer, to move to one when this
            // machine stops answering (web/app.js, `moving`); nothing else beyond this service.
            var response = file(WebSources.index, type: "text/html; charset=utf-8")
            let others = ViewerRoutes.members().filter { !$0.me }.flatMap(\.dashboards)
            response.headers["Content-Security-Policy"] = policy(connect: ViewerLogic.origins(others))
            return response
        }
        endpoint.route("GET", "/view/style.css") { _ in file(WebSources.style, type: "text/css; charset=utf-8") }
        endpoint.route("GET", "/view/app.js") { _ in file(WebSources.app, type: "text/javascript; charset=utf-8") }
        // The Machine Room's painters, the same files the KDE app draws with.
        // The token waterfall's lanes, the same file the KDE app works them out with.
        endpoint.route("GET", "/view/live.js") { _ in file(WebSources.live, type: "text/javascript; charset=utf-8") }
        endpoint.route("GET", "/view/campus.js") { _ in file(WebSources.campus, type: "text/javascript; charset=utf-8") }
        endpoint.route("GET", "/view/inside.js") { _ in file(WebSources.inside, type: "text/javascript; charset=utf-8") }
        endpoint.route("GET", "/view/figure.js") { _ in file(WebSources.figure, type: "text/javascript; charset=utf-8") }
        endpoint.route("GET", "/view/share.js") { _ in file(WebSources.share, type: "text/javascript; charset=utf-8") }
        endpoint.route("GET", "/view/loop.js") { _ in file(WebSources.loop, type: "text/javascript; charset=utf-8") }
        // What makes it an app on a phone's home screen: the manifest, the icons and the service worker that keeps
        // the dashboard's files for when the mesh can't be reached (web/sw.js).
        endpoint.route("GET", "/view/manifest.webmanifest") { _ in file(WebSources.manifest, type: "application/manifest+json") }
        endpoint.route("GET", "/view/sw.js") { _ in file(WebSources.serviceWorker, type: "text/javascript; charset=utf-8") }
        for (size, icon) in Self.icons {
            endpoint.route("GET", "/view/icons/icon-\(size).png") { _ in file(icon, type: "image/png") }
        }
    }

    /// The policy, with the other places the page may ask (`connect-src`) besides this service.
    static func policy(connect: [String]) -> String {
        "default-src 'self'; " + (connect.isEmpty ? "" : "connect-src 'self' \(connect.joined(separator: " ")); ")
            + "style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
    }

    /// The home-screen icons by their size in pixels.
    static let icons = [(180, WebSources.icon180), (192, WebSources.icon192), (512, WebSources.icon512)]

    static func file(_ text: String, type: String) -> LocalResponse {
        file(Data(text.utf8), type: type)
    }

    static func file(_ data: Data, type: String) -> LocalResponse {
        var response = LocalResponse(code: 200, type: type, body: data)
        response.headers.merge(headers) { _, new in new }
        // The browser keeps the file and asks whether it is still the one: an answer of a line, until the
        // version changes (`AnswerWire.finish`).
        response.headers["ETag"] = AnswerWire.tag(data)
        response.cache = "no-cache"
        return response
    }
}
#endif
