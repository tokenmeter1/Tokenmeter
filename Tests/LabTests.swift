import Foundation

/// The Tuning Lab's batch test: request sizes, the figures each test shows, power over a request, the quiet
/// machine checks, and two runs compared with "no real difference" for gaps inside the runs' own spread.
extension Tests {
    static func lab() {
        // Sizes: fixed, cut to the context; or shaped like the server's own requests.
        equal(LabShape.synthetic(context: nil).longPrompt, 8000, "fixed long prompt")
        equal(LabShape.synthetic(context: 4096).longPrompt, 2867, "long prompt cut to 70% of a small context")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ prompt: Int, _ output: Int, requests: Int = 1) -> LoggedRequest {
            LoggedRequest(server: "localhost:8000", engine: "oMLX", model: "qwen3", requests: requests, prompt: prompt, cached: 0,
                          output: output, at: t0)
        }
        expect(LabShape.traffic((0..<9).map { _ in row(1000, 100) }, context: nil) == nil, "too few requests to shape on")
        let rows = (1...20).map { row($0 * 500, $0 * 20) } + [row(20_000, 400, requests: 2)]
        let traffic = LabShape.traffic(rows, context: nil)
        equal(traffic?.basis, "traffic", "shaped on traffic")
        equal(traffic?.shortPrompt, 4000, "middle prompt per request (5,500), held to 4,000 for the short test")
        expect((traffic?.longPrompt ?? 0) >= 9000 && (traffic?.longPrompt ?? 0) <= 10_500, "90th percentile prompt: \(traffic?.longPrompt ?? 0)")
        equal(traffic?.longReply, 360, "90th percentile answer per request")
        equal(LabShape.traffic(rows, context: 8192)?.longPrompt, 5734, "shaped long prompt kept inside the context")

        // The text: the size asked for, the same filler every time, a new tag each request.
        let text = LabPrompt.text(tokens: 1000, tag: "abc-1")
        let words = text.split(separator: " ").count
        expect(words > 780 && words < 880, "about 1000 tokens of words: \(words)")
        equal(LabPrompt.filler(tokens: 300), LabPrompt.filler(tokens: 300), "filler is the same each time")
        expect(text.hasPrefix("Lab run abc-1."), "tag first, so no cache has seen it")
        let body = (try? JSONSerialization.jsonObject(with: LabPrompt.body(model: "m", text: "x", maxTokens: 64))) as? [String: Any]
        equal(body?["stream"] as? Bool, true, "streamed")
        equal(body?["max_tokens"] as? Int, 64, "fixed length")
        equal(body?["temperature"] as? Int, 0, "temperature 0")

        // Figures: from the samples that worked, middle and spread.
        func sample(_ first: Double, _ total: Double, prompt: Int = 200, cached: Int = 0, output: Int = 65, joules: Double? = 20,
                    watts: Double? = 40, error: String? = nil) -> LabSample {
            LabSample(start: t0, firstToken: first, total: total, prompt: prompt, cached: cached, output: output, watts: watts, joules: joules,
                      error: error)
        }
        let short = LabMath.figures(.short, [sample(0.2, 1.2), sample(0.3, 1.3), sample(0.4, 1.4), sample(9, 9, error: "boom")])
        equal(short.first { $0.key == "firstToken" }?.median, 0.3, "middle first token")
        equal(short.first { $0.key == "firstToken" }?.high, 0.4, "failed request left out of the spread")
        equal(short.first { $0.key == "writeSpeed" }?.median, 64, "writing speed after the first token")
        equal(short.first { $0.key == "firstToken" }?.grade, "Timed", "the lab's own clock")
        let cold = LabMath.figures(.cold, [sample(2, 2.1, prompt: 8000, output: 16)])
        equal(cold.first { $0.key == "readSpeed" }?.median, 4000, "reading speed: new prompt tokens over the first token")
        let warm = LabMath.figures(.warm, [sample(0.2, 0.3, prompt: 8000, cached: 7600, output: 16)])
        equal(warm.first { $0.key == "cached" }?.median, 95, "share of the prompt cached")
        expect(warm.first { $0.key == "readSpeed" } == nil, "no reading speed on the warm test")
        let reply = LabMath.figures(.reply, [sample(0.5, 10.5, output: 501, joules: 250)])
        equal(reply.first { $0.key == "writeSpeed" }?.median, 50, "long reply writing speed")
        equal(reply.first { $0.key == "perToken" }?.median, 250.0 / 501, "joules per token")
        expect(LabMath.figures(.short, [sample(1, 1, error: "x")]).isEmpty, "no figures when every repeat failed")

        // Requests sent together count as one: middle first token, the last end, every token.
        let together = LabMath.together([
            LabSample(start: t0, firstToken: 0.5, total: 4, prompt: 200, output: 100),
            LabSample(start: t0.addingTimeInterval(0.1), firstToken: 1.5, total: 5.9, prompt: 200, output: 100),
            LabSample(start: t0, firstToken: 1.0, total: 5, prompt: 200, output: 100),
        ], start: t0)
        equal(together.output, 300, "every request's tokens")
        equal(together.firstToken, 1.0, "middle first token")
        equal(together.total, 6, "until the last one finished")
        equal(LabMath.figures(.atOnce, [together]).first { $0.key == "throughput" }?.median, 50, "throughput all together")
        let halfFailed = LabMath.together([LabSample(start: t0, firstToken: 1, total: 2, output: 10),
                                           LabSample(start: t0, total: 0, error: "refused")], start: t0)
        expect(halfFailed.failed, "a failed request in the group marks it")

        // Power: idle from the minute before, mean over the request, joules above idle.
        let readings = (0..<60).map { MachineSample(time: t0.addingTimeInterval(Double($0) * 2 - 60), watts: $0 < 30 ? 10 : 40) }
        equal(LabMath.idleWatts(readings, before: t0), 10, "idle draw before the run")
        equal(LabMath.idleWatts([MachineSample(time: t0.addingTimeInterval(-50), watts: 45), MachineSample(time: t0.addingTimeInterval(-10), watts: 12),
                                 MachineSample(time: t0.addingTimeInterval(-5), watts: 40)], before: t0), 12, "the lowest draw, not an earlier run's tail")
        let power = LabMath.power(readings, from: t0.addingTimeInterval(10), seconds: 10, idle: 10)
        equal(power.watts, 40, "mean watts over the request")
        equal(power.joules, 300, "joules above idle")
        let quick = LabMath.power(readings, from: t0.addingTimeInterval(10.5), seconds: 0.2, idle: 10)
        equal(quick.watts, 40, "a request shorter than a refresh takes the next reading")
        equal(LabMath.power([], from: t0, seconds: 5, idle: 10).joules, nil, "no readings, no energy")

        // A quiet machine.
        var stats = MachineStats(time: t0)
        stats.info.battery = MachineStats.Battery(percent: 80, charging: false, pluggedIn: false)
        stats.thermals.throttling = true
        stats.memory.pressure = 2
        var server = ServerSnapshot(id: "omlx:8000", engine: "oMLX", model: "qwen3", port: 8000, status: .online)
        server.activeRequests = 2
        let checks = LabMath.checks(stats, server: server)
        equal(checks.count, 4, "battery, heat, memory, busy server")
        expect(LabMath.checks(MachineStats(time: t0), server: nil).isEmpty, "a quiet machine")
        equal(LabMath.during([MachineSample(time: t0, throttled: 0.5)]).count, 1, "heat during the run")

        // Comparing: a gap inside the spread is no real difference; outside it, better or worse by direction.
        func figure(_ key: String, _ median: Double, _ low: Double, _ high: Double, higher: Bool) -> LabFigure {
            LabFigure(key: key, title: key, unit: "", higherIsBetter: higher, median: median, low: low, high: high, count: 5, grade: "Timed")
        }
        func run(_ model: String, _ figures: [LabFigure], noisy: [String] = []) -> LabRun {
            LabRun(started: t0, finished: t0, server: "localhost:8000", engine: "oMLX", model: model, mode: "full", repeats: 5,
                   shape: .synthetic, noisy: noisy, power: "this machine",
                   results: [LabResult(test: .short, samples: [], figures: figures, failures: 0)])
        }
        let a = run("qwen3-8bit", [figure("firstToken", 1.0, 0.9, 1.1, higher: false), figure("writeSpeed", 50, 48, 52, higher: true),
                                   figure("watts", 40, 39, 41, higher: false)])
        let b = run("qwen3-4bit", [figure("firstToken", 0.6, 0.55, 0.65, higher: false), figure("writeSpeed", 51, 49, 53, higher: true),
                                   figure("watts", 46, 45, 47, higher: false)], noisy: ["Hot."])
        let comparison = LabMath.compare(a, b)
        equal(comparison.rows.first { $0.key == "firstToken" }?.verdict, "better", "faster first token")
        equal(comparison.rows.first { $0.key == "writeSpeed" }?.verdict, "same", "within the spread: no real difference")
        equal(comparison.rows.first { $0.key == "watts" }?.verdict, "worse", "more power")
        expect(abs((comparison.rows.first { $0.key == "firstToken" }?.change ?? 0) + 0.4) < 1e-9, "change as a share of A")
        expect(comparison.warnings.contains { $0.contains("not the answers") }, "model changed: quality warning")
        expect(comparison.warnings.contains { $0.hasPrefix("Run B may be off") }, "noisy run named")
        equal(comparison.headline, "Mixed: B is better on 1 figure and worse on 1.", "headline")
        let same = LabMath.compare(a, a)
        expect(same.warnings.isEmpty && same.headline.hasPrefix("No real difference"), "a run against itself")

        labExperiments()
        labProfiles()
        labChoices()
    }

    /// Another machine's server, as the lab reaches it: at that machine's address, under its own place key.
    @MainActor static func labRemote() {
        var reported = StatusReport.Server(id: "omlx:8000:qwen3", engine: "oMLX", model: "qwen3-30b", host: "127.0.0.1", port: 8000, status: "online")
        reported.usableContext = 32_768
        reported.slots = 4
        let server = TuningLab.snapshot(FleetStore.RemoteCard(machine: "192.168.1.242:7733", machineName: "studio", server: reported))
        equal(server.host, "192.168.1.242", "a server the machine runs itself is at its address")
        equal(server.apiURL, "http://192.168.1.242:8000/v1", "requests go to that machine")
        equal(server.placeKey, "192.168.1.242:7733/omlx:8000:qwen3", "picked by machine and server")
        equal(server.machineName, "studio", "named by its machine")
        expect(server.isUp && server.usableContext == 32_768 && server.slots == 4, "settings the lab reads come along")
        reported.host = "10.0.0.5"
        equal(TuningLab.snapshot(FleetStore.RemoteCard(machine: "studio.local", machineName: "studio", server: reported)).host, "10.0.0.5",
              "a server it watches elsewhere keeps its own address")
        equal(TuningLab.snapshot(FleetStore.RemoteCard(machine: "studio.local", machineName: "studio", server: reported)).machine, "studio.local",
              "the machine it was added under")
        equal(TuningLab.machine(ofKey: "localhost:8000"), nil, "this machine's server")
        // A server added by another name of a connected machine is still on it: power is read there.
        expect(TuningLab.names("Mac-Studio.local", "Mac-Studio"), "its Bonjour name")
        expect(TuningLab.names("mac-studio.tail1234.ts.net", "Mac-Studio"), "its Tailscale name")
        expect(TuningLab.names("MAC-STUDIO", "mac-studio"), "case doesn't matter")
        expect(!TuningLab.names("studio-2.local", "studio"), "another machine")
        expect(!TuningLab.names("192.168.1.5", "192"), "an address is no name")
        expect(!TuningLab.names("fe80::1", "fe80"), "an IPv6 address is no name")
    }

    /// The long prompt's size and the number of requests at once, picked for a run; runs from before both read and
    /// shared the old way.
    static func labChoices() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // The long prompt picked, cut to fit the context where it is known.
        equal(LabShape.promptChoices, [4096, 16_384, 32_768, 65_536, 131_072, 262_144, 524_288], "4k to 512k")
        equal(LabShape.synthetic(context: nil, prompt: nil), LabShape.synthetic, "nothing picked: the usual sizes")
        equal(LabShape.synthetic(context: 131_072, prompt: 8000), LabShape.synthetic(context: 131_072), "8,000 picked: the usual sizes")
        equal(LabShape.synthetic(context: nil, prompt: 524_288).longPrompt, 524_288, "512k without a known context")
        equal(LabShape.synthetic(context: 262_144, prompt: 131_072).longPrompt, 131_072, "128k inside a 256k context")
        let cut = LabShape.synthetic(context: 131_072, prompt: 524_288)
        equal(cut.longPrompt, 131_072 - 16 - 6553, "512k cut to fit a 128k context, with room for the answer")
        expect(cut.note?.contains("cut to fit") == true, "the cut is said")
        equal(LabShape.synthetic(context: nil, prompt: 10).longPrompt, 500, "a tiny prompt raised to 500")
        expect(LabShape.synthetic(context: nil, prompt: 65_536) != LabShape.synthetic, "a different size is a different shape")

        // Requests at once: Full doubles up to the number picked, Quick sends that many only, 0 sends none.
        equal(LabMath.levels(mode: "full", concurrency: 4), [2, 4], "full, 4: two and four as before")
        equal(LabMath.levels(mode: "full", concurrency: 16), [2, 4, 8, 16], "full, 16")
        equal(LabMath.levels(mode: "full", concurrency: 2), [2], "full, 2")
        equal(LabMath.levels(mode: "full", concurrency: 12), [2, 4, 8, 12], "full, a number between")
        equal(LabMath.levels(mode: "quick", concurrency: 8), [8], "quick, 8")
        equal(LabMath.levels(mode: "full", concurrency: 0), [], "none")
        equal(LabMath.levels(mode: "quick", concurrency: 1000), [LabMath.mostAtOnce], "held to the most")
        equal(LabTest.atOnceTitle(8), "Eight at Once", "title in words")
        equal(LabTest.atOnceTitle(16), "16 at Once", "title in digits")

        // Runs from before: "two" and "four" read as the at-once test.
        let old = #"{"test":"four","samples":[],"figures":[],"failures":0}"#
        let read = try? JSONDecoder().decode(LabResult.self, from: Data(old.utf8))
        equal(read?.test, .atOnce, "four read as at once")
        equal(read?.together, 4, "four requests")
        equal(read?.title, "Four at Once", "its title")
        // Written so older versions still read it: "two" or "four", with the count beside.
        let eight = LabResult(test: .atOnce, count: 8, samples: [], figures: [], failures: 0)
        let written = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(eight))) as? [String: Any]
        equal(written?["test"] as? String, "four", "written as four for older versions")
        equal(written?["count"] as? Int, 8, "with its count")
        equal(written?["title"] as? String, "Eight at Once", "and title")
        let again = try? JSONDecoder().decode(LabResult.self, from: JSONEncoder().encode(eight))
        equal(again, eight, "read back the same")
        let short = try? JSONDecoder().decode(LabResult.self, from: JSONEncoder().encode(LabResult(test: .short, samples: [], figures: [], failures: 0)))
        equal(short?.test, .short, "other tests unchanged")
        equal(short?.count, nil, "no count")

        // Compared by how many were sent at once: four against four, eight on its own.
        func figure(_ median: Double) -> LabFigure {
            LabFigure(key: "throughput", title: "Throughput", unit: "tok/s", higherIsBetter: true, median: median, low: median, high: median,
                      count: 5, grade: "Timed")
        }
        func run(_ counts: [Int: Double]) -> LabRun {
            LabRun(started: t0, finished: t0, server: "localhost:8000", engine: "oMLX", model: "m", mode: "full", repeats: 5,
                   shape: .synthetic, noisy: [], power: "this machine",
                   results: counts.keys.sorted().map { LabResult(test: .atOnce, count: $0, samples: [], figures: [figure(counts[$0]!)], failures: 0) })
        }
        let before = run([2: 40, 4: 60]), after = run([2: 40, 4: 80, 8: 100])
        let comparison = LabMath.compare(before, after)
        equal(comparison.rows.map(\.testTitle), ["Two at Once", "Four at Once", "Eight at Once"], "matched by how many, fewest first")
        equal(comparison.rows.map(\.verdict), ["same", "better", "unknown"], "eight has nothing to compare with")
        expect(comparison.warnings.contains { $0.contains("2, 4 against 2, 4, 8") }, "different numbers at once warned")
        expect(LabMath.compare(before, before).warnings.isEmpty, "same numbers: no warning")

        // Profiles and advice read any number at once.
        let picked = LabProfiles.pick([before, after], share: 0.8, now: nil).first { $0.key == "throughput" }
        expect(picked?.why.contains("with 8 requests at once") == true, "best throughput at eight")
    }

    /// Guided experiments: the settings each run records, the one-change check, the way back to a run, and what
    /// to try next.
    static func labExperiments() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var server = ServerSnapshot(id: "llama:8080", engine: "llama.cpp", model: "qwen3-8b-q4", port: 8080, status: .online)
        server.usableContext = 65_536
        server.slots = 4
        server.version = "b6000"
        server.extras.figures = [EngineFigure(id: "Quantization", value: "Q4_K_M", help: ""), EngineFigure(id: "Fans", value: "40", help: "")]
        let read = LabSettings.read(server)
        equal(read.map(\.key), ["model", "context", "slots", "version", "quantization"], "settings read from the server, figures that name one")
        equal(read.first { $0.key == "context" }?.value, "65536", "context read")

        func run(_ at: Double, _ settings: [LabSetting], results: [LabResult] = [], noisy: [String] = []) -> LabRun {
            LabRun(started: t0.addingTimeInterval(at), finished: t0.addingTimeInterval(at + 60), server: "localhost:8080", engine: "llama.cpp",
                   model: "qwen3-8b-q4", mode: "full", repeats: 5, shape: .synthetic, noisy: noisy, power: "this machine", results: results,
                   settings: settings)
        }
        // A stated setting carries forward until you state it again; a read one wins over a stated one.
        let flash = LabSetting(key: "flashAttention", title: "Flash Attention", value: "on", source: "stated")
        let first = run(0, LabSettings.effective(read: read, stated: flash, earlier: []))
        let carried = LabSettings.effective(read: read, stated: nil, earlier: [first])
        expect(carried.contains(flash), "stated setting carried forward")
        let off = LabSetting(key: "flashAttention", title: "Flash Attention", value: "off", source: "stated")
        let turned = LabSettings.effective(read: read, stated: off, earlier: [first])
        equal(turned.filter { $0.key == "flashAttention" }.map(\.value), ["off"], "stated again replaces it")
        let ignored = LabSettings.effective(read: read, stated: LabSetting(key: "context", title: "Context Size", value: "8k", source: "stated"), earlier: [])
        equal(ignored.first { $0.key == "context" }?.value, "65536", "a read setting wins over a stated one")

        // The one-change check.
        equal(LabSettings.changes(from: first.settings ?? [], to: carried).count, 0, "nothing changed")
        let one = LabSettings.changes(from: first.settings ?? [], to: turned)
        equal(one.map(\.sentence), ["Flash Attention on → off"], "one change, in words")
        var smaller = server
        smaller.usableContext = 32_768
        let two = LabSettings.changes(from: first.settings ?? [], to: LabSettings.effective(read: LabSettings.read(smaller), stated: off, earlier: [first]))
        equal(two.count, 2, "two changes")
        let other = LabSettings.changes(from: carried, to: carried + [LabSetting(key: "other", title: "Something Else", value: "new driver", source: "stated")])
        equal(other.map(\.after), ["new driver"], "something else always counts")

        // The way back: what to set to return to the first run, against the server now.
        let back = LabSettings.recipe(back: first, now: LabSettings.effective(read: LabSettings.read(smaller), stated: off, earlier: [first]))
        equal(back.map(\.sentence).sorted(), ["Context Size 32768 → 65536", "Flash Attention off → on"], "recipe back to the first run")

        // Comparing runs names the settings that differ, and warns when more than one did.
        let comparison = LabMath.compare(first, run(100, LabSettings.effective(read: LabSettings.read(smaller), stated: off, earlier: [first])))
        equal(comparison.changes.count, 2, "settings that differ")
        expect(comparison.warnings.contains { $0.hasPrefix("2 settings differ") }, "several changes warned")

        // What to try next.
        func figure(_ key: String, _ median: Double) -> LabFigure {
            LabFigure(key: key, title: key, unit: "", higherIsBetter: true, median: median, low: median, high: median, count: 5, grade: "Timed")
        }
        let results = [LabResult(test: .warm, samples: [], figures: [figure("cached", 5)], failures: 0),
                       LabResult(test: .reply, samples: [], figures: [figure("writeSpeed", 20)], failures: 0),
                       LabResult(test: .atOnce, count: 2, samples: [], figures: [figure("throughput", 21)], failures: 0),
                       LabResult(test: .cold, samples: [], figures: [figure("readSpeed", 60)], failures: 0)]
        let traffic = (0..<20).map { _ in
            LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3-8b-q4", requests: 1, prompt: 6000, cached: 0, output: 100, at: t0)
        }
        let tried = LabAdvice.suggestions(run(0, read, results: results, noisy: ["The machine is on battery."]), settings: read, traffic: traffic)
        equal(tried.map(\.setting), ["none", "promptCache", "slots", "context", "flashAttention", "draft"], "suggestions, quiet machine first")
        equal(tried.first { $0.setting == "slots" }?.term, "--parallel (-np)", "named in llama.cpp's terms")
        expect(tried.first { $0.setting == "context" }?.why.contains("16,384") == true, "a smaller context sized from traffic")
        equal(LabAdvice.term("slots", engine: "Ollama"), "OLLAMA_NUM_PARALLEL", "Ollama's term")
        equal(LabAdvice.term("slots", engine: "oMLX"), nil, "no term guessed")
    }

    /// Profiles: the fastest response, the best throughput and the quietest acceptable run, and the Doctor's
    /// findings pointed at a lab experiment.
    static func labProfiles() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func figure(_ key: String, _ median: Double) -> LabFigure {
            LabFigure(key: key, title: key, unit: "", higherIsBetter: true, median: median, low: median, high: median, count: 5, grade: "Timed")
        }
        func run(_ id: String, first: Double, two: Double, four: Double?, write: Double, watts: Double, noisy: [String] = [],
                 slots: String = "4") -> LabRun {
            var results = [LabResult(test: .short, samples: [], figures: [figure("firstToken", first)], failures: 0),
                           LabResult(test: .atOnce, count: 2, samples: [], figures: [figure("throughput", two)], failures: 0),
                           LabResult(test: .reply, samples: [], figures: [figure("writeSpeed", write), figure("watts", watts)], failures: 0)]
            if let four { results.append(LabResult(test: .atOnce, count: 4, samples: [], figures: [figure("throughput", four)], failures: 0)) }
            var made = LabRun(started: t0, finished: t0.addingTimeInterval(60), server: "localhost:8080", engine: "llama.cpp",
                              model: "qwen3-8b-q4", mode: "full", repeats: 5, shape: .synthetic, noisy: noisy, power: "this machine",
                              results: results, settings: [LabSetting(key: "slots", title: "Parallel Slots", value: slots, source: "read")])
            made.id = id
            return made
        }
        let a = run("a", first: 0.30, two: 70, four: 90, write: 50, watts: 80, slots: "4")
        let b = run("b", first: 0.25, two: 60, four: 120, write: 45, watts: 60, noisy: ["The machine was hot."], slots: "8")
        let c = run("c", first: 0.40, two: 55, four: nil, write: 42, watts: 45, slots: "1")
        let d = run("d", first: 0.50, two: 40, four: nil, write: 30, watts: 30, slots: "1")
        equal(LabProfiles.pick([a], share: 0.8, now: nil).count, 0, "one run is not enough")
        let now = [LabSetting(key: "slots", title: "Parallel Slots", value: "1", source: "read")]
        let picked = LabProfiles.pick([a, b, c, d], share: 0.8, now: now)
        equal(picked.map(\.key), ["fastest", "throughput", "quietest"], "three profiles")
        equal(picked.map(\.run), ["a", "a", "c"], "clean runs win over a noisy one; quietest keeps 80% of the best writing")
        expect(picked[1].why.contains("90 tok/s in all with 4"), "throughput from four at once")
        equal(picked[0].recipe?.map(\.sentence), ["Parallel Slots 1 → 4"], "the way back to the fastest")
        equal(picked[2].recipe?.count, 0, "already set like the quietest")
        let looser = LabProfiles.pick([a, b, c, d], share: 0.5, now: now)
        equal(looser.last?.run, "d", "a looser share lets a slower, quieter run win")
        equal(LabProfiles.pick([b, run("e", first: 0.2, two: 10, four: nil, write: 5, watts: 9, noisy: ["Busy."])], share: 0.8, now: nil).first?.run,
              "e", "all noisy: the noisy runs still count")
        equal(LabProfiles.share(3), LabProfiles.defaultShare, "out-of-range share ignored")

        equal(LabAdvice.setting(for: "queue"), "slots", "a queue is tested with slots")
        equal(LabAdvice.setting(for: "thermal"), nil, "heat is not a server setting")
    }
}
