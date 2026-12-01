#if os(Linux)
import Foundation
import FoundationNetworking
import Glibc

/// The service's HTTP requests on Linux, made with libcurl itself rather than through URLSession.
///
/// URLSession on Linux (swift-corelibs-foundation, over libcurl's multi interface) keeps waking while it waits for an
/// answer: a request a server takes one second to answer costs about 60 000 thread wake-ups, an HTTPS request to
/// GitHub 10 000 to 30 000. The service asks servers every few seconds, and the daily update check alone took an idle
/// service from 35 to over 300 wake-ups a second for the minute it fell in (Linux/tests/idle-budget.sh on GitHub's
/// machines, which can reach the internet). The same request made with `curl_easy_perform` on a thread of its own
/// sleeps in the kernel until the answer comes: one wake-up.
///
/// libcurl is opened at run time: URLSession needs the same library (libcurl.so.4), so it is there wherever the
/// service runs, and building needs no curl headers. Where it can't be opened, `HTTPFetch` stays on URLSession.
///
/// What URLSession did and the callers count on is kept: redirects followed, compressed answers unpacked, the proxy
/// from https_proxy/http_proxy/no_proxy, the request's own timeout, and an HTTPURLResponse with the status and headers.
enum CurlFetch {
    /// Nil where libcurl can't be opened.
    private static let curl: Calls? = Calls.open()

    static var available: Bool { curl != nil }

    static func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let curl else { throw URLError(.unsupportedURL) }
        return try await withCheckedThrowingContinuation { continuation in
            // A thread of its own: the call blocks until the answer is in, which must not hold up Swift's or
            // Dispatch's shared threads.
            let thread = Thread { continuation.resume(with: Result(catching: { try perform(request, curl) })) }
            thread.stackSize = 1 << 20
            thread.start()
        }
    }

    // MARK: One request

    /// What the callbacks fill in while the request runs.
    private final class Answer {
        var body = Data()
        var status = 0
        var headers: [String: String] = [:]
    }

    private static func perform(_ request: URLRequest, _ curl: Calls) throws -> (Data, URLResponse) {
        guard let url = request.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw URLError(.unsupportedURL)
        }
        guard let handle = curl.easyInit() else { throw URLError(.unknown) }
        defer { curl.easyCleanup(handle) }
        let answer = Answer()
        let box = Unmanaged.passRetained(answer)
        defer { box.release() }
        // Strings handed to curl must outlive the request: curl keeps the pointers (it copies only some options).
        var kept: [UnsafeMutablePointer<CChar>] = []
        defer { kept.forEach { free($0) } }
        func text(_ option: Int32, _ value: String) {
            let copy = strdup(value)!
            kept.append(copy)
            _ = curl.setPointer(handle, option, UnsafeRawPointer(copy))
        }

        text(Option.url, url.absoluteString)
        _ = curl.setLong(handle, Option.noSignal, 1)
        _ = curl.setLong(handle, Option.followLocation, 1)
        _ = curl.setLong(handle, Option.maxRedirects, 10)
        // Gzip and deflate answers are unpacked, as URLSession does.
        text(Option.acceptEncoding, "")
        let timeout = request.timeoutInterval > 0 ? request.timeoutInterval : 60
        _ = curl.setLong(handle, Option.timeoutMilliseconds, Int(timeout * 1000))

        let method = (request.httpMethod ?? "GET").uppercased()
        let body = request.httpBody
        switch method {
        case "GET": break
        case "HEAD": _ = curl.setLong(handle, Option.noBody, 1)
        case "POST" where body != nil: break
        default: text(Option.customRequest, method)
        }
        if let body {
            // curl copies the body (COPYPOSTFIELDS), so it needn't outlive this call; its size is set first.
            _ = curl.setOffset(handle, Option.postFieldSizeLarge, Int64(body.count))
            body.withUnsafeBytes { bytes in
                let empty: UInt8 = 0
                withUnsafePointer(to: empty) { nothing in
                    _ = curl.setPointer(handle, Option.copyPostFields, bytes.baseAddress ?? UnsafeRawPointer(nothing))
                }
            }
        } else if method == "POST" {
            _ = curl.setOffset(handle, Option.postFieldSizeLarge, 0)
            text(Option.copyPostFields, "")
        }

        var list: OpaquePointer?
        defer { if let list { curl.slistFreeAll(list) } }
        let headers = request.allHTTPHeaderFields ?? [:]
        var lines = headers.map { "\($0.key): \($0.value)" }
        if !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) { lines.append("User-Agent: Tokenmeter/\(StatusReport.appVersion)") }
        // No "Expect: 100-continue" wait before a larger body: the servers asked here answer at once.
        if !headers.keys.contains(where: { $0.lowercased() == "expect" }) { lines.append("Expect:") }
        for line in lines { list = line.withCString { curl.slistAppend(list, $0) } ?? list }
        if let list { _ = curl.setPointer(handle, Option.httpHeader, UnsafeRawPointer(list)) }

        let opaque = UnsafeRawPointer(box.toOpaque())
        _ = curl.setPointer(handle, Option.writeFunction, unsafeBitCast(writeBody, to: UnsafeRawPointer.self))
        _ = curl.setPointer(handle, Option.writeData, opaque)
        _ = curl.setPointer(handle, Option.headerFunction, unsafeBitCast(writeHeader, to: UnsafeRawPointer.self))
        _ = curl.setPointer(handle, Option.headerData, opaque)

        let code = curl.easyPerform(handle)
        guard code == 0 else { throw URLError(Self.error(code), userInfo: [NSURLErrorFailingURLErrorKey: url]) }
        var status = 0
        _ = curl.getInfo(handle, Info.responseCode, &status)
        var final: UnsafePointer<CChar>?
        _ = curl.getInfo(handle, Info.effectiveURL, &final)
        let answeredURL = final.flatMap { URL(string: String(cString: $0)) } ?? url
        guard let response = HTTPURLResponse(url: answeredURL, statusCode: status, httpVersion: "HTTP/1.1", headerFields: answer.headers) else {
            throw URLError(.badServerResponse)
        }
        return (answer.body, response)
    }

    private static let writeBody: @convention(c) (UnsafeMutablePointer<CChar>?, Int, Int, UnsafeMutableRawPointer?) -> Int = { bytes, size, count, user in
        guard let bytes, let user else { return 0 }
        let answer = Unmanaged<Answer>.fromOpaque(user).takeUnretainedValue()
        answer.body.append(UnsafeRawPointer(bytes).assumingMemoryBound(to: UInt8.self), count: size * count)
        return size * count
    }

    /// Called once per header line, the status lines included. A redirect or a "100 Continue" starts a new set.
    private static let writeHeader: @convention(c) (UnsafeMutablePointer<CChar>?, Int, Int, UnsafeMutableRawPointer?) -> Int = { bytes, size, count, user in
        guard let bytes, let user else { return 0 }
        let answer = Unmanaged<Answer>.fromOpaque(user).takeUnretainedValue()
        let line = String(decoding: UnsafeRawBufferPointer(start: bytes, count: size * count), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("HTTP/") {
            answer.headers = [:]
        } else if let colon = line.firstIndex(of: ":") {
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if let earlier = answer.headers[name] { answer.headers[name] = earlier + ", " + value } else { answer.headers[name] = value }
        }
        return size * count
    }

    /// The URLError closest to curl's code, for callers that tell a timeout from a refusal.
    private static func error(_ code: Int32) -> URLError.Code {
        switch code {
        case 1, 3: return .unsupportedURL
        case 5, 6: return .cannotFindHost
        case 7: return .cannotConnectToHost
        case 28: return .timedOut
        case 35, 58, 59, 60, 83, 90, 91: return .secureConnectionFailed
        case 47: return .httpTooManyRedirects
        case 52: return .zeroByteResource
        case 55, 56: return .networkConnectionLost
        default: return .unknown
        }
    }

    // MARK: libcurl

    /// curl's option numbers (curl.h: CURLOPTTYPE_LONG 0, OBJECTPOINT 10000, FUNCTIONPOINT 20000, OFF_T 30000).
    private enum Option {
        static let writeData: Int32 = 10001, url: Int32 = 10002, postFieldSizeLarge: Int32 = 30120
        static let headerData: Int32 = 10029, customRequest: Int32 = 10036, httpHeader: Int32 = 10023
        static let acceptEncoding: Int32 = 10102, copyPostFields: Int32 = 10165
        static let writeFunction: Int32 = 20011, headerFunction: Int32 = 20079
        static let noBody: Int32 = 44, followLocation: Int32 = 52, maxRedirects: Int32 = 68, noSignal: Int32 = 99
        static let timeoutMilliseconds: Int32 = 155
    }

    /// curl's info numbers (CURLINFO_STRING 0x100000, CURLINFO_LONG 0x200000).
    private enum Info {
        static let effectiveURL: Int32 = 0x100001, responseCode: Int32 = 0x200002
    }

    /// The few libcurl functions used, looked up once. `curl_easy_setopt` and `curl_easy_getinfo` take their last
    /// argument as C varargs; called with one argument of the type the option names, as here, they read it from the
    /// same register an ordinary argument goes in, on x86-64 and on ARM64 Linux alike.
    private struct Calls {
        typealias Initialise = @convention(c) (Int) -> Int32
        typealias EasyInit = @convention(c) () -> OpaquePointer?
        typealias SetPointer = @convention(c) (OpaquePointer?, Int32, UnsafeRawPointer?) -> Int32
        typealias SetLong = @convention(c) (OpaquePointer?, Int32, Int) -> Int32
        typealias SetOffset = @convention(c) (OpaquePointer?, Int32, Int64) -> Int32
        typealias Perform = @convention(c) (OpaquePointer?) -> Int32
        typealias Cleanup = @convention(c) (OpaquePointer?) -> Void
        typealias GetInfo = @convention(c) (OpaquePointer?, Int32, UnsafeMutableRawPointer?) -> Int32
        typealias SlistAppend = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?) -> OpaquePointer?
        typealias SlistFreeAll = @convention(c) (OpaquePointer?) -> Void

        let easyInit: EasyInit
        let setPointer: SetPointer
        let setLong: SetLong
        let setOffset: SetOffset
        let easyPerform: Perform
        let easyCleanup: Cleanup
        let getInfoRaw: GetInfo
        let slistAppend: SlistAppend
        let slistFreeAll: SlistFreeAll

        func getInfo<T>(_ handle: OpaquePointer?, _ info: Int32, _ value: inout T) -> Int32 {
            withUnsafeMutablePointer(to: &value) { getInfoRaw(handle, info, UnsafeMutableRawPointer($0)) }
        }

        static func open() -> Calls? {
            // Tests and a machine where this misbehaves can keep URLSession: TOKENMETER_URLSESSION=1.
            if ProcessInfo.processInfo.environment["TOKENMETER_URLSESSION"] == "1" { return nil }
            let names: [String] = ["libcurl.so.4", "libcurl-gnutls.so.4", "libcurl.so"]
            guard let library = names.lazy.compactMap({ (name: String) in dlopen(name, RTLD_NOW) }).first else { return nil }
            func find<T>(_ name: String, _ type: T.Type) -> T? {
                guard let symbol = dlsym(library, name) else { return nil }
                return unsafeBitCast(symbol, to: type)
            }
            guard let initialise = find("curl_global_init", Initialise.self),
                  let easyInit = find("curl_easy_init", EasyInit.self),
                  let setPointer = find("curl_easy_setopt", SetPointer.self),
                  let setLong = find("curl_easy_setopt", SetLong.self),
                  let setOffset = find("curl_easy_setopt", SetOffset.self),
                  let perform = find("curl_easy_perform", Perform.self),
                  let cleanup = find("curl_easy_cleanup", Cleanup.self),
                  let getInfo = find("curl_easy_getinfo", GetInfo.self),
                  let append = find("curl_slist_append", SlistAppend.self),
                  let freeAll = find("curl_slist_free_all", SlistFreeAll.self) else { return nil }
            // CURL_GLOBAL_ALL, once, before any handle (curl_easy_init would do it unguarded on first use).
            guard initialise(3) == 0 else { return nil }
            return Calls(easyInit: easyInit, setPointer: setPointer, setLong: setLong, setOffset: setOffset, easyPerform: perform,
                         easyCleanup: cleanup, getInfoRaw: getInfo, slistAppend: append, slistFreeAll: freeAll)
        }
    }
}
#endif
