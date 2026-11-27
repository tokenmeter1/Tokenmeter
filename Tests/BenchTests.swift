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
        // Kept steady: results and files already shared name this hash.
        equal(BenchRecipe.core.hash, "d10b3f1543e5ba144a485bc8c312197f727eb175366974b5a388d922b4f0696b", "core-v2's hash never changes")
        equal(BenchRecipe.all.map(\.id), ["core-v2", "long-v1", "saturation-v1"], "the suites")
        equal(Set(BenchRecipe.all.map(\.hash)).count, 3, "each suite its own hash")
        equal(BenchRecipe.long.steps.map(\.slot), ["cold-8k", "cold-32k", "cold-128k", "reply-32k"], "long steps have their own names")
        equal(BenchRecipe.saturation.steps.map(\.slot), ["reply", "atOnce-2", "atOnce-4", "atOnce-8", "atOnce-16", "atOnce-32"], "saturation steps")
        expect(BenchRecipe.saturation.saturate == 0.05 && BenchRecipe.long.saturate == nil, "only saturation stops early")
        let named = LabResult(test: .cold, samples: [], figures: [], failures: 0, name: "cold-32k", label: "Reading 32K, Cold")
        let decoded = try? JSONDecoder().decode(LabResult.self, from: JSONEncoder().encode(named))
        equal(decoded?.slot, "cold-32k", "a named step's slot survives a round trip")
        equal(decoded?.title, "Reading 32K, Cold", "and its title")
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

        // Signing: SHA-512 and Ed25519 against their published test vectors (FIPS 180-2, RFC 8032 tests 1 and 2).
        equal(MeshCrypto.hex(SHA512.hash(Array("abc".utf8))),
              "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
              "SHA-512 of abc")
        equal(MeshCrypto.hex(SHA512.hash(Array(String(repeating: "a", count: 200).utf8))).count, 128, "SHA-512 over two blocks")
        let seed1 = BenchKey.bytes(hex: "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60") ?? []
        equal(MeshCrypto.hex(Ed25519.publicKey(seed: seed1)), "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "RFC 8032 test 1 key")
        let sig1 = Ed25519.sign([], seed: seed1)
        equal(MeshCrypto.hex(sig1), "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
              "RFC 8032 test 1 signature")
        expect(Ed25519.verify(sig1, message: [], publicKey: Ed25519.publicKey(seed: seed1)), "test 1 verifies")
        let seed2 = BenchKey.bytes(hex: "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb") ?? []
        let sig2 = Ed25519.sign([0x72], seed: seed2)
        equal(MeshCrypto.hex(sig2), "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
              "RFC 8032 test 2 signature")
        let pk2 = Ed25519.publicKey(seed: seed2)
        equal(MeshCrypto.hex(pk2), "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "RFC 8032 test 2 key")
        expect(Ed25519.verify(sig2, message: [0x72], publicKey: pk2), "test 2 verifies")
        expect(!Ed25519.verify(sig2, message: [0x73], publicKey: pk2), "another message doesn't")
        var bent = sig2
        bent[40] ^= 1
        expect(!Ed25519.verify(bent, message: [0x72], publicKey: pk2), "a changed signature doesn't")
        expect(!Ed25519.verify(sig2, message: [0x72], publicKey: Ed25519.publicKey(seed: seed1)), "another key doesn't")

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

        benchRuns()
    }

    /// A kept run: repeats that agree, the quiet-machine checks, Unofficial and why, the result file signed and checked,
    /// two runs compared.
    static func benchRuns() {
        let t0 = Date(timeIntervalSince1970: 1_800_003_723.25)
        func sample(_ first: Double, _ total: Double, output: Int = 512) -> LabSample {
            LabSample(start: t0, firstToken: first, total: total, prompt: 200, cached: 0, output: output, watts: 40, joules: 10)
        }
        // Repeats agree when the middle half of the main figure is within 10% of the median.
        let steady = (0..<5).map { sample(0.2, 0.2 + 511.0 / (80 + Double($0))) }
        expect(BenchMath.settled(.reply, steady, spread: 0.10), "writing speeds 80 to 84 agree")
        let wild = [50.0, 80, 120, 60, 100].map { sample(0.2, 0.2 + 511 / $0) }
        expect(!BenchMath.settled(.reply, wild, spread: 0.10), "writing speeds 50 to 120 don't")
        expect(BenchMath.settled(.reply, Array(wild.prefix(2)), spread: 0.10), "two values can't say")
        let middle = BenchMath.middle(.reply, steady)["writeSpeed"] ?? []
        expect(middle.count == 2 && middle[0] >= 80 && middle[1] <= 84 && middle[0] < middle[1], "middle half of writing speed: \(middle)")
        equal(BenchMath.mainKey(.cold), "readSpeed", "cold judged on reading speed")

        // The quiet machine.
        var stats = MachineStats(time: t0)
        stats.info.battery = MachineStats.Battery(percent: 80, charging: false, pluggedIn: false)
        var server = ServerSnapshot(id: "llama", engine: "llama.cpp", model: "m-Q4_K_M", port: 8080, host: "127.0.0.1", status: .online)
        server.activeRequests = 0
        var gate = BenchGate.checks(stats, server: server, yours: 0)
        equal(gate.first { $0.key == "power" }?.ok, false, "on battery fails")
        equal(gate.first { $0.key == "idle" }?.ok, true, "an idle server passes")
        stats.info.battery?.pluggedIn = true
        server.activeRequests = 2
        gate = BenchGate.checks(stats, server: server, yours: 0)
        equal(gate.first { $0.key == "power" }?.ok, true, "plugged in passes")
        equal(gate.first { $0.key == "idle" }?.detail, "answering 2 requests", "a busy server says how busy")
        equal(BenchGate.checks(stats, server: server, yours: 0).first { $0.key == "machine" }, nil, "a read machine has no machine check")
        equal(BenchGate.checks(nil, server: server, yours: 0).first { $0.key == "machine" }?.ok, false, "a machine that can't be read fails")
        server.activeRequests = 0
        equal(BenchGate.checks(stats, server: server, yours: 3).first { $0.key == "idle" }?.ok, false, "your own recent requests fail")

        // A run: stamped only when everything held.
        let recipe = BenchRecipe.core
        let fingerprint = BenchFingerprint.make(machine: stats, server: server, settings: [])
        let reply = LabResult(test: .reply, samples: steady, figures: LabMath.figures(.reply, steady), failures: 0)
        let passing = BenchGate.checks(stats, server: server, yours: 0).map { check -> BenchCheck in var check = check; check.ok = true; return check }
        var run = BenchRun(recipe: recipe.id, recipeHash: recipe.hash, started: t0, finished: t0.addingTimeInterval(480), server: "localhost:8080",
                           engine: "llama.cpp", model: "m-Q4_K_M", ranFrom: "studio", overNetwork: false, fingerprint: fingerprint,
                           sizes: [BenchSize(asked: 8192, words: 6200, counted: 8190, fits: true)], stop: "enforced", gate: passing, during: [],
                           anyway: false, stopped: nil, results: [reply], shortAnswers: [:], middle: [:], idleWatts: 20,
                           note: "after the driver update", tokenmeter: "0.8.89")
        expect(run.official, "a quiet, complete run is standard: \(run.unofficialBecause)")
        equal(run.stamp, "Standard · core-v2", "its stamp")
        expect(run.headline?.key == "writeSpeed", "headline is writing speed")
        var anyway = run
        anyway.anyway = true
        expect(!anyway.official && anyway.unofficialBecause.first?.contains("Run Anyway") == true, "Run Anyway is Unofficial")
        var stopped = run
        stopped.stopped = "Stopped part way, during Long Reply."
        expect(!stopped.official, "stopped part way is Unofficial")
        var misfit = run
        misfit.sizes[0].fits = false
        expect(!misfit.official, "an unfitted prompt is Unofficial")
        var noisy = run
        noisy.during = ["The machine slowed down to cool off during the run."]
        equal(noisy.unofficialBecause, noisy.during, "what went wrong during the run says why")

        // The file: private parts out, time of day gone, signed and checked.
        let seed = BenchKey.bytes(hex: "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb") ?? []
        var failed = run
        failed.results[0].samples[0].error = "The server didn't answer: could not connect to http://192.168.1.20:8080"
        let signed = BenchFile.sign(failed, seed: seed)
        expect(signed.signature?.count == 128 && signed.publicKey?.count == 64, "signed with this key")
        let data = BenchFile.file(signed)
        let text = String(decoding: data, as: UTF8.self)
        expect(!text.contains("localhost:8080") && !text.contains("studio") && !text.contains("driver update"), "no server, machine or note in the file")
        expect(!text.contains("192.168"), "no address from an error in the file")
        guard let file = BenchFile.read(data) else { return expect(false, "the file reads back") }
        equal(file.run.started.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400), 0, "moved to midnight")
        equal(file.run.finished.timeIntervalSince(file.run.started), 480, "lengths kept")
        equal(file.run.results[0].samples[0].error, "Failed.", "errors only say what kind")
        equal(file.recipe?.hash, recipe.hash, "the recipe rides along")
        equal(BenchFile.check(file.run), "valid", "the signature holds after a round trip")
        var edited = file.run
        edited.results[0].figures[0].median *= 2
        equal(BenchFile.check(edited), "changed", "a changed figure breaks it")
        var bare = file.run
        bare.signature = nil
        equal(BenchFile.check(bare), "unsigned", "no signature")
        expect(BenchFile.read(Data("{\"format\":\"other\"}".utf8)) == nil, "not a bench file")

        // Two runs compared.
        let slower = (0..<5).map { sample(0.4, 0.4 + 511.0 / (40 + Double($0))) }
        var other = run
        other.id = "b"
        other.results = [LabResult(test: .reply, samples: slower, figures: LabMath.figures(.reply, slower), failures: 0)]
        let comparison = BenchComparison.make(run, other)
        equal(comparison.match, .sameModel, "the same model, but no weights file was read to call it exact")
        equal(comparison.rows.first { $0.key == "writeSpeed" }?.words, "2.0× faster", "A writes twice as fast")
        equal(comparison.rows.first { $0.key == "total" }?.side, "better", "A's whole request is quicker")
        expect(comparison.rows.allSatisfy { $0.key != "watts" }, "machine power isn't compared")
        equal(BenchComparison.apart(0.71, 2.10, higherIsBetter: false, energy: true).0, "3.0× less", "energy says less")
        equal(BenchComparison.apart(100, 103, higherIsBetter: true, energy: false).0, "about the same", "within 5%")
        var otherRecipe = other
        otherRecipe.recipeHash = "0000"
        equal(BenchComparison.make(run, otherRecipe).rows.count, 0, "different recipes aren't compared")

        // Long context: a step past the server's context is skipped and doesn't make the run Unofficial.
        var long = run
        long.recipe = BenchRecipe.long.id
        long.recipeHash = BenchRecipe.long.hash
        long.results = [LabResult(test: .reply, samples: steady, figures: LabMath.figures(.reply, steady), failures: 0, name: "reply-32k", label: "Writing After 32K"),
                        LabResult(test: .cold, samples: [], figures: [], failures: 0, problem: BenchRun.skippedPrefix + " too big", name: "cold-128k", label: "Reading 128K, Cold")]
        expect(long.official, "a skipped step isn't a reason: \(long.unofficialBecause)")
        equal(long.headline?.key, "writeSpeed", "writing after 32K leads")
        let longCard = ShareCards.bench(long, hardware: "Apple M3 Ultra", machineName: nil, options: ShareOptions(), names: [])
        expect(longCard.headline?.label.hasPrefix("Writing After 32K") == true, "the long card leads with it: \(String(describing: longCard.headline))")
        expect(longCard.lines.contains { $0.contains("Reading 128K, Cold") }, "and says what didn't fit: \(longCard.lines)")

        // Saturation: stops when more at once adds under 5%.
        func atOnce(_ count: Int, _ throughput: Double) -> LabResult {
            LabResult(test: .atOnce, count: count, samples: [], figures: [LabFigure(key: "throughput", title: "Throughput", unit: "tok/s", higherIsBetter: true,
                                                                                    median: throughput, low: throughput, high: throughput, count: 3, grade: "Timed")], failures: 0)
        }
        let one = LabResult(test: .reply, samples: [], figures: [LabFigure(key: "writeSpeed", title: "Writing Speed", unit: "tok/s", higherIsBetter: true,
                                                                            median: 50, low: 50, high: 50, count: 3, grade: "Timed")], failures: 0)
        equal(BenchMath.saturated([one, atOnce(2, 95)], share: 0.05), nil, "two at once nearly doubles: go on")
        let stop = BenchMath.saturated([one, atOnce(2, 95), atOnce(4, 170), atOnce(8, 174)], share: 0.05)
        expect(stop?.contains("8 at once gave +2% over 4 at once") == true && stop?.contains("Best: 8 at once, 174 tok/s") == true, "stops at 8: \(stop ?? "nil")")
        var saturation = run
        saturation.recipe = BenchRecipe.saturation.id
        saturation.results = [one, atOnce(2, 95), atOnce(4, 170), atOnce(8, 174)]
        equal(saturation.headline?.median, 174, "the best throughput leads a saturation run")

        // The share card (Export PNG): stamped or Unofficial, the recipe with its hash, names kept off.
        let options = ShareOptions()
        let card = ShareCards.bench(run, hardware: "Apple M3 Ultra", machineName: "studio", options: options, names: ["studio"])
        equal(card.kind, .bench, "a standard run card")
        equal(card.title, "Standard Run", "stamped")
        equal(card.headline?.id, "writeSpeed", "writing speed leads")
        expect(card.chips.contains("Recipe core-v2 · \(recipe.shortHash)"), "the recipe and its hash: \(card.chips)")
        expect(!card.chips.contains("studio"), "no machine name by default: \(card.chips)")
        expect(card.leaks.isEmpty, "nothing private: \(card.leaks)")
        expect(ShareCards.bench(run, hardware: "Apple M3 Ultra", machineName: "bench", options: options, names: ["bench"]).leaks.isEmpty,
               "a machine called bench isn't found in the card's kind")
        let unofficial = ShareCards.bench(anyway, hardware: "Apple M3 Ultra", machineName: "studio", options: options, names: [])
        equal(unofficial.title, "Standard Run · Unofficial", "Unofficial says so")
        expect(unofficial.lines.first?.hasPrefix("Unofficial: Started with Run Anyway") == true, "and why: \(unofficial.lines)")
        let compared = ShareCompare.compare(mine: card, theirs: unofficial)
        expect(compared.comparable, "same recipe and hash compare: \(compared.verdict)")
        // Card v2: the signed result file rides inside, and a friend's compare checks it.
        let signedCard = ShareCards.bench(BenchFile.sign(run, seed: seed), hardware: "Apple M3 Ultra", machineName: "bench", options: options, names: ["bench"])
        expect(signedCard.bench != nil && signedCard.leaks.isEmpty, "the file is inside, and nothing private: \(signedCard.leaks)")
        let checked = ShareCompare.compare(mine: signedCard, theirs: signedCard)
        expect(checked.notes.contains { $0.contains("signature holds") }, "a friend's compare checks the file: \(checked.notes)")
        var noNames = options
        noNames.off.insert("modelNames")
        equal(ShareCards.bench(run, hardware: nil, machineName: nil, options: noNames, names: []).bench, nil, "no file without the model's name")
        var foreign = unofficial
        foreign.chips = foreign.chips.map { $0.hasPrefix("Recipe ") ? "Recipe core-v2 · ffff" : $0 }
        expect(!ShareCompare.compare(mine: card, theirs: foreign).comparable, "an unknown hash doesn't")
    }
}
