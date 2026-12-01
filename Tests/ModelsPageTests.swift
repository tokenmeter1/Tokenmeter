import Foundation

/// The Models page: the model files found on disk, which requests a file answers for, the rows, the memory seen
/// with each model loaded, and "Will it fit?".
extension Tests {
    static func modelsPage() {
        let manager = FileManager.default
        let home = NSTemporaryDirectory() + "tokenmeter-models-\(UUID().uuidString)"
        defer { try? manager.removeItem(atPath: home) }
        func write(_ path: String, bytes: Int) {
            let full = home + "/" + path
            try? manager.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            manager.createFile(atPath: full, contents: Data(count: bytes))
        }
        func writeText(_ path: String, _ text: String) {
            let full = home + "/" + path
            try? manager.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            manager.createFile(atPath: full, contents: Data(text.utf8))
        }

        // MARK: What the model managers keep on disk.
        writeText(".ollama/models/manifests/registry.ollama.ai/library/qwen3-coder/30b",
                  #"{"config":{"size":500},"layers":[{"size":18000000000},{"size":1500}]}"#)
        writeText(".ollama/models/manifests/registry.ollama.ai/someone/tiny/latest", #"{"layers":[{"size":4000}]}"#)
        writeText(".ollama/models/manifests/registry.ollama.ai/library/broken/latest", "not json")
        write(".lmstudio/models/lmstudio-community/gemma-3-12b-it-GGUF/gemma-3-12b-it-Q4_K_M.gguf", bytes: 7000)
        write(".lmstudio/models/lmstudio-community/gemma-3-12b-it-GGUF/mmproj.gguf", bytes: 500)
        write(".cache/huggingface/hub/models--mlx-community--Qwen3-8B-4bit/blobs/abc", bytes: 5000)
        write(".cache/huggingface/hub/models--mlx-community--Qwen3-8B-4bit/blobs/def", bytes: 100)
        write(".cache/huggingface/hub/datasets--someone--data/blobs/abc", bytes: 900)
        write(".cache/llama.cpp/Phi-4-mini-Q4_K_M.gguf", bytes: 2500)
        write(".cache/llama.cpp/notes.txt", bytes: 10)
        let files = ModelFiles.scan(home: home, environment: [:])
        equal(files.map(\.name), ["qwen3-coder:30b", "lmstudio-community/gemma-3-12b-it-GGUF", "mlx-community/Qwen3-8B-4bit", "someone/tiny:latest",
                                  "Phi-4-mini-Q4_K_M.gguf"], "every manager's models, largest first")
        equal(files.map(\.source), ["Ollama", "LM Studio", "Hugging Face cache", "Ollama", "llama.cpp"], "each named by its manager")
        equal(files.map(\.bytes), [18_000_002_000, 7500, 5100, 4000, 2500], "sizes: Ollama's from its manifest, the others added up")
        expect(files.allSatisfy { $0.modified > 0 }, "each says when it was written")
        // A folder moved by the manager's own variable is found too, once.
        write("elsewhere/models--org--moved/blobs/a", bytes: 300)
        let moved = ModelFiles.scan(home: home, environment: ["HF_HUB_CACHE": home + "/elsewhere"])
        expect(moved.contains { $0.name == "org/moved" }, "HF_HUB_CACHE is followed")
        equal(moved.filter { $0.name == "mlx-community/Qwen3-8B-4bit" }.count, 1, "and the usual folder still counted once")
        equal(ModelFiles.scan(home: home + "/nothing", environment: [:]).count, 0, "no folders, no files")

        // MARK: Which requests a file answers for.
        expect(ModelFiles.same("qwen3-coder:30b", "qwen3-coder:30b"), "the same name")
        expect(ModelFiles.same("bartowski/Qwen3-Coder-30B-Q4_K_M.gguf", "qwen3-coder-30b"), "a file with its quantisation and a shorter name")
        expect(ModelFiles.same("mlx-community/Qwen3-8B-4bit", "Qwen3-8B-4bit"), "a publisher in front")
        expect(!ModelFiles.same("qwen3-coder:30b", "qwen3:8b"), "another size is another model")
        expect(!ModelFiles.same("llama-3.3-70b", "llama"), "one shared word is not enough")
        expect(ModelFiles.same("phi4:latest", "phi4"), "unless it is the whole name")
        expect(!ModelFiles.same("", "phi4"), "an empty name matches nothing")
        let marked = ModelFiles.marked(files, lastRan: ["qwen3-coder:30b": 100, "Qwen3-Coder-30B": 250, "gemma-3-12b-it": 90])
        equal(marked[0].lastRan, 250, "the latest of the names that match")
        equal(marked[1].lastRan, 90, "LM Studio's folder by its model")
        equal(marked[2].lastRan, nil, "a file nothing asked for")

        // MARK: Files not used lately.
        let now = 1_800_000_000.0, day = 86400.0
        func file(_ name: String, gb: Double, modified: Double, ran: Double? = nil) -> ModelFile {
            ModelFile(name: name, source: "Ollama", path: "/models/" + name, bytes: Int(gb * 1e9), modified: modified, lastRan: ran)
        }
        expect(ModelsPage.idle(file("a", gb: 1, modified: now - 40 * day), now: now), "never ran, downloaded 40 days ago")
        expect(!ModelsPage.idle(file("a", gb: 1, modified: now - 5 * day), now: now), "never ran, but new")
        expect(!ModelsPage.idle(file("a", gb: 1, modified: now - 400 * day, ran: now - 2 * day), now: now), "old, and ran this week")
        expect(ModelsPage.idle(file("a", gb: 1, modified: now - 400 * day, ran: now - 31 * day), now: now), "last ran 31 days ago")

        // MARK: The rows.
        func request(_ model: String, minutesAgo: Double, finish: String = "stop") -> LoggedRequest {
            var row = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: model, requests: 1, prompt: 1000, cached: 400, output: 200,
                                    at: Date(timeIntervalSince1970: now - minutesAgo * 60))
            row.finish = finish
            row.tokensPerSecond = 40
            row.perRequest = true
            return row
        }
        let log = [request("qwen3-coder:30b", minutesAgo: 30), request("qwen3-coder:30b", minutesAgo: 20, finish: "length"),
                   request("qwen3-coder:30b", minutesAgo: 10), request("gemma-3-12b-it", minutesAgo: 5)]
        var studio = ModelMachine(id: "here", name: "studio", memoryGB: 64, files: [file("qwen3-coder:30b", gb: 18, modified: now - 50 * day, ran: now - 600)],
                                  footprints: [], ran: ["qwen3-coder:30b": now - 600, "gemma-3-12b-it": now - 300])
        var tower = ModelMachine(id: "m2", name: "tower", memoryGB: 128, gpuMemoryGB: 24, gpuName: "RTX 4090",
                                 files: [file("gemma-3-12b-it-GGUF", gb: 7, modified: now - 90 * day), file("old-model:7b", gb: 4, modified: now - 200 * day)],
                                 footprints: [], ran: ["qwen3-coder:30b": now - 9000])
        let rows = ModelsPage.rows(RequestAnalysis(rows: log, activity: [:], since: nil), machines: [studio, tower])
        equal(rows.map(\.name), ["qwen3-coder:30b", "gemma-3-12b-it"], "busiest first")
        equal(rows[0].requests, 3, "its requests")
        equal(rows[0].typicalWrite, 40, "its typical speed")
        equal(rows[0].known, 3, "its endings")
        let cutShare: Double = ((rows[0].notFinished ?? 0) * 100).rounded()
        equal(cutShare, 33, "one in three cut off")
        equal(rows[0].machines, ["studio", "tower"], "the machines whose logs name it")
        equal(rows[0].lastRan, now - 600, "and the latest of them")
        equal(rows[1].machines, ["studio"], "one machine for the other")
        equal(ModelsPage.choices(rows: rows, machines: [studio, tower]), ["qwen3-coder:30b", "gemma-3-12b-it", "old-model:7b"],
              "Will it fit offers the ones that ran, then files nothing matches")
        equal(ModelsPage.idleBytes([studio, tower], now: now), 11_000_000_000, "the two files nothing asked for in 30 days")
        equal(tower.room, 24, "a card with its own memory is the room")
        equal(studio.roomName, "memory", "shared memory otherwise")

        // MARK: What the servers held.
        func server(_ model: String, memory: Double?, context: Int?, status: String = "online") -> StatusReport.Server? {
            var fields: [String: Any] = ["id": "s", "engine": "llama.cpp", "model": model, "host": "localhost", "port": 8080, "status": status]
            if let memory { fields["memoryUsedGB"] = memory }
            if let context { fields["usableContext"] = context }
            guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
            return try? JSONDecoder().decode(StatusReport.Server.self, from: data)
        }
        var prints = ModelFootprints.noted([], servers: [server("qwen3-coder:30b", memory: 21, context: 32768), server("No model loaded", memory: 3, context: nil),
                                                         server("2 models", memory: 30, context: nil), server("gemma", memory: 9, context: 8192, status: "offline"),
                                                         server("quiet", memory: nil, context: 4096)].compactMap { $0 }, now: 10)
        equal(prints.count, 1, "only a server with one model loaded and its memory known says something")
        prints = ModelFootprints.noted(prints, servers: [server("qwen3-coder:30b", memory: 22.5, context: 32768)].compactMap { $0 }, now: 20)
        prints = ModelFootprints.noted(prints, servers: [server("qwen3-coder:30b", memory: 20, context: 32768)].compactMap { $0 }, now: 30)
        equal(prints.count, 1, "the same model and context is one footprint")
        equal(prints[0].memoryGB, 22.5, "at the most memory seen")
        equal(prints[0].seen, 30, "and when it was last seen")
        prints = ModelFootprints.noted(prints, servers: [server("qwen3-coder:30b", memory: 26, context: 65536)].compactMap { $0 }, now: 40)
        equal(prints.count, 2, "another context is another")

        // MARK: Will it fit?
        studio.footprints = prints
        var fit = ModelFitting.fit(model: "qwen3-coder:30b", context: nil, on: studio, everywhere: [studio, tower])
        equal(fit.verdict, "fits", "26 GB of 64")
        equal(fit.grade, "measured", "it ran there")
        equal(fit.needGB, 26, "the most it took")
        fit = ModelFitting.fit(model: "qwen3-coder:30b", context: 32768, on: studio, everywhere: [studio, tower])
        equal(fit.needGB, 22.5, "at the context asked for")
        fit = ModelFitting.fit(model: "qwen3-coder:30b", context: 131072, on: studio, everywhere: [studio, tower])
        equal(fit.grade, "calculated", "a larger context than seen is worked out")
        var rounded: Double = ((fit.needGB ?? 0) * 10).rounded() / 10
        equal(rounded, 34, "the part over the file scaled: 18 + 8 × 2")
        // The other machine never ran it: what the first one saw, against the card's memory.
        fit = ModelFitting.fit(model: "qwen3-coder:30b", context: 32768, on: tower, everywhere: [studio, tower])
        equal(fit.grade, "calculated", "from another machine")
        equal(fit.verdict, "tight", "22.5 GB in a 24 GB card")
        expect(fit.basis.contains("studio"), "and it says where from")
        equal(fit.roomName, "graphics memory", "the card's memory is named")
        fit = ModelFitting.fit(model: "qwen3-coder:30b", context: 65536, on: tower, everywhere: [studio, tower])
        equal(fit.verdict, "no", "26 GB doesn't fit in 24")
        // Only a file to go by.
        fit = ModelFitting.fit(model: "old-model:7b", context: nil, on: studio, everywhere: [studio, tower])
        equal(fit.grade, "estimate", "from the file size")
        rounded = ((fit.needGB ?? 0) * 10).rounded() / 10
        equal(rounded, 4.4, "with a tenth on top")
        equal(fit.verdict, "fits", "in 64 GB")
        fit = ModelFitting.fit(model: "never-heard-of", context: nil, on: studio, everywhere: [studio, tower])
        equal(fit.verdict, "unknown", "nothing to go by")
        equal(fit.needGB, nil, "and no figure")
        tower.memoryGB = 0
        tower.gpuMemoryGB = nil
        fit = ModelFitting.fit(model: "old-model:7b", context: nil, on: tower, everywhere: [studio, tower])
        equal(fit.verdict, "unknown", "a machine that hasn't said how much memory it has")
        // A name that only resembles: the closest name's figures, and the answer says whose they are.
        studio.footprints.append(ModelFootprint(model: "qwen3:30b", engine: "Ollama", context: 8192, memoryGB: 19, seen: 50))
        fit = ModelFitting.fit(model: "qwen3:30b", context: nil, on: studio, everywhere: [studio, tower])
        equal(fit.needGB, 19, "its own figure, not the coder model's 26")
        expect(!fit.basis.contains("Matched"), "and nothing to add")
        fit = ModelFitting.fit(model: "Qwen3-Coder-30B-GGUF", context: nil, on: studio, everywhere: [studio, tower])
        equal(fit.needGB, 26, "a longer name of the coder model takes its figures")
        expect(fit.basis.hasSuffix("Matched to qwen3-coder:30b."), "and says so: \(fit.basis)")
        studio.footprints.removeLast()
        equal(ModelsPage.contexts("qwen3-coder:30b", machines: [studio, tower]), [32768, 65536], "the contexts it was seen with")
        equal(ModelsPage.gigabytes(21.26), "21.3 GB", "gigabytes")
        equal(ModelsPage.gigabytes(128), "128 GB", "no decimal from 100 on")
        equal(ModelsPage.size(32_400_000_000), "32.4 GB", "a file in gigabytes")
        equal(ModelsPage.size(274_000_000), "0.3 GB", "a third of one")
        equal(ModelsPage.size(40_000_000), "40 MB", "a small one in megabytes")
        equal(ModelsPage.ago(now - 30, now: now), "just now", "a moment ago")
        equal(ModelsPage.ago(now - 15 * 60, now: now), "15 minutes ago", "minutes")
        equal(ModelsPage.ago(now - 3600, now: now), "an hour ago", "an hour")
        equal(ModelsPage.ago(now - 5 * 3600, now: now), "5 hours ago", "hours")
        equal(ModelsPage.ago(now - day, now: now), "yesterday", "a day")
        equal(ModelsPage.ago(now - 48 * day, now: now), "48 days ago", "days")
    }
}
