import Foundation

/// Standard runs: the recipe and its hash, fitting prompts to a tokenizer, holding answers to their length, the
/// setup fingerprint and how alike two setups are.
extension Tests {
    static func bench() {
        // The recipe: core-v2, its hash over everything in it.
        let core = BenchRecipe.core
        equal(core.id, "core-v2", "recipe id")
        equal(core.hash.count, 64, "full SHA-256 in hex")
        equal(core.hash, BenchRecipe.core.hash, "the same recipe, the same hash")
        equal(core.label, "core-v2 · " + core.shortHash, "label shows four characters of it")
        var changed = core
        changed.steps[1].prompt = 8000
        expect(changed.hash != core.hash, "one size changed is another recipe")
        var task = core
        task.task += "!"
        expect(task.hash != core.hash, "the task text is part of the recipe")
        equal(BenchRecipe.named("core-v2")?.hash, core.hash, "found by id")
        expect(BenchRecipe.named("core-v9") == nil, "unknown recipe")
        equal(core.steps.map(\.slot), ["short", "cold", "warm", "reply", "atOnce-2", "atOnce-4"], "core steps, named as results are")
        if let data = try? JSONEncoder().encode(core), let back = try? JSONDecoder().decode(BenchRecipe.self, from: data) {
            equal(back, core, "recipe round trip")
            expect(String(decoding: data, as: UTF8.self).contains("\"atOnce\""), "steps write the test's own name, not two/four")
        } else {
            expect(false, "recipe encodes")
        }

        // The text: exactly so many words, the same each time.
        let ten = LabPrompt.filler(words: 10)
        equal(ten.split(separator: " ").count, 10, "ten filler words")
        equal(LabPrompt.filler(words: 250), LabPrompt.filler(words: 250), "same words every time")
        expect(LabPrompt.text(words: 50, tag: "t-1").hasSuffix(LabPrompt.task), "task last")
        equal(LabPrompt.text(tokens: 1000, tag: "x"), "Lab run x.\n\n" + LabPrompt.filler(tokens: 960) + "\n\n" + LabPrompt.task,
              "the Lab's own text is unchanged")
        let extra = (try? JSONSerialization.jsonObject(with: LabPrompt.body(model: "m", text: "x", maxTokens: 9, extra: ["ignore_eos": true, "top_p": 1])))
            as? [String: Any]
        equal(extra?["ignore_eos"] as? Bool, true, "extra fields sent")
        equal(extra?["max_tokens"] as? Int, 9, "limit kept")

        // Fitting: a straight line through two probes, then the words for the size asked.
        let probes = [BenchFit.Probe(words: 300, tokens: 300 * 13 / 10 + 45), BenchFit.Probe(words: 1500, tokens: 1500 * 13 / 10 + 45)]
        let line = BenchFit.line(probes)
        expect(abs((line?.perWord ?? 0) - 1.3) < 0.001, "1.3 tokens a word: \(line?.perWord ?? 0)")
        expect(abs((line?.overhead ?? 0) - 45) < 0.5, "45 tokens around the filler")
        let words = line?.words(for: 8192) ?? 0
        equal(words, 6267, "words for 8,192 tokens")
        expect(BenchFit.within(line?.tokens(for: words) ?? 0, of: 8192, tolerance: 0.01), "the fitted size lands within 1%")
        expect(BenchFit.line([probes[0]]) == nil, "one probe gives no line")
        expect(BenchFit.line([BenchFit.Probe(words: 300, tokens: 10), BenchFit.Probe(words: 1500, tokens: 11)]) == nil,
               "a slope no tokenizer gives is a bad probe")
        expect(BenchFit.within(8230, of: 8192, tolerance: 0.01), "38 off is within 1%")
        expect(!BenchFit.within(8300, of: 8192, tolerance: 0.01), "108 off is not")
        expect(BenchFit.within(201, of: 200, tolerance: 0.01), "one token off a small prompt is fine")
        // A check that came back 40 over: the next try moves the line through it.
        let fixed = BenchFit.corrected(BenchFit.Line(perWord: 1.3, overhead: 45), words: 6267, counted: 8232, target: 8192)
        equal(fixed, 6236, "40 tokens fewer is about 31 words fewer")

        // Answers held to their length: told to ignore the stop token where the engine takes it, else 95%.
        equal(BenchStop.mode(engine: "llama.cpp"), "enforced", "llama.cpp ignores eos")
        equal(BenchStop.mode(engine: "SGLang"), "enforced", "SGLang ignores eos")
        equal(BenchStop.mode(engine: "vLLM"), "enforced", "vLLM ignores eos")
        equal(BenchStop.mode(engine: "vllm-mlx"), "asked", "vllm-mlx is another server")
        equal(BenchStop.mode(engine: "oMLX"), "asked", "oMLX: the share rule")
        expect(BenchStop.fields(engine: "Ollama").isEmpty, "nothing extra to Ollama")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        expect(BenchStop.counts(LabSample(start: t0, total: 1, output: 487), asked: 512, share: 0.95), "487 of 512 counts")
        expect(!BenchStop.counts(LabSample(start: t0, total: 1, output: 486), asked: 512, share: 0.95), "486 of 512 doesn't")
        expect(!BenchStop.counts(LabSample(start: t0, total: 1, output: 512, error: "x"), asked: 512, share: 0.95), "a failed request doesn't")

        // Weights: format and bits from the name or the engine.
        equal(BenchWeights.format("mlx-community/Qwen3-30B-A3B-4bit", engine: "oMLX"), "MLX", "MLX by name")
        equal(BenchWeights.format("Qwen3-30B-A3B-Q4_K_M", engine: "llama.cpp"), "GGUF", "GGUF by quant name")
        equal(BenchWeights.format("qwen3:30b", engine: "Ollama"), "GGUF", "Ollama serves GGUF")
        equal(BenchWeights.bits("Qwen3-30B-A3B-Q4_K_M")?.bits, 4, "Q4_K_M is 4-bit class")
        equal(BenchWeights.bits("Qwen3-30B-A3B-Q4_K_M")?.label, "Q4_K_M", "its label")
        equal(BenchWeights.bits("Llama-3.3-70B-Instruct-IQ4_XS")?.bits, 4, "IQ4_XS")
        equal(BenchWeights.bits("model.Q8_0.gguf")?.bits, 8, "Q8_0")
        equal(BenchWeights.bits("mlx-community/Qwen3-30B-A3B-4bit")?.label, "4-bit", "MLX 4bit")
        equal(BenchWeights.bits("Qwen3-8B-6bit")?.bits, 6, "6bit")
        equal(BenchWeights.bits("Llama-3.3-70B-Instruct-FP8")?.bits, 8, "FP8")
        equal(BenchWeights.bits("gpt-oss-120b-MXFP4")?.bits, 4, "MXFP4")
        equal(BenchWeights.bits("Qwen3-8B", quantization: "bf16")?.bits, 16, "the engine's own quantization")
        expect(BenchWeights.bits("Qwen3-30B-A3B") == nil, "no bits in the name")
        expect(BenchWeights.bits("qwen3-coder-30b")?.bits == nil, "a 'q' in a word is not a quant")

        // The file fingerprint: size and the first, middle and last megabyte.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-weights-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = folder.appendingPathComponent("model-00001-of-00002.gguf"), b = folder.appendingPathComponent("model-00002-of-00002.gguf")
        try? Data(repeating: 7, count: 3_000_000).write(to: a)
        try? Data(repeating: 9, count: 2_500_000).write(to: b)
        try? Data("{}".utf8).write(to: folder.appendingPathComponent("config.json"))
        equal(BenchWeights.files(at: a).count, 2, "first shard brings its sibling")
        equal(BenchWeights.files(at: folder).count, 2, "a folder's weight files only")
        let print1 = BenchWeights.fingerprint(BenchWeights.files(at: folder))
        equal(print1?.count, 16, "16 hex characters")
        equal(print1, BenchWeights.fingerprint(BenchWeights.files(at: a)), "the same files, the same fingerprint")
        var changedData = Data(repeating: 9, count: 2_500_000)
        changedData[1_250_000] = 1
        try? changedData.write(to: b)
        expect(BenchWeights.fingerprint(BenchWeights.files(at: folder)) != print1, "a byte changed in the middle shows")
        let hub = folder.appendingPathComponent("hub-home")
        let snapshot = hub.appendingPathComponent(".cache/huggingface/hub/models--mlx-community--Tiny-4bit/snapshots/abc")
        try? FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try? Data(repeating: 1, count: 10).write(to: snapshot.appendingPathComponent("model.safetensors"))
        if ProcessInfo.processInfo.environment["HF_HOME"] == nil, ProcessInfo.processInfo.environment["HF_HUB_CACHE"] == nil {
            equal(BenchWeights.huggingFace("mlx-community/Tiny-4bit", home: hub)?.lastPathComponent, "abc", "found in the Hugging Face cache")
        }
        expect(BenchWeights.huggingFace("Tiny-4bit", home: hub) == nil, "a bare name isn't a Hugging Face id")
        try? FileManager.default.removeItem(at: folder)

        // The fingerprint: hardware, engine, model and settings, graded; nothing that names the machine.
        var stats = MachineStats(time: t0)
        stats.info.chip = "Apple M3 Ultra"
        stats.info.gpuName = "Apple M3 Ultra"
        stats.info.gpuCores = 80
        stats.info.memoryTotalGB = 256
        stats.info.os = "macOS 26.1"
        stats.info.battery = nil
        var server = ServerSnapshot(id: "omlx", engine: "oMLX", model: "mlx-community/Qwen3-30B-A3B-4bit", port: 8000, host: "studio.local",
                                    status: .online)
        server.version = "0.8.2"
        server.machineName = "studio"
        let settings = [LabSetting(key: "context", title: "Context Size", value: "32768", source: "read"),
                        LabSetting(key: "kvCache", title: "KV Cache Type", value: "q8", source: "stated")]
        let print = BenchFingerprint.make(machine: stats, server: server, settings: settings, weightsHash: "3fa9e20b3fa9e20b")
        equal(print.value("chip"), "Apple M3 Ultra", "processor")
        equal(print.value("gpu"), "Apple M3 Ultra · 80-core", "graphics with cores, no own memory on Apple silicon")
        equal(print.value("memory"), "256 GB", "memory")
        equal(print.value("weights"), "MLX", "weights format")
        equal(print.value("bits"), "4-bit", "bits")
        equal(print.value("version"), "0.8.2", "engine version")
        equal(print.facts.first { $0.key == "kvCache" }?.grade, "stated", "stated settings say so")
        equal(print.facts.first { $0.key == "context" }?.grade, "read", "read settings say so")
        equal(print.facts.first?.key, "chip", "listed in the page's order")
        let encoded = String(decoding: (try? JSONEncoder().encode(print)) ?? Data(), as: UTF8.self)
        expect(!encoded.contains("studio"), "no machine name or host in the fingerprint")
        expect(!encoded.contains("8000"), "no port")

        // How alike two setups are.
        var friendServer = ServerSnapshot(id: "llama", engine: "llama.cpp", model: "Qwen3-30B-A3B-Q4_K_M", port: 8080, host: "127.0.0.1",
                                          status: .online)
        friendServer.version = "b6000"
        let friend = BenchFingerprint.make(machine: nil, server: friendServer, settings: [])
        equal(BenchMatch.of(recipe: core.label, print, recipe: core.label, friend), .sameModel, "same model and bits, another file")
        equal(BenchMatch.of(recipe: core.label, print, recipe: core.label, print), .exact, "the same weights file")
        equal(BenchMatch.of(recipe: core.label, print, recipe: "core-v2 · 0000", print), .differentRecipe, "another recipe hash")
        var eight = friendServer
        eight.model = "Qwen3-30B-A3B-Q8_0"
        equal(BenchMatch.of(recipe: core.label, print, recipe: core.label, BenchFingerprint.make(machine: nil, server: eight, settings: [])),
              .differentModel, "the same model at 8 bits is another model here")
        var other = friendServer
        other.model = "Llama-3.3-70B-Q4_K_M"
        equal(BenchMatch.of(recipe: core.label, print, recipe: core.label, BenchFingerprint.make(machine: nil, server: other, settings: [])),
              .differentModel, "another model")
        expect(BenchMatch.differentModel.shows("writeSpeed") && !BenchMatch.differentModel.shows("firstToken"),
               "different models compare per-token speeds only")
        let rows = BenchFingerprint.sideBySide(print, friend)
        equal(rows.first { $0.key == "model" }?.same, "≈", "the model is alike")
        equal(rows.first { $0.key == "engine" }?.same, "≠", "the engine differs")
        equal(rows.first { $0.key == "chip" }?.same, "?", "the friend's machine wasn't read")
    }
}
