import Foundation

/// Reads what a proxied request and its answer say about themselves, without changing either: the model and
/// client from the request, the token counts from the answer. Foundation only.
///
/// It understands the usage blocks of the OpenAI chat, completions and responses APIs, Anthropic's messages
/// API, Ollama's native API and llama.cpp's timings, streamed (SSE or one JSON object per line) or whole.
struct ProxySniffer {
    private(set) var model = ""
    private(set) var prompt = 0
    private(set) var cached = 0
    private(set) var output = 0
    /// Of the output, the tokens the model spent thinking, where the usage block says (OpenAI-style
    /// `completion_tokens_details.reasoning_tokens`, Responses' `output_tokens_details.reasoning_tokens`).
    private(set) var reasoning: Int?
    /// Prompt tokens written into the provider's cache this request (Anthropic's `cache_creation_input_tokens`).
    private(set) var cacheWritten: Int?
    /// The engine's own times for the request, in milliseconds, where its reply carries them: llama.cpp's
    /// `timings` (prompt and generation) and Ollama's native durations (loading, prompt and generation).
    private(set) var prefillMs: Double?
    private(set) var decodeMs: Double?
    private(set) var loadMs: Double?
    /// Streamed pieces that carried text, a rough count of output tokens when the answer has no usage block.
    private(set) var pieces = 0
    /// The same pieces by kind: thinking, visible answer, and tool-call pieces, for the stream's heartbeat.
    private(set) var thinkingPieces = 0
    private(set) var answerPieces = 0
    private(set) var toolPieces = 0
    /// The engine said it finished (`[DONE]`, a finish reason, Anthropic's message_stop, Responses' completed,
    /// Ollama's done), and why; or it put an error inside the stream.
    private(set) var finished = false
    private(set) var finishReason: String?
    private(set) var streamError: String?
    /// While Watch live is on (`LiveTap`), the pieces read since the proxy last took them, as (kind, text).
    var tapping = false
    private(set) var tapped: [(kind: String, text: String)] = []
    private var line = Data()
    /// A line longer than this isn't a usage block (an image, say) and is skipped.
    private static let lineLimit = 4_000_000
    private var skipping = false

    /// Output tokens: the answer's own count, else the number of streamed pieces.
    var outputTokens: Int { output > 0 ? output : pieces }

    // MARK: The request

    /// The model the request names.
    mutating func read(request body: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return }
        if let model = json["model"] as? String { self.model = model }
    }

    /// Who sent it: a header that names the app, else the User-Agent's product.
    static func client(headers: [String: String]) -> String {
        for name in ["x-client-name", "x-title", "x-app-name"] {
            if let value = headers[name]?.trimmingCharacters(in: .whitespaces), !value.isEmpty { return value }
        }
        let agent = headers["user-agent"] ?? ""
        let lower = agent.lowercased()
        let known: [(String, String)] = [
            ("claude-cli", "Claude Code"), ("claude-code", "Claude Code"), ("opencode", "opencode"), ("codex", "Codex"),
            ("aider", "Aider"), ("cline", "Cline"), ("roo", "Roo Code"), ("continue", "Continue"), ("zed", "Zed"),
            ("cursor", "Cursor"), ("oh-my-pi", "oh-my-pi"), ("omp/", "oh-my-pi"), ("pi-coding-agent", "pi"),
            ("open-webui", "Open WebUI"), ("librechat", "LibreChat"), ("litellm", "LiteLLM"), ("langchain", "LangChain"),
            ("openai/python", "OpenAI Python SDK"), ("openai/js", "OpenAI JS SDK"), ("anthropic/python", "Anthropic Python SDK"),
            ("anthropic/js", "Anthropic JS SDK"), ("ai-sdk", "Vercel AI SDK"), ("ollama", "Ollama client"),
            ("python-requests", "Python requests"), ("python-httpx", "Python httpx"), ("aiohttp", "Python aiohttp"),
            ("curl", "curl"), ("wget", "wget"), ("mozilla", "Browser"), ("node", "Node"), ("bun", "Bun"), ("deno", "Deno"),
            ("go-http-client", "Go"), ("okhttp", "OkHttp"),
        ]
        if let match = known.first(where: { lower.contains($0.0) }) { return match.1 }
        // "product/1.2 (details)": the product.
        let product = agent.split(whereSeparator: { $0 == "/" || $0 == " " }).first.map(String.init) ?? ""
        return product.isEmpty ? DayUsage.unidentified : product
    }

    // MARK: The answer

    /// Takes the next bytes of the answer, in order.
    mutating func read(response data: Data) {
        for byte in data {
            if byte == 10 {
                if !skipping { consume(line) }
                line.removeAll(keepingCapacity: true)
                skipping = false
            } else if !skipping {
                line.append(byte)
                if line.count > Self.lineLimit { line.removeAll(); skipping = true }
            }
        }
    }

    /// The pieces read since the last time, for the waterfall.
    mutating func takeTapped() -> [(kind: String, text: String)] {
        defer { tapped.removeAll() }
        return tapped
    }

    /// The answer is over: an unstreamed answer is one JSON object with no newline after it.
    mutating func finish() {
        if !skipping, !line.isEmpty { consume(line) }
        line.removeAll()
    }

    private mutating func consume(_ raw: Data) {
        var text = Substring(String(decoding: raw, as: UTF8.self)).drop { $0 == " " || $0 == "\r" }
        if text.hasPrefix("data:") { text = text.dropFirst(5).drop { $0 == " " } }
        if text.hasPrefix("[DONE]") { finished = true; return }
        guard text.hasPrefix("{"), let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        readEnd(json)
        // The model is at the top, or inside Anthropic's "message" or the Responses API's "response".
        if model.isEmpty, let model = json["model"] as? String ?? (json["message"] as? [String: Any])?["model"] as? String
            ?? (json["response"] as? [String: Any])?["model"] as? String { self.model = model }
        switch Self.piece(json) {
        case .thinking?: pieces += 1; thinkingPieces += 1
        case .answer?: pieces += 1; answerPieces += 1
        case .tool?: pieces += 1; toolPieces += 1
        case nil: break
        }
        if tapping, let piece = Self.pieceText(json) { tapped.append(piece) }

        // OpenAI chat and completions: usage {prompt_tokens, completion_tokens, prompt_tokens_details.cached_tokens}.
        // Responses API: response.usage {input_tokens, output_tokens, input_tokens_details.cached_tokens}.
        // Anthropic: message.usage {input_tokens, cache_read_input_tokens, cache_creation_input_tokens} at the
        // start and usage {output_tokens} at the end; its input_tokens leaves the cached ones out.
        for usage in [json["usage"], (json["response"] as? [String: Any])?["usage"], (json["message"] as? [String: Any])?["usage"]] {
            guard let usage = usage as? [String: Any] else { continue }
            if let value = JSONValue.int(usage["prompt_tokens"]) {
                prompt = max(prompt, value)
                cached = max(cached, JSONValue.int(JSONValue.at(usage, "prompt_tokens_details.cached_tokens")) ?? 0)
            } else if let value = JSONValue.int(usage["input_tokens"]) {
                if usage["cache_read_input_tokens"] != nil || usage["cache_creation_input_tokens"] != nil {
                    let read = JSONValue.int(usage["cache_read_input_tokens"]) ?? 0
                    prompt = max(prompt, value + read + (JSONValue.int(usage["cache_creation_input_tokens"]) ?? 0))
                    cached = max(cached, read)
                } else {
                    prompt = max(prompt, value)
                    cached = max(cached, JSONValue.int(JSONValue.at(usage, "input_tokens_details.cached_tokens")) ?? 0)
                }
            }
            if let value = JSONValue.int(usage["completion_tokens"]) ?? JSONValue.int(usage["output_tokens"]) { output = max(output, value) }
            if let value = JSONValue.int(JSONValue.at(usage, "completion_tokens_details.reasoning_tokens"))
                ?? JSONValue.int(JSONValue.at(usage, "output_tokens_details.reasoning_tokens")) {
                reasoning = max(reasoning ?? 0, value)
            }
            if let value = JSONValue.int(usage["cache_creation_input_tokens"]), value > 0 { cacheWritten = max(cacheWritten ?? 0, value) }
        }
        // Ollama's native API: prompt_eval_count and eval_count on the last line.
        if let value = JSONValue.int(json["eval_count"]) { output = max(output, value) }
        if let value = JSONValue.int(json["prompt_eval_count"]) { prompt = max(prompt, value) }
        // Ollama's native API also gives its durations in nanoseconds.
        func milliseconds(_ value: Any?) -> Double? { JSONValue.double(value).flatMap { $0 > 0 ? $0 / 1_000_000 : nil } }
        if let value = milliseconds(json["prompt_eval_duration"]) { prefillMs = value }
        if let value = milliseconds(json["eval_duration"]) { decodeMs = value }
        if let value = milliseconds(json["load_duration"]) { loadMs = value }
        // llama.cpp: timings {prompt_ms, predicted_ms}, in milliseconds.
        if let timings = json["timings"] as? [String: Any] {
            if let value = JSONValue.double(timings["prompt_ms"]), value > 0 { prefillMs = value }
            if let value = JSONValue.double(timings["predicted_ms"]), value > 0 { decodeMs = value }
        }
        // llama.cpp: timings {prompt_n (newly read), cache_n, predicted_n}.
        if let timings = json["timings"] as? [String: Any], prompt == 0 {
            let reused = JSONValue.int(timings["cache_n"]) ?? 0
            if let value = JSONValue.int(timings["prompt_n"]) { prompt = value + reused; cached = reused }
            if let value = JSONValue.int(timings["predicted_n"]) { output = max(output, value) }
        }
    }

    /// What a streamed piece carries of the answer: thinking, visible text or a tool call; nil for none (a role, a
    /// keep-alive ping, usage).
    static func piece(_ json: [String: Any]) -> StreamBeatClock.Phase? {
        func filled(_ value: Any?) -> Bool { (value as? String).map { !$0.isEmpty } ?? false }
        if let choice = (json["choices"] as? [[String: Any]])?.first {
            let delta = choice["delta"] as? [String: Any]
            if delta?["tool_calls"] != nil { return .tool }
            if filled(delta?["content"]) || (json["object"] as? String == "text_completion" && filled(choice["text"])) { return .answer }
            if filled(delta?["reasoning_content"]) || filled(delta?["reasoning"]) { return .thinking }
            return nil
        }
        if let delta = json["delta"] as? [String: Any] {
            if filled(delta["partial_json"]) { return .tool }
            if filled(delta["text"]) { return .answer }
            if filled(delta["thinking"]) { return .thinking }
            return nil
        }
        switch json["type"] as? String {
        case "response.output_text.delta": return filled(json["delta"]) ? .answer : nil
        case "response.reasoning_text.delta", "response.reasoning_summary_text.delta": return filled(json["delta"]) ? .thinking : nil
        case "response.function_call_arguments.delta": return filled(json["delta"]) ? .tool : nil
        default: break
        }
        if json["done"] as? Bool == false {
            let message = json["message"] as? [String: Any]
            if message?["tool_calls"] != nil { return .tool }
            if filled(json["response"]) || filled(message?["content"]) { return .answer }
            if filled(json["thinking"]) || filled(message?["thinking"]) { return .thinking }
        }
        return nil
    }

    /// Whether a streamed piece carries some of the answer's text.
    static func carriesText(_ json: [String: Any]) -> Bool { piece(json) != nil }

    /// The engine's word that it finished, and why, or that it failed.
    private mutating func readEnd(_ json: [String: Any]) {
        func set(_ reason: Any?) { if let reason = reason as? String, !reason.isEmpty { finishReason = reason } }
        if let error = json["error"], !(error is NSNull) {
            streamError = (error as? [String: Any])?["message"] as? String ?? (error as? String) ?? "error"
        }
        if let choice = (json["choices"] as? [[String: Any]])?.first, let reason = choice["finish_reason"] as? String, !reason.isEmpty {
            finished = true
            set(reason)
        }
        switch json["type"] as? String {
        case "message_stop": finished = true
        case "message_delta": set((json["delta"] as? [String: Any])?["stop_reason"])
        case "error": streamError = ((json["error"] as? [String: Any])?["message"] as? String) ?? "error"
        case "response.completed": finished = true
        case "response.incomplete":
            finished = true
            set(((json["response"] as? [String: Any])?["incomplete_details"] as? [String: Any])?["reason"])
        case "response.failed":
            streamError = (((json["response"] as? [String: Any])?["error"] as? [String: Any])?["message"] as? String) ?? "failed"
        default: break
        }
        if json["done"] as? Bool == true {
            finished = true
            set(json["done_reason"])
        }
    }
}
