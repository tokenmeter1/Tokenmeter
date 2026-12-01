import Foundation
#if canImport(zlib)
import zlib
#elseif canImport(CZlib)
import CZlib
#endif

/// gzip for the local server's answers, with zlib: the system's on a Mac, the source in ThirdParty/CZlib elsewhere.
enum Gzip {
    /// `data` as a gzip file; nil when zlib refuses.
    static func pack(_ data: Data, level: Int32 = 6) -> Data? {
        var stream = z_stream()
        // 15 window bits + 16: a gzip wrapper. 8: the usual memory level.
        guard deflateInit2_(&stream, level, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { deflateEnd(&stream) }
        var packed = Data(count: Int(deflateBound(&stream, uLong(data.count))))
        let capacity = packed.count
        let status: Int32 = data.withUnsafeBytes { source in
            packed.withUnsafeMutableBytes { target in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(source.count)
                stream.next_out = target.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(capacity)
                return deflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { return nil }
        packed.count = Int(stream.total_out)
        return packed
    }

    /// What a gzip file holds, up to `limit` bytes; nil when it isn't one or holds more.
    static func unpack(_ data: Data, limit: Int = 64 << 20) -> Data? {
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let capacity = chunk.count
        let status: Int32 = data.withUnsafeBytes { source in
            stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(source.count)
            while true {
                let (code, got): (Int32, Int) = chunk.withUnsafeMutableBufferPointer { target in
                    stream.next_out = target.baseAddress
                    stream.avail_out = UInt32(capacity)
                    let code = inflate(&stream, Z_NO_FLUSH)
                    return (code, capacity - Int(stream.avail_out))
                }
                out.append(contentsOf: chunk[0..<got])
                if code != Z_OK || out.count > limit { return code }
                if got == 0, stream.avail_in == 0 { return Z_BUF_ERROR }
            }
        }
        return status == Z_STREAM_END && out.count <= limit ? out : nil
    }
}

/// What the local server does to an answer on its way out, whatever route made it: says "you have it" to a reader
/// whose kept copy is still the one (an `ETag` the route set), and compresses for a reader that takes gzip.
enum AnswerWire {
    /// Below this an answer goes as it is: the gzip wrapper and the work outweigh what is saved.
    static let smallest = 1024

    /// Whether a reader's `Accept-Encoding` takes gzip ("gzip", "gzip, deflate, br", not "gzip;q=0").
    static func takesGzip(_ accept: String?) -> Bool {
        for item in (accept ?? "").lowercased().split(separator: ",") {
            let parts = item.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.first == "gzip" || parts.first == "x-gzip" || parts.first == "*" else { continue }
            let weight = parts.dropFirst().first { $0.hasPrefix("q=") }.flatMap { Double($0.dropFirst(2)) } ?? 1
            if weight > 0 { return true }
        }
        return false
    }

    /// Text compresses; pictures and packages already are.
    static func compresses(_ type: String) -> Bool {
        let type = type.lowercased()
        return type.hasPrefix("text/") || type.hasPrefix("application/json") || type.hasPrefix("application/manifest+json")
            || type.hasPrefix("application/javascript") || type.hasPrefix("image/svg+xml")
    }

    /// Whether the reader's `If-None-Match` names this tag (a list of tags, weak ones too, or "*").
    static func matches(_ header: String?, tag: String) -> Bool {
        guard let header, !tag.isEmpty else { return false }
        return header.split(separator: ",").contains { item in
            let item = item.trimmingCharacters(in: .whitespaces)
            return item == "*" || item == tag || item == "W/" + tag
        }
    }

    /// A tag for an answer that only changes with the version: the version and a short name for its bytes.
    static func tag(_ body: Data) -> String { "\"\(StatusReport.appVersion)-\(StatusEndpoint.feedHash(body))\"" }

    static func finish(_ response: LocalResponse, for request: LocalRequest) -> LocalResponse {
        var response = response
        let reads = ["GET", "HEAD"].contains(request.method.uppercased())
        if reads, response.code == 200, let tag = response.headers["ETag"], matches(request.headers["if-none-match"], tag: tag) {
            response.code = 304
            response.body = Data()
            return response
        }
        guard response.code == 200, response.body.count >= smallest, response.headers["Content-Encoding"] == nil, compresses(response.type) else {
            return response
        }
        // The answer differs by what the reader takes, for anything in between that keeps answers.
        response.headers["Vary"] = "Accept-Encoding"
        guard takesGzip(request.headers["accept-encoding"]), let packed = Gzip.pack(response.body), packed.count < response.body.count else {
            return response
        }
        response.body = packed
        response.headers["Content-Encoding"] = "gzip"
        return response
    }

    /// Whether the connection stays open for the reader's next question: HTTP/1.1 unless it says close.
    static func staysOpen(version: String, connection: String?) -> Bool {
        let wishes = (connection ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if wishes.contains("close") { return false }
        return version.uppercased() == "HTTP/1.1"
    }
}
