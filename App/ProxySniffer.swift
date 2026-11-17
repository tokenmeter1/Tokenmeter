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
    /// The engine's own times for the request, in milliseconds, where its reply carries them: llama.cpp's
    /// `timings` (prompt and generation) and Ollama's native durations (loading, prompt and generation).
    private(set) var prefillMs: Double?
    private(set) var decodeMs: Double?
    private(set) var loadMs: Double?
    /// Streamed pieces that carried text, a rough count of output tokens when the answer has no usage block.
    private(set) var pieces = 0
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

    /// The answer is over: an unstreamed answer is one JSON object with no newline after it.
    mutating func finish() {
        if !skipping, !line.isEmpty { consume(line) }
        line.removeAll()
    }

    private mutating func consume(_ raw: Data) {
        var text = Substring(String(decoding: raw, as: UTF8.self)).drop { $0 == " " || $0 == "\r" }
        if text.hasPrefix("data:") { text = text.dropFirst(5).drop { $0 == " " } }
        guard text.hasPrefix("{"), let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        // The model is at the top, or inside Anthropic's "message" or the Responses API's "response".
        if model.isEmpty, let model = json["model"] as? String ?? (json["message"] as? [String: Any])?["model"] as? String
            ?? (json["response"] as? [String: Any])?["model"] as? String { self.model = model }
        if Self.carriesText(json) { pieces += 1 }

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

    /// Whether a streamed piece carries some of the answer's text.
    private static func carriesText(_ json: [String: Any]) -> Bool {
        func filled(_ value: Any?) -> Bool { (value as? String).map { !$0.isEmpty } ?? false }
        if let choice = (json["choices"] as? [[String: Any]])?.first {
            let delta = choice["delta"] as? [String: Any]
            return filled(delta?["content"]) || filled(delta?["reasoning_content"]) || filled(delta?["reasoning"])
                || delta?["tool_calls"] != nil || (json["object"] as? String == "text_completion" && filled(choice["text"]))
        }
        if let delta = json["delta"] as? [String: Any] { return filled(delta["text"]) || filled(delta["thinking"]) || filled(delta["partial_json"]) }
        if json["type"] as? String == "response.output_text.delta" { return filled(json["delta"]) }
        if json["done"] as? Bool == false {
            return filled(json["response"]) || filled((json["message"] as? [String: Any])?["content"])
        }
        return false
    }
}
