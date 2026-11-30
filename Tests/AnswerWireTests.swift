import Foundation

/// The local server's answers on their way out: compressed for readers that take it, "you have it" for a kept
/// file, and whether the connection stays open. The service's own, so checked where the service's files are built.
#if os(Linux)
extension Tests {
    static func answerWire() {
        // gzip there and back.
        let text = Data(String(repeating: "{\"server\":\"localhost:8080\",\"tokens\":41235,\"model\":\"qwen3-coder-30b\"},", count: 400).utf8)
        let packed = Gzip.pack(text)
        expect((packed?.count ?? .max) < text.count / 10, "a list of alike rows packs to under a tenth: \(packed?.count ?? -1) of \(text.count)")
        equal(packed?.prefix(2).map { $0 }, [0x1f, 0x8b], "what comes out is a gzip file")
        equal(packed.flatMap { Gzip.unpack($0) }, text, "and unpacks to what went in")
        equal(Gzip.pack(Data()).flatMap { Gzip.unpack($0) }, Data(), "nothing packs and unpacks to nothing")
        expect(Gzip.unpack(Data("not gzip at all".utf8)) == nil, "what isn't gzip is refused")
        expect(packed.flatMap { Gzip.unpack($0, limit: 1000) } == nil, "and so is one that holds more than the limit")

        // Who takes gzip.
        expect(AnswerWire.takesGzip("gzip, deflate, br") && AnswerWire.takesGzip("deflate,GZIP;q=0.5") && AnswerWire.takesGzip("*"), "readers that take gzip")
        expect(!AnswerWire.takesGzip(nil) && !AnswerWire.takesGzip("identity") && !AnswerWire.takesGzip("gzip;q=0, deflate"), "and readers that don't")

        func asked(_ headers: [String: String], method: String = "GET") -> LocalRequest {
            LocalRequest(method: method, path: "/xray", query: "", headers: headers, body: Data())
        }
        let answer = LocalResponse(body: text)
        let sent = AnswerWire.finish(answer, for: asked(["accept-encoding": "gzip, deflate"]))
        equal(sent.headers["Content-Encoding"], "gzip", "an answer of JSON is compressed for a reader that takes gzip")
        equal(Gzip.unpack(sent.body), text, "and holds what the route answered")
        equal(sent.headers["Vary"], "Accept-Encoding", "it says the answer depends on what the reader takes")
        let plain = AnswerWire.finish(answer, for: asked([:]))
        expect(plain.headers["Content-Encoding"] == nil && plain.body == text, "a reader that doesn't say gets it as it is")
        let small = AnswerWire.finish(LocalResponse(body: Data("{\"ok\":true}".utf8)), for: asked(["accept-encoding": "gzip"]))
        expect(small.headers["Content-Encoding"] == nil, "a small answer isn't worth compressing")
        let picture = AnswerWire.finish(LocalResponse(type: "image/png", body: text), for: asked(["accept-encoding": "gzip"]))
        expect(picture.headers["Content-Encoding"] == nil, "a picture is already compressed")
        let package = AnswerWire.finish(LocalResponse(type: "application/gzip", body: text), for: asked(["accept-encoding": "gzip"]))
        expect(package.body == text, "and so is a package")
        let failed = AnswerWire.finish(LocalResponse(code: 404, type: "text/plain; charset=utf-8", body: text), for: asked(["accept-encoding": "gzip"]))
        expect(failed.headers["Content-Encoding"] == nil, "only an answer that worked is compressed")

        // A file the browser keeps.
        let file = WebRoutes.file(String(decoding: text, as: UTF8.self), type: "text/javascript; charset=utf-8")
        let tag = file.headers["ETag"] ?? ""
        expect(tag.hasPrefix("\"\(StatusReport.appVersion)-") && tag.hasSuffix("\""), "the dashboard's files carry a tag with the version: \(tag)")
        expect(file.head.contains("Cache-Control: no-cache\r\n"), "and may be kept, asking whether they are still the ones")
        expect(LocalResponse(body: text).head.contains("Cache-Control: no-store\r\n"), "figures are never kept")
        let again = AnswerWire.finish(file, for: asked(["if-none-match": tag, "accept-encoding": "gzip"]))
        equal(again.code, 304, "a reader that has the file is told so")
        expect(again.body.isEmpty && again.headers["ETag"] == tag, "in an answer with no body, and the tag again")
        expect(again.head(open: true).hasPrefix("HTTP/1.1 304 Not Modified\r\n"), "which says Not Modified")
        equal(AnswerWire.finish(file, for: asked(["if-none-match": "\"0.0.1-abc\""])).code, 200, "a reader with another version's file gets this one")
        equal(AnswerWire.finish(file, for: asked(["if-none-match": "W/" + tag + ", \"other\""])).code, 304, "a list of tags, a weak one too, is understood")
        equal(AnswerWire.finish(file, for: asked(["if-none-match": tag], method: "POST")).code, 200, "only a read is answered that way")
        expect(WebRoutes.file(Data("other".utf8), type: "text/css").headers["ETag"] != tag, "another file has another tag")

        // Whether the connection stays open.
        expect(AnswerWire.staysOpen(version: "HTTP/1.1", connection: nil) && AnswerWire.staysOpen(version: "HTTP/1.1", connection: "keep-alive"),
               "HTTP/1.1 keeps its connection")
        expect(!AnswerWire.staysOpen(version: "HTTP/1.1", connection: "Close") && !AnswerWire.staysOpen(version: "HTTP/1.1", connection: "TE, close"),
               "unless the reader says close")
        expect(!AnswerWire.staysOpen(version: "HTTP/1.0", connection: nil) && !AnswerWire.staysOpen(version: "HTTP/1.0", connection: "keep-alive"),
               "and HTTP/1.0 never does")
        expect(answer.head(open: true).hasSuffix("Connection: keep-alive\r\n\r\n") && answer.head.hasSuffix("Connection: close\r\n\r\n"),
               "the answer says which")
        expect(StatusEndpoint.feedKeep("/server?id=here&span=minutes") == 0 && StatusEndpoint.feedKeep("/room/campus") == 0,
               "the server page and the campus are answered anew at every sample of the feed")
    }
}
#endif
