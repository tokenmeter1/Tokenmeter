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
        "Content-Security-Policy": "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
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
        endpoint.route("GET", "/view/") { _ in file(WebSources.index, type: "text/html; charset=utf-8") }
        endpoint.route("GET", "/view/style.css") { _ in file(WebSources.style, type: "text/css; charset=utf-8") }
        endpoint.route("GET", "/view/app.js") { _ in file(WebSources.app, type: "text/javascript; charset=utf-8") }
        // The Machine Room's painters, the same files the KDE app draws with.
        endpoint.route("GET", "/view/campus.js") { _ in file(WebSources.campus, type: "text/javascript; charset=utf-8") }
        endpoint.route("GET", "/view/inside.js") { _ in file(WebSources.inside, type: "text/javascript; charset=utf-8") }
    }

    static func file(_ text: String, type: String) -> LocalResponse {
        var response = LocalResponse(code: 200, type: type, body: Data(text.utf8))
        response.headers.merge(headers) { _, new in new }
        return response
    }
}
#endif
