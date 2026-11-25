import Foundation
#if canImport(SwiftUI) && !TOKENMETER_SERVICE
import SwiftUI
#endif

/// One event a coding agent (oh-my-pi, or any agent that writes the same lines) reported about a model request
/// it made: that it started, or that the reply finished with these tokens and timings. The agent knows what no
/// server tells: who asked, for which project, and how long the first token took to arrive. The line format is
/// in agents/README.md.
struct AgentReport: Identifiable, Equatable, Codable {
    /// `start` and `reply` are about one model request (format 1). Format 2 adds what the agent did around its
    /// requests: a task (your prompt to its final answer) starting and ending, a tool running, a retry, and the
    /// context being compacted. Those carry no server or model.
    enum Event: String, Codable {
        case start, reply
        case taskStart = "task_start", taskEnd = "task_end", toolStart = "tool_start", toolEnd = "tool_end", retry, compaction
        /// A tool call the MCP Proxy or `tokenmeter mcp-wrap` saw whole: filed at its end, with `durationMs`.
        case toolCall = "tool_call"
        /// Tokenmeter's setup script installed the agent's reporter on another machine (a container, a VM or
        /// another computer) named by `machine`.
        case hello
        /// The MCP servers the agent is set up with (`servers`: each one's name and its host and port, or the
        /// program it starts), so a tool call can be given its server and its machine. See `MCPTools`.
        case mcpServers = "mcp_servers"

        /// Whether it is about one model request, which names its server and model.
        var isRequest: Bool { self == .start || self == .reply }
    }

    /// Given by the store, in the order reports arrive.
    var id = 0
    let event: Event
    /// The agent's name, such as "oh-my-pi"; the client its tokens are counted under.
    let agent: String
    var session = ""
    /// The folder the agent works in.
    var project = ""
    /// When the request started (`start`) or the reply finished (`reply`).
    let time: Date
    /// The server the request went to, from the agent's base URL.
    let host: String
    let port: Int
    var provider = ""
    let model: String
    /// Every prompt token, cached ones included; then how many of them were cached, and the tokens written.
    var prompt = 0
    var cached = 0
    var output = 0
    /// The whole request, and the wait for the first token, in milliseconds.
    var durationMs: Double?
    var ttftMs: Double?
    /// The longest quiet stretch between two streamed pieces as the agent saw them, and when it began (ms from the
    /// request's start). Reported by agents that see each piece (pi, oh-my-pi).
    var longestGapMs: Double?
    var gapAtMs: Double?
    var stop = ""
    var error = ""
    /// Format 2: the tool's name and the agent's id for that call, whether it (or a task) went well, which
    /// retry this is, and the context's size before and after a compaction.
    var tool = ""
    var callId = ""
    var ok: Bool?
    var attempt: Int?
    var tokensBefore: Int?
    var tokensAfter: Int?
    /// Set where the agent runs somewhere else: the container's or computer's name, and what kind of place it is
    /// ("docker", "container", "vm" or "computer").
    var machine = ""
    var place = ""
    /// Set on a tool's events that the MCP Proxy ("mcp-proxy") or `tokenmeter mcp-wrap` ("mcp-wrap") saw go by,
    /// rather than the agent's reporter, with the bytes of the call and of its answer.
    var via = ""
    var bytesIn: Int?
    var bytesOut: Int?
    /// A proxy's call: milliseconds to the first byte of the answer and for the answer to come in, and the round
    /// trip to the server's machine then (0 on the same machine). See `WireSplit`.
    var firstMs: Double?
    var backMs: Double?
    var rttMs: Double?
    /// On a task's start, how long your prompt was in characters (the number only, never the text).
    var askChars: Int?
    /// On a reply: of the output, the tokens spent thinking; and prompt tokens written into the provider's cache.
    var reasoning: Int?
    var cacheWritten: Int?
    /// The JSON-RPC id the proxy saw ("n:7"), so two proxies' lines of one call are known as one.
    var rpc = ""
    /// `mcp_servers` only: the agent's MCP servers.
    var servers: [MCPTools.Server] = []
    /// Sent by a subagent the agent started (Claude Code's Task tool, pi's sub agents), not by the agent itself.
    var subagent = false
    /// On a reply: the ids of the tool calls it asked for, the same ids its tools' `callId` carry, so the trace
    /// links a step to its tools without guessing from the times.
    var toolCalls: [String] = []

    /// The server's key in `UsageStore`, such as "localhost:8080".
    var server: String { UsageStore.serverKey(host: host, port: port) }
    var projectName: String { project.isEmpty ? "" : (project as NSString).lastPathComponent }

    /// Output tokens per second once the first token arrived, as the agent saw it.
    var tokensPerSecond: Double? {
        guard output > 0, let durationMs else { return nil }
        let writing = durationMs - (ttftMs ?? 0)
        return writing > 0 ? Double(output) * 1000 / writing : nil
    }

    /// Whether `other` is about the same conversation with the same model on the same server.
    func sameCaller(as other: AgentReport) -> Bool {
        agent == other.agent && session == other.session && model == other.model && port == other.port
            && server == other.server
    }

    /// The host and port a base URL such as "http://127.0.0.1:8080/v1" names.
    static func endpoint(of baseURL: String) -> (host: String, port: Int)? {
        let text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text.contains("://") ? text : "http://" + text),
              let host = parts.host, !host.isEmpty else { return nil }
        return (host, parts.port ?? (parts.scheme?.lowercased() == "https" ? 443 : 80))
    }

    /// Reads one line; nil when it isn't a report this version understands.
    static func parse(_ line: Data, now: Date = Date()) -> AgentReport? {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              (1...2).contains(JSONValue.int(object["v"]) ?? 1),
              let event = (object["event"] as? String).flatMap({ Event(rawValue: $0) }),
              let agent = text(object["agent"]) else { return nil }
        // A request names its server and model; the other events need neither.
        let model = text(object["model"])
        let address = (object["baseUrl"] as? String).flatMap({ endpoint(of: $0) })
        if event.isRequest, model == nil || address == nil { return nil }
        let machine = text(object["machine"]).map { String($0.prefix(80)) } ?? ""
        if event == .hello, machine.isEmpty { return nil }
        // Times are milliseconds since 1970; a missing or future one counts as now.
        let time = JSONValue.double(object["time"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
        var report = AgentReport(event: event, agent: agent, time: min(time, now), host: address?.host ?? "",
                                 port: address?.port ?? 0, model: model ?? "")
        report.session = text(object["session"]) ?? ""
        report.project = text(object["project"]) ?? ""
        report.provider = text(object["provider"]) ?? ""
        report.prompt = max(0, JSONValue.int(object["promptTokens"]) ?? 0)
        report.cached = min(report.prompt, max(0, JSONValue.int(object["cachedTokens"]) ?? 0))
        report.output = max(0, JSONValue.int(object["outputTokens"]) ?? 0)
        report.reasoning = JSONValue.int(object["reasoningTokens"]).flatMap { $0 >= 0 ? min($0, report.output) : nil }
        report.cacheWritten = JSONValue.int(object["cacheWriteTokens"]).flatMap { $0 > 0 ? min($0, report.prompt) : nil }
        report.durationMs = JSONValue.double(object["durationMs"]).flatMap { $0 > 0 ? $0 : nil }
        report.ttftMs = JSONValue.double(object["ttftMs"]).flatMap { $0 > 0 ? $0 : nil }
        report.longestGapMs = JSONValue.double(object["longestGapMs"]).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        report.gapAtMs = JSONValue.double(object["gapAtMs"]).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
        report.stop = text(object["stop"]) ?? ""
        report.error = text(object["error"]) ?? ""
        report.tool = text(object["tool"]).map { String($0.prefix(80)) } ?? ""
        report.callId = text(object["callId"]).map { String($0.prefix(80)) } ?? ""
        report.ok = object["ok"] as? Bool
        report.attempt = JSONValue.int(object["attempt"])
        report.tokensBefore = JSONValue.int(object["tokensBefore"]).flatMap { $0 > 0 ? $0 : nil }
        report.tokensAfter = JSONValue.int(object["tokensAfter"]).flatMap { $0 > 0 ? $0 : nil }
        report.machine = machine
        report.place = text(object["place"]).map { String($0.prefix(20)).lowercased() } ?? ""
        if event == .mcpServers { report.servers = MCPTools.servers(object["servers"]) }
        if let via = text(object["via"]), ["mcp-proxy", "mcp-wrap"].contains(via) {
            report.via = via
            report.bytesIn = JSONValue.int(object["bytesIn"]).flatMap { $0 >= 0 ? $0 : nil }
            report.bytesOut = JSONValue.int(object["bytesOut"]).flatMap { $0 >= 0 ? $0 : nil }
            report.firstMs = JSONValue.double(object["firstMs"]).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
            report.backMs = JSONValue.double(object["backMs"]).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
            report.rttMs = JSONValue.double(object["rttMs"]).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
            report.rpc = text(object["rpc"]).map { String($0.prefix(40)) } ?? ""
        }
        // The agent's own reporter: how big a tool's answer was, and how long your prompt was (numbers only).
        if report.via.isEmpty, event == .toolEnd {
            report.bytesOut = JSONValue.int(object["resultBytes"]).flatMap { $0 >= 0 ? $0 : nil }
        }
        report.subagent = object["subagent"] as? Bool ?? false
        if event == .reply, let ids = object["toolCalls"] as? [Any] {
            report.toolCalls = ids.compactMap { text($0).map { String($0.prefix(80)) } }.prefix(64).map { $0 }
        }
        if event == .taskStart { report.askChars = JSONValue.int(object["askChars"]).flatMap { $0 >= 0 ? $0 : nil } }
        // A whole call is only what a proxy saw.
        if event == .toolCall, report.via.isEmpty { return nil }
        return report
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(300))
    }
}

/// Collects what coding agents report. Agents append lines to a file each in the reports folder, which works
/// whether or not this app is running and needs no port; the same lines can be posted to the local status
/// endpoint when that is on. Replies about a server this app watches are shown on the Monitor page and passed
/// to `RequestLedger`, which names the agent as the client of those tokens.
@MainActor
final class AgentReportStore: ObservableObject {
    static let shared = AgentReportStore()

    /// Where agents write: `~/.tokenmeter/reports/<agent>.jsonl`. A dot folder in the home folder, so an
    /// agent finds it the same way on any system.
    nonisolated static let folder: URL =
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tokenmeter/reports", isDirectory: true)

    /// Finished replies, oldest first, about any server; the Monitor page shows those about watched servers.
    @Published private(set) var replies: [AgentReport] = []
    /// Requests that started and have not finished yet.
    @Published private(set) var waiting: [AgentReport] = []

    /// How far into each file has been read, by file name; saved so a restart doesn't count a reply twice.
    private var offsets: [String: Int]
    private var nextID = 1
    private var task: Task<Void, Never>?

    private static let offsetsKey = "agentReportOffsets"
    /// A request that started this long ago without a reply is taken as abandoned.
    private static let waitLimit: TimeInterval = 600
    /// Replies older than this are shown but not counted: the app was not watching when they happened.
    private static let countLimit: TimeInterval = 120
    private static let shownLimit: TimeInterval = 86_400
    private static let kept = 200

    private init() {
        offsets = (Prefs.defaults.dictionary(forKey: Self.offsetsKey) as? [String: Int]) ?? [:]
    }

    func start() {
        guard task == nil else { return }
        // Read the saved replies now, so the session X-ray has them when first asked.
        _ = AgentHistoryStore.shared
        // An agent's folder may be named by a variable set in the login shell; the kit is put in place for
        // containers and VMs that share Tokenmeter's folder.
        AgentFolders.readLoginShell()
        Task.detached(priority: .utility) { try? AgentKit.write() }
        // The same lines, posted: for agents that can't write a file, or run in a container.
        // Other machines (a VM, another computer) post with the key their setup command carried.
        StatusEndpoint.shared.route("POST", "/v1/agent-reports") { request in
            guard AgentNetwork.allows(request) else { return AgentNetwork.refusal }
            let accepted = AgentReportStore.shared.ingest(request.body)
            return LocalResponse(code: 200, type: "application/json", body: Data("{\"accepted\":\(accepted)}\n".utf8))
        }
        // The setup script and the reporters it installs, for `curl … | python3 - install <agent>` on another machine.
        StatusEndpoint.shared.route("GET", "/agents/setup.py") { request in AgentNetwork.setupScript(for: request) }
        StatusEndpoint.shared.route("GET", "/agents/kit") { request in AgentNetwork.kitFile(for: request) }
        watchSpool()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.readSpool()
                await self.spoolWait()
            }
        }
    }

    // MARK: Waiting for the reports folder to change

    /// The wait between two reads, which a change in the folder cuts short.
    private var spoolSleep: Task<Void, Never>?
    /// Whether the folder changed since the last read began.
    private var spoolChanged = false
    #if os(Linux)
    private var folderWatch: FolderWatch?
    #endif

    /// On Linux the kernel says when a report is written, so the folder needn't be listed every two seconds.
    /// Elsewhere, and where the kernel can't watch the folder, it is listed on a clock as before.
    private func watchSpool() {
        #if os(Linux)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        folderWatch = FolderWatch(Self.folder) { [weak self] in
            Task { @MainActor in
                self?.spoolChanged = true
                self?.spoolSleep?.cancel()
            }
        }
        #endif
    }

    /// Seconds to the next read when nothing says the folder changed: two on a clock alone. With the kernel
    /// watching, two while a request is waiting (its row ages out on this clock), else a slow look in case a
    /// change went untold (a folder on a network drive).
    private var spoolPause: UInt64 {
        #if os(Linux)
        if folderWatch != nil, waiting.isEmpty { return 15 }
        #endif
        return 2
    }

    private func spoolWait() async {
        // Written while the last read was under way: read again, after a moment for the line to be whole.
        let seconds = spoolPause
        if spoolChanged {
            spoolChanged = false
            try? await Task.sleep(nanoseconds: 150_000_000)
            return
        }
        let sleep = Task { _ = try? await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
        spoolSleep = sleep
        await sleep.value
        spoolSleep = nil
        if spoolChanged { try? await Task.sleep(nanoseconds: 150_000_000) }
        spoolChanged = false
    }

    // MARK: Reading the reports folder

    struct SpoolRead: Sendable {
        var offsets: [String: Int] = [:]
        var chunks: [Data] = []
    }

    private func readSpool() async {
        let folder = Self.folder, known = offsets
        let read = await Task.detached(priority: .utility) { AgentReportStore.readNew(in: folder, offsets: known) }.value
        if read.offsets != offsets {
            offsets = read.offsets
            Prefs.defaults.set(read.offsets, forKey: Self.offsetsKey)
        }
        for chunk in read.chunks { ingest(chunk) }
        let now = Date()
        if waiting.contains(where: { now.timeIntervalSince($0.time) >= Self.waitLimit }) {
            waiting.removeAll { now.timeIntervalSince($0.time) >= Self.waitLimit }
        }
    }

    /// The whole lines added to each `.jsonl` file since `offsets`, and the offsets after them. A file seen
    /// for the first time is read from near its end; one that was fully read, has grown large and is idle is
    /// emptied, so the folder never grows without bound.
    nonisolated static func readNew(in folder: URL, offsets: [String: Int], firstRead: Int = 262_144,
                                    most: Int = 1_048_576, emptyAbove: Int = 2_097_152, now: Date = Date()) -> SpoolRead {
        let files = FileManager.default
        var result = SpoolRead()
        guard let names = try? files.contentsOfDirectory(atPath: folder.path) else { return result }
        for name in names.sorted() where name.hasSuffix(".jsonl") {
            let url = folder.appendingPathComponent(name)
            guard let attributes = try? files.attributesOfItem(atPath: url.path),
                  let size = (attributes[.size] as? NSNumber)?.intValue else { continue }
            var offset = offsets[name] ?? max(0, size - firstRead)
            // Shorter than what was read: the file was emptied or replaced.
            if offset > size { offset = 0 }
            if size - offset > most { offset = size - most }
            if size > offset, let handle = try? FileHandle(forReadingFrom: url) {
                if (try? handle.seek(toOffset: UInt64(offset))) != nil,
                   let data = try? handle.read(upToCount: size - offset), !data.isEmpty {
                    if let end = data.lastIndex(of: 0x0A) {
                        // Whole lines only: a line still being written is read next time.
                        let whole = Data(data[data.startIndex...end])
                        result.chunks.append(whole)
                        offset += whole.count
                    } else if data.count >= most {
                        // No line is this long: skip it rather than read it again forever.
                        offset += data.count
                    }
                }
                try? handle.close()
            }
            if offset == size, size > emptyAbove, let modified = attributes[.modificationDate] as? Date,
               now.timeIntervalSince(modified) > 60, let handle = try? FileHandle(forWritingTo: url) {
                if (try? handle.truncate(atOffset: 0)) != nil { offset = 0 }
                try? handle.close()
            }
            result.offsets[name] = offset
        }
        return result
    }

    // MARK: Taking reports in

    /// Takes in report lines, from a file or a post; returns how many were understood.
    @discardableResult
    func ingest(_ lines: Data, now: Date = Date()) -> Int {
        var accepted = 0
        var replies = self.replies, waiting = self.waiting
        let watched = Self.watchedServers(EngineMonitor.shared.servers, EngineConfigStore.shared.engines)
        for line in lines.split(separator: 0x0A) where !line.isEmpty {
            guard var report = AgentReport.parse(Data(line), now: now) else { continue }
            accepted += 1
            report.id = nextID
            nextID += 1
            let age = now.timeIntervalSince(report.time)
            ElsewhereStore.shared.note(report)
            AgentLiveStore.shared.note(report, now: now)
            switch report.event {
            case .hello:
                continue
            case .mcpServers:
                ToolServerStore.shared.note(agent: report.agent, machine: report.machine, servers: report.servers, at: report.time)
            case .taskStart, .taskEnd, .toolStart, .toolEnd, .toolCall, .retry, .compaction:
                // A local command wrapped by `tokenmeter mcp-wrap` runs on its agent's machine, list or no list.
                if report.via == "mcp-wrap", report.event == .toolStart || report.event == .toolCall, let split = MCPTools.split(tool: report.tool, servers: []) {
                    ToolServerStore.shared.noteSeen(agent: report.agent, machine: report.machine,
                                                    server: MCPTools.Server(name: split.server, command: "mcp-wrap"))
                }
                // Kept for the session X-ray only.
                if age < Self.shownLimit { AgentHistoryStore.shared.add(SavedReply(report)) }
            case .start:
                guard age < Self.waitLimit else { continue }
                waiting.removeAll { $0.sameCaller(as: report) }
                waiting.append(report)
            case .reply:
                waiting.removeAll { $0.sameCaller(as: report) && $0.time <= report.time }
                guard age < Self.shownLimit else { continue }
                replies.append(report)
                AgentHistoryStore.shared.add(SavedReply(report))
                // Only tokens of a server this app watches are its to count, and only as they happen.
                if age < Self.countLimit, report.prompt + report.output > 0, watched.contains(report.server) {
                    RequestLedger.shared.note(RequestNote(server: report.server, model: report.model, client: report.agent,
                                                          prompt: report.prompt, cached: report.cached, output: report.output,
                                                          ttftMs: report.ttftMs, durationMs: report.durationMs, at: report.time))
                    RequestLogStore.shared.addOutside(OutsideTiming(
                        server: report.server, model: report.model, by: report.agent,
                        session: report.session.isEmpty ? nil : String(report.session.prefix(40)), at: report.time,
                        prompt: report.prompt, cached: report.cached, output: report.output,
                        firstTokenMs: report.ttftMs, totalMs: report.durationMs))
                }
            }
        }
        if replies.count > Self.kept { replies.removeFirst(replies.count - Self.kept) }
        if replies != self.replies { self.replies = replies.sorted { ($0.time, $0.id) < ($1.time, $1.id) } }
        if waiting != self.waiting { self.waiting = waiting }
        return accepted
    }

    /// The `UsageStore` keys of the servers on the Monitor page and of every saved engine. An agent also talks
    /// to servers this app doesn't watch (cloud providers, say); their reports are left out.
    static func watchedServers(_ servers: [ServerSnapshot], _ configs: [EngineConfig]) -> Set<String> {
        var keys = Set(configs.map(\.usageKey))
        for server in servers {
            // A saved engine's snapshot id carries its UUID ("vllm:<uuid>"); any other server is on this Mac.
            let parts = server.id.split(separator: ":")
            if parts.count > 1, configs.contains(where: { $0.id.uuidString == parts[1] }) { continue }
            keys.insert(UsageStore.serverKey(host: "localhost", port: server.port))
        }
        return keys
    }
}

#if canImport(SwiftUI) && !TOKENMETER_SERVICE
/// The Monitor page's card of what coding agents reported about the watched servers: who is waiting on a
/// reply now, and the latest finished replies with their project and the wait for the first token as the
/// agent saw it. Token counts are on the ledger's own card, which lists named requests from every source.
struct AgentActivityCard: View {
    @ObservedObject var agents = AgentReportStore.shared
    @ObservedObject var monitor = EngineMonitor.shared
    @ObservedObject var configs = EngineConfigStore.shared

    var body: some View {
        let watched = AgentReportStore.watchedServers(monitor.servers, configs.engines)
        let waiting = agents.waiting.filter { watched.contains($0.server) }
        let replies = Array(agents.replies.filter { watched.contains($0.server) }.suffix(8).reversed())
        if !waiting.isEmpty || !replies.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Coding Agents", detail: "Requests as the agents that sent them saw them")
                ForEach(waiting) { report in
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(Self.caller(report)) is waiting on \(report.model) at \(Self.place(report))")
                            .font(.sized(.callout)).lineLimit(1)
                    }
                }
                if !replies.isEmpty {
                    Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                        GridRow {
                            ForEach(["Time", "Agent", "Project", "Model", "Server", "First", "Tok/s", "Finish"], id: \.self) {
                                Text($0).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(replies) { r in
                            GridRow {
                                Text(r.time.formatted(date: .omitted, time: .standard)).gridColumnAlignment(.leading)
                                Text(r.agent).lineLimit(1).gridColumnAlignment(.leading)
                                Text(r.projectName.isEmpty ? "—" : r.projectName).lineLimit(1).gridColumnAlignment(.leading)
                                Text(r.model).lineLimit(1).truncationMode(.middle).gridColumnAlignment(.leading)
                                Text(Self.place(r)).lineLimit(1).gridColumnAlignment(.leading)
                                Text(r.ttftMs.map { $0 >= 1000 ? String(format: "%.1fs", $0 / 1000) : String(format: "%.0fms", $0) } ?? "—")
                                Text(r.tokensPerSecond.map { String(format: "%.1f", $0) } ?? "—").fontWeight(.semibold)
                                Text(r.error.isEmpty ? (r.stop.isEmpty ? "—" : r.stop) : "error").lineLimit(1)
                                    .foregroundStyle(r.error.isEmpty ? Color.primary : Tone.red)
                                    .help(r.error).gridColumnAlignment(.leading)
                            }
                        }
                    }.font(.sized(.caption).monospacedDigit())
                }
            }.card()
        }
    }

    private static func caller(_ report: AgentReport) -> String {
        report.projectName.isEmpty ? report.agent : "\(report.agent) in \(report.projectName)"
    }

    /// ":8080" for a server on this Mac, "studio.local:8080" for another.
    private static func place(_ report: AgentReport) -> String {
        report.server.hasPrefix("localhost:") ? ":\(String(report.port))" : report.server
    }
}
#endif

#if os(Linux)
import Glibc

/// Tells when something in a folder is written, made, moved in or removed, from the kernel (inotify).
final class FolderWatch: @unchecked Sendable {
    private let source: DispatchSourceRead

    /// Nil where the kernel can't watch the folder; the caller then looks on a clock.
    init?(_ folder: URL, changed: @escaping @Sendable () -> Void) {
        let descriptor = inotify_init1(Int32(IN_NONBLOCK) | Int32(IN_CLOEXEC))
        guard descriptor >= 0 else { return nil }
        let events = UInt32(IN_MODIFY) | UInt32(IN_CREATE) | UInt32(IN_MOVED_TO) | UInt32(IN_CLOSE_WRITE) | UInt32(IN_DELETE)
        guard inotify_add_watch(descriptor, folder.path, events) >= 0 else {
            close(descriptor)
            return nil
        }
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue.global(qos: .utility))
        source.setEventHandler {
            // What changed doesn't matter, only that something did: the events are read and dropped.
            var buffer = [UInt8](repeating: 0, count: 4096)
            while read(descriptor, &buffer, buffer.count) > 0 {}
            changed()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}
#endif

// MARK: Shown from the background service

extension AgentReportStore: MirroredStore {
    struct Mirror: Codable {
        var replies: [AgentReport]
        var waiting: [AgentReport]
    }

    func mirror(since: Double?) -> Mirror { Mirror(replies: replies, waiting: waiting) }

    func adopt(_ mirror: Mirror) -> Double? {
        if replies != mirror.replies { replies = mirror.replies }
        if waiting != mirror.waiting { waiting = mirror.waiting }
        return nil
    }
}
