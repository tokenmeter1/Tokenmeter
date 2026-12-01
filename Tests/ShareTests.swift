import Foundation

/// Share cards: machines shown by their hardware, models by their size when names are off, the port never on a
/// card, the Machine Room's scene with every id and private name taken out, and the leak check that finds this
/// machine's own names (but not "LM Studio" in a machine called studio).
extension Tests {
    static func share() {
        // Names and patterns.
        equal(SharePrivacy.hardware("AMD Ryzen 9 7950X · NVIDIA GeForce RTX 4090"), "Ryzen 9 7950X + RTX 4090", "hardware name")
        equal(SharePrivacy.hardware("Apple M3 Ultra"), "M3 Ultra", "Mac chip")
        equal(SharePrivacy.hardware(nil), "A machine", "no chip")
        equal(SharePrivacy.modelAlias("Qwen3-Coder-30B-A3B-Q4_K_M"), "a 30B model", "model by size")
        equal(SharePrivacy.modelAlias("llama3.3:70b"), "a 70B model", "Ollama tag size")
        equal(SharePrivacy.modelAlias("phi-4"), "a local model", "no size")

        let names = ["studio.local", "studio", "192.168.1.40", "tower", "my-own-client"]
        expect(SharePrivacy.leaks(in: "Runs on LM Studio and a Mac Studio", names: names).isEmpty, "product names are not leaks")
        equal(SharePrivacy.leaks(in: "Studio is hot", names: names), ["studio"], "a machine name is found")
        expect(SharePrivacy.leaks(in: "served from 10.0.0.7", names: []).contains("an IP address"), "any IPv4 is found")
        expect(SharePrivacy.leaks(in: "llama.cpp on box:8080", names: []).contains("a port"), "a port is found")
        expect(SharePrivacy.leaks(in: "/home/jay/models", names: []).contains("a folder"), "a home folder is found")
        expect(SharePrivacy.leaks(in: "nas.lan", names: []).contains("a local host name"), "a .lan name is found")
        expect(SharePrivacy.leaks(in: "Wide 16:9, 0.41 s, 1,180 tok/Wh, v0.11.0", names: []).isEmpty, "ratios and versions are not leaks")
        expect(SharePrivacy.leaks(in: "towering speed", names: ["tower"]).isEmpty, "a name inside a longer word is not a leak")
        equal(SharePrivacy.replaceWords("LM Studio on Studio · 97°", ["studio": "M3 Ultra"]), "LM Studio on M3 Ultra · 97°", "replace keeps products")
        equal(SharePrivacy.replaceWords("studio.local · 97°", ["studio.local": ""]), "97°", "a removed name leaves no dot")

        // Options.
        let plain = ShareOptions(query: { _ in nil })
        expect(!plain.shows("machineNames") && !plain.shows("requests") && plain.shows("modelNames"), "defaults: machine names off, models on")
        let ticked = ShareOptions(query: { $0 == "on" ? "machineNames,requests" : $0 == "off" ? "date" : nil })
        expect(ticked.shows("machineNames") && ticked.shows("requests") && !ticked.shows("date"), "on and off from the query")
        let viewer = ShareOptions(query: { $0 == "on" ? "machineNames,clientNames" : nil }, viewer: true)
        expect(!viewer.shows("machineNames") && !viewer.shows("clientNames"), "a viewer can't tick machine or client names")

        // Private names from the answers: known agents are not private, a client someone named is.
        let topology: [String: Any] = ["nodes": [["kind": "client", "title": "claude-code"], ["kind": "client", "title": "my-own-client"]],
                                       "frames": [["title": "tower · this PC"]]]
        let status: [String: Any] = [
            "host": "tower", "chip": "AMD Ryzen 9 7950X · NVIDIA GeForce RTX 4090",
            "system": ["memoryTotalGB": 64, "memoryAvailableGB": 24, "gpuPercent": 74, "powerWatts": 312.4],
            "totals": ["throughput": 121.7, "figures": ["generationTPS": ["grade": "calculated"]]],
            "servers": [["id": "llama:192.168.1.40:8080", "host": "192.168.1.40", "port": 8080, "engine": "llama.cpp", "version": "b6120",
                         "model": "Qwen3-Coder-30B-A3B-Q4_K_M", "status": "online", "generationTPS": 64.2, "promptTPS": 1840.0,
                         "tokensGenerated": 4_304_300, "requestsServed": 412, "cacheHitRate": 0.71,
                         "figures": ["generationTPS": ["grade": "measured"], "promptTPS": ["grade": "measured"]]]],
        ]
        let privateNames = SharePrivacy.privateNames(status: status, machines: nil, campus: nil, topology: topology, extra: ["jay"])
        expect(privateNames.contains("my-own-client") && !privateNames.contains("claude-code"), "own client names are private, products aren't")
        expect(privateNames.contains("tower") && privateNames.contains("192.168.1.40"), "host and server address are private")
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // A machine card.
        let machine = ShareCards.machine(report: status, name: "tower", options: plain, now: now, names: privateNames)
        equal(machine.subject, "Ryzen 9 7950X + RTX 4090", "machine shown by hardware")
        expect(machine.leaks.isEmpty, "machine card has no private names: \(machine.leaks)")
        expect(machine.figures.contains { $0.id == "perWattHour" && $0.grade == "calculated" }, "tokens per watt-hour worked out")
        expect(machine.marks.contains("measured") && machine.marks.contains("calculated"), "legend lists the grades used")
        expect(machine.date != nil && machine.width == 1600, "date on, wide by default")
        let named = ShareCards.machine(report: status, name: "tower", options: ticked, now: now, names: privateNames.filter { $0 != "tower" })
        equal(named.subject, "tower", "machine name when ticked")
        expect(named.date == nil, "date left out")
        let noPower = ShareCards.machine(report: status, name: nil, options: ShareOptions(off: ["power", "perWattHour"]), now: now, names: [])
        expect(!noPower.figures.contains { $0.id == "power" || $0.id == "perWattHour" }, "unticked figures leave the card")
        expect(noPower.fields.first { $0.id == "power" }?.on == false, "the box shows unticked")

        // A server card: no port, no address, requests off unless ticked.
        let servers = status["servers"] as? [[String: Any]] ?? []
        let server = ShareCards.server(servers[0], report: status, options: plain, now: now, names: privateNames)
        expect(server.leaks.isEmpty, "server card has no private names: \(server.leaks)")
        equal(server.chips.first, "llama.cpp b6120", "engine and version")
        expect(!server.figures.contains { $0.id == "requests" }, "requests off by default")
        expect(server.tiles.first?.grade == "measured", "speed keeps its grade")
        let hidden = ShareCards.server(servers[0], report: status, options: ShareOptions(off: ["modelNames"]), now: now, names: privateNames)
        equal(hidden.subject, "a 30B model", "model name left out")
        // If a private name slipped into the card the check would hold it back.
        var leaky = servers[0]
        leaky["version"] = "built on tower"
        expect(!ShareCards.server(leaky, report: status, options: plain, now: now, names: privateNames).leaks.isEmpty, "a slipped name is caught")

        // A speed card from the Performance answer.
        let performance: [String: Any] = ["range": "last30Days", "tokensPerWattHour": 35400,
                                          "models": [["name": "Qwen3-Coder-30B", "typicalWrite": 57.9, "typicalFirstToken": 0.48, "slowFirstToken": 3.7,
                                                      "typicalRead": 2010, "cacheRate": 0.79, "tokensPerWattHour": 41200]],
                                          "trend": [["day": "2026-11-01", "model": "Qwen3-Coder-30B", "speed": 55.0],
                                                    ["day": "2026-11-02", "model": "Qwen3-Coder-30B", "speed": 58.4]]]
        let speed = ShareCards.speed(performance: performance, model: nil, report: status, options: plain, now: now, names: privateNames)
        equal(speed.headline?.value, "57.9", "typical writing speed")
        equal(speed.series?.points.count, 2, "speed by day")
        equal(speed.span, "Over the last 30 days", "range said in words")
        expect(speed.chips.isEmpty, "no hardware on a speed card: the models may run elsewhere")
        expect(speed.leaks.isEmpty, "speed card has no private names")

        // The Machine Room: names become hardware, ids become tokens, tool parcels and Gizmo's bubble go.
        let campus: [String: Any] = [
            "campus": ["plots": [["name": "Forge", "chip": "AMD Ryzen 9 7950X3D · NVIDIA GeForce RTX 4090",
                                  "watts": ["value": 412]]],
                       "facilities": [["endpoint": "127.0.0.1:8080", "machine": "Forge", "throughput": ["value": 64], "active": ["value": 4],
                                       "waiting": ["value": 6]]]],
            "scene": ["plots": [["id": "here", "name": "This machine · Forge", "title": "FORGE", "sub": "This machine · 61° · 412 W",
                                 "detail": "RTX 4090 · 64 GB"]],
                      "buildings": [["id": "here|127.0.0.1:8080|llama.cpp", "plot": "here", "model": "Qwen3-Coder-30B", "engine": "llama.cpp",
                                     "line": "llama.cpp · 4/4 busy · 6 waiting · 64 tok/s", "caption": "Qwen3-Coder-30B on Forge"]],
                      "couriers": [["title": "read_file", "sub": "Forge → Studio"]],
                      "guide": ["route": [["say": "Forge's graphics card is 92% busy."]]],
                      "totals": [["figure": 1, "text": "machines online"]]],
        ]
        let roomNames = SharePrivacy.privateNames(status: status, machines: nil, campus: campus, topology: nil)
        let scene = RoomScrub.scene(campus, options: plain, replacements: RoomScrub.replacements(campus: campus, options: plain, names: roomNames))
        let plot = (scene["plots"] as? [[String: Any]])?.first ?? [:]
        equal(plot["name"] as? String, "Ryzen 9 7950X3D + RTX 4090", "plot named by hardware")
        equal(plot["title"] as? String, "RYZEN 9 7950X3D + RTX 4090", "plot title in capitals")
        equal(plot["sub"] as? String, "61° · 412 W", "no 'This machine' and no name in the line")
        let building = (scene["buildings"] as? [[String: Any]])?.first ?? [:]
        equal(building["plot"] as? String, plot["id"] as? String, "ids stay matched")
        expect((building["id"] as? String)?.contains("127.0.0.1") == false, "no address in an id")
        expect(scene["couriers"] == nil && scene["guide"] == nil, "tool parcels and Gizmo's bubble left out")
        let room = ShareCards.room(campus: campus, options: plain, now: now, names: roomNames, scene: scene)
        expect(room.leaks.isEmpty, "room card and scene have no private names: \(room.leaks)")
        equal(room.figures.first?.value, "64", "room throughput")
        let cool = RoomScrub.scene(campus, options: ShareOptions(off: ["power", "modelNames"]),
                                   replacements: RoomScrub.replacements(campus: campus, options: plain, names: roomNames))
        let coolPlot = (cool["plots"] as? [[String: Any]])?.first ?? [:]
        equal(coolPlot["sub"] as? String, "", "power and temperature left out")
        let coolBuilding = (cool["buildings"] as? [[String: Any]])?.first ?? [:]
        equal(coolBuilding["model"] as? String, "a 30B model", "model by size in the scene")
        expect(!((coolBuilding["caption"] as? String) ?? "").contains("Qwen3"), "model name out of captions too")

        // Usage over a range: the top tiles, tokens by day, the models by size when names are off.
        let today = ShareCards.dayKey(now)
        let yesterday = ShareCards.dayKey(now.addingTimeInterval(-86_400))
        let longAgo = ShareCards.dayKey(now.addingTimeInterval(-90 * 86_400))
        let usageAnswer: [String: Any] = ["streak": 2, "days": [
            today: ["prompt": 900_000, "output": 100_000, "cached": 450_000, "requests": 40, "models": ["Qwen3-Coder-30B": 1_000_000],
                    "clients": ["my-own-client": 1_000_000]],
            yesterday: ["prompt": 300_000, "output": 50_000, "cached": 0, "requests": 10, "models": ["Qwen3-Coder-30B": 350_000]],
            longAgo: ["prompt": 5_050_000, "output": 1_000_000, "requests": 300],
        ]]
        let week = ShareCards.usage(usageAnswer, range: "last7Days", report: status, options: plain, now: now, names: privateNames)
        equal(week.tiles.first { $0.id == "tokens" }?.value, "1.4M", "tokens in the range only")
        equal(week.tiles.first { $0.id == "usageRequests" }?.value, "50", "requests shown")
        equal(week.tiles.first { $0.id == "cache" }?.value, "38%", "prompt cache share")
        equal(week.tiles.first { $0.id == "streak" }?.value, "2 days", "streak")
        equal(week.tiles.first { $0.id == "busiest" }?.value, "1M", "busiest day")
        equal(week.series?.highlight, 1, "busiest day drawn brighter")
        expect(week.leaks.isEmpty && !week.table.debugDescription.contains("my-own-client"), "no client names: \(week.leaks)")
        let allTime = ShareCards.usage(usageAnswer, range: "all", report: nil, options: ShareOptions(off: ["modelNames", "busiest"]), now: now, names: [])
        equal(allTime.tiles.first { $0.id == "tokens" }?.value, "7.4M", "all time")
        equal(allTime.table?.rows.first?.first, "a 30B model", "model by size")
        equal(allTime.chips, ["Every machine"], "the whole mesh's counts")
        expect(!allTime.tiles.contains { $0.id == "busiest" }, "unticked tile leaves")

        // Cloud: on a cloud API and each model on its twin.
        let costs: [String: Any] = ["cost": 41.5, "model": ["name": "Claude Sonnet 5.5"], "twinsCost": 12.25,
                                    "twins": [["local": "Qwen3-Coder-30B", "twin": "Qwen3 Coder 30B A3B", "cost": 12.25, "estimated": false]]]
        let cloud = ShareCards.cloud(costs, range: "last30Days", report: status, options: plain, now: now, names: privateNames)
        equal(cloud.headline?.value, "$41.50", "API cost")
        equal(cloud.headline?.label, "on Claude Sonnet 5.5", "cloud model named")
        equal(cloud.table?.rows.first, ["Qwen3-Coder-30B", "Qwen3 Coder 30B A3B", "$12.25"], "model by model")
        expect(cloud.leaks.isEmpty, "cloud card clean")

        // Gizmo: input and output today and lifetime; gold left off unless ticked.
        let gizmoAnswer: [String: Any] = ["stage": 2, "mood": "busy", "wearing": ["Hi-Vis Vest"], "speech": "Busy day!",
                                          "heroDetail": "Stage 3 of 4 · Token Wrangler · wearing the Hi-Vis Vest", "streakTitle": "5-day streak",
                                          "stars": "312 stars lifetime",
                                          "tiles": [["title": "INPUT TODAY", "value": "1,204,000", "detail": "120 blue stars"],
                                                    ["title": "OUTPUT TODAY", "value": "88,100", "detail": "8 purple stars"],
                                                    ["title": "GOLD TODAY", "value": "12", "detail": ""],
                                                    ["title": "LIFETIME", "value": "48M", "detail": "300 gold"]]]
        let gizmoCard = ShareCards.gizmo(gizmoAnswer, options: plain, now: now, names: privateNames)
        equal(gizmoCard.tiles.map(\.id), ["inputToday", "outputToday", "lifetime"], "gold off by default")
        equal(gizmoCard.lines, ["“Busy day!”"], "what Gizmo says")
        equal(ShareCards.gizmoFigure(gizmoAnswer)["mood"] as? String, "busy", "figure for the picture")

        // The week in review: the last seven days only, the busiest model, tokens per watt-hour and Gizmo's level.
        var weekDays: [String: [String: Any]] = [:]
        for back in 0..<10 {
            let key = ShareCards.dayKey(Calendar.current.date(byAdding: .day, value: -back, to: now)!)
            weekDays[key] = ["prompt": 100_000, "output": back == 2 ? 350_000 : 50_000, "requests": 4,
                             "models": ["Qwen3-Coder-30B": back == 2 ? 400_000 : 100_000, "gemma-3-4b": 50_000]]
        }
        weekDays[ShareCards.dayKey(Calendar.current.date(byAdding: .day, value: -4, to: now)!)] = nil
        var levelled = gizmoAnswer
        levelled["levelDetail"] = "Level 5 · 48M of 60M · the Hi-Vis Vest"
        levelled["levelTitle"] = "Next level: Rack Whisperer"
        let review = ShareCards.week(usage: ["days": weekDays], performance: ["tokensPerWattHour": 1234.4], gizmo: levelled,
                                     report: status, options: plain, now: now, names: privateNames)
        equal(review.tiles.map(\.id), ["tokens", "perWattHour", "gizmoLevel"], "the figures of the week")
        equal(review.tiles[0].value, "1.2M", "six days of use within the seven, none older")
        equal(review.lines, ["Busiest model: Qwen3-Coder-30B, 900K tokens (75% of the week)"], "busiest model by tokens")
        equal(review.tiles[1].value, "1,234", "tokens per watt-hour")
        equal(review.tiles[2].value, "Level 5", "Gizmo's level")
        equal(review.tiles[2].detail, "Token Wrangler", "and its name")
        equal(review.series?.points.count, 7, "a bar for each of the seven days")
        equal(review.series?.points[2], 0, "a day without use keeps an empty bar")
        equal(review.series?.highlight, 4, "the busiest day drawn brighter")
        equal(review.span, "The last 7 days", "says what it covers")
        expect(review.leaks.isEmpty, "week card clean: \(review.leaks)")
        let bare = ShareCards.week(usage: [:], performance: [:], gizmo: ["levelTitle": "Top level: Datacenter Sage"], report: nil,
                                   options: ShareOptions(off: ["modelNames"]), now: now, names: [])
        equal(bare.tiles.map(\.id), ["tokens", "gizmoLevel"], "what isn't known is left off")
        equal(bare.tiles[1].value, "Top level", "top level")
        equal(bare.tiles[1].detail, "Datacenter Sage", "named")
        expect(bare.series == nil, "no chart without use")
        let aliased = ShareCards.week(usage: ["days": weekDays], performance: [:], gizmo: [:], report: status,
                                     options: ShareOptions(off: ["modelNames"]), now: now, names: [])
        expect(aliased.lines.first?.hasPrefix("Busiest model: a 30B model,") == true, "model by size when names are off: \(aliased.lines)")
        let without = ShareCards.week(usage: ["days": weekDays], performance: [:], gizmo: [:], report: status,
                                      options: ShareOptions(off: ["busiestModel"]), now: now, names: [])
        expect(without.lines.isEmpty, "unticked, the busiest model leaves")

        // The topology: known clients keep their name, the user's own become "Client 1", machines are numbered,
        // ports and ids gone, request counts off by default.
        func node(_ id: String, _ kind: String, _ title: String, _ detail: String) -> [String: Any] {
            ["id": id, "kind": kind, "title": title, "detail": detail, "tone": "", "dim": false, "x": 10.0, "y": 30.0, "width": 170.0]
        }
        let map: [String: Any] = [
            "nodes": [node("client|here|claude-code", "client", "claude-code", "12 requests"),
                      node("client|here|my-own-client", "client", "my-own-client", "on studio · 3 requests"),
                      node("proxy|here|9090", "proxy", "Engine Proxy", "port 9090"),
                      node("engine|here|localhost:8080", "engine", "llama.cpp", "port 8080 · 11 of 14 visible"),
                      node("model|here|localhost:8080|Qwen3-Coder-30B-A3B-Q4_K_M", "model", "Qwen3-Coder-30B-A3B-Q4_K_M",
                           "17.8 GB · prefill via studio")],
            "edges": [["from": "client|here|claude-code", "to": "proxy|here|9090", "grade": "timed", "label": "timed", "requests": 12],
                      ["from": "client|here|my-own-client", "to": "engine|here|localhost:8080", "grade": "reported",
                       "label": "named by the engine", "requests": 3],
                      ["from": "proxy|here|9090", "to": "engine|here|localhost:8080", "grade": "timed", "label": "timed", "requests": 12],
                      ["from": "engine|here|localhost:8080", "to": "model|here|localhost:8080|Qwen3-Coder-30B-A3B-Q4_K_M",
                       "grade": "reported", "label": "loaded", "requests": 0]],
            "frames": [["id": "here", "title": "tower · this PC", "y": 30.0, "height": 120.0, "dashed": false]],
            "height": 200.0, "window": "the last 24 hours"]
        let topologyNames = privateNames + ["studio"]
        let topologyCard = ShareCards.topology(map, options: plain, now: now, names: topologyNames)
        let shownMap = topologyCard.topology
        equal(shownMap?.nodes.map(\.title), ["claude-code", "Client 1", "Engine Proxy", "llama.cpp", "Qwen3-Coder-30B-A3B-Q4_K_M"],
              "known client kept, own client numbered")
        equal(shownMap?.nodes.map(\.detail), ["", "name hidden", "", "11 of 14 visible", "17.8 GB"], "no ports, counts or helper names")
        equal(shownMap?.frames.first?.title, "Machine 1 · this PC", "machine numbered")
        expect(shownMap?.edges.count == 4 && shownMap?.edges.allSatisfy { $0.requests == 0 && $0.from.hasPrefix("n") } == true,
               "lines kept with plain ids and no counts")
        expect(topologyCard.leaks.isEmpty, "topology card has no private names: \(topologyCard.leaks)")
        let counted = ShareCards.topology(map, options: ShareOptions(query: { $0 == "on" ? "requestCounts" : nil }), now: now, names: topologyNames)
        equal(counted.topology?.nodes.first?.detail, "12 requests", "request counts when ticked")

        // The Performance lens: each panel a box, memory and temperature off by default, unreported figures said.
        let campusAnswer: [String: Any] = [
            "campus": ["plots": [["name": "tower", "chip": "AMD Ryzen 9 7950X"]]],
            "scene": ["buildings": [["model": "Qwen3-Coder-30B-A3B-Q4_K_M"]]],
            "measures": ["panels": [
                ["id": "output", "title": "Output, tok/s", "bars": [["name": "Qwen3-Coder-30B-A3B-Q4_K_M", "share": 0.64, "text": "64"]]],
                ["id": "first", "title": "Time to first token, s", "bars": [["name": "Qwen3-Coder-30B-A3B-Q4_K_M", "share": -1, "text": "none timed"]]],
                ["id": "memory", "title": "Memory, GB", "bars": [["name": "Qwen3-Coder-30B-A3B-Q4_K_M", "share": 0.3, "text": "18"]]],
                ["id": "power", "title": "Power by machine, W", "bars": [["name": "tower", "share": 0.6, "text": "312"]]]]]]
        let performanceCard = ShareCards.performance(campus: campusAnswer, options: ShareOptions(query: { $0 == "off" ? "modelNames" : nil }),
                                                     now: now, names: privateNames)
        equal(performanceCard.panels.map(\.id), ["panelOutput", "panelFirst", "panelPower"], "memory off by default")
        equal(performanceCard.panels.first?.rows.first?.label, "a 30B model", "models by size when names are off")
        equal(performanceCard.panels[1].rows.first?.note, "none timed", "an unreported figure says so")
        equal(performanceCard.panels.last?.rows.first?.label, "Ryzen 9 7950X", "machine by its hardware")
        expect(performanceCard.leaks.isEmpty, "performance card has no private names: \(performanceCard.leaks)")

        // The Doctor's verdict: the finding's own words with the address, port and machine put plainly.
        let finding: [String: Any] = ["id": "thermal", "kind": "thermal", "severity": 2, "subject": "Qwen3-Coder-30B-A3B-Q4_K_M",
                                      "title": "tower is too hot and slowing itself down",
                                      "evidence": "97° on tower, llama.cpp on localhost:8080 fell from 64 to 41 tok/s; logs in /home/jay/llama.",
                                      "advice": "Give it more room to breathe. Hot machines clock down."]
        let doctorCard = ShareCards.doctor(finding, report: status, machineName: "tower", options: ShareOptions(query: { $0 == "off" ? "modelNames" : nil }),
                                           now: now, names: privateNames)
        equal(doctorCard.subject, "Ryzen 9 7950X + RTX 4090 is too hot and slowing itself down", "machine by its hardware")
        equal(doctorCard.lines, ["97° on Ryzen 9 7950X + RTX 4090, llama.cpp on a server fell from 64 to 41 tok/s; logs in a folder.",
                                 "What to try: Give it more room to breathe."], "evidence and the fix, scrubbed")
        expect(doctorCard.chips.contains("a 30B model"), "model by size")
        expect(doctorCard.leaks.isEmpty, "doctor card has no private names: \(doctorCard.leaks)")

        // The Machine Cup: the score from the rounds, machines by their hardware, the winner ticked.
        let battle: [String: Any] = ["machines": ["tower", "studio"], "headline": "tower leads 2 to 1",
                                     "rounds": [["title": "Cache", "values": ["71%", "54%"], "winner": 0],
                                                ["title": "Writing Speed", "values": ["38.0 tok/s", "143.0 tok/s"], "winner": 1],
                                                ["title": "Idle Time", "values": ["1.0 h a day", "4.0 h a day"], "winner": 0]]]
        let cupCard = ShareCards.cup(battle, hardware: ["tower": "AMD Ryzen 9 7950X", "studio": "Apple M3 Ultra"], options: plain, now: now,
                                     names: privateNames + ["studio"])
        equal(cupCard.headline?.value, "2 – 1", "score from the rounds")
        equal(cupCard.subject, "Ryzen 9 7950X vs M3 Ultra", "machines by their hardware")
        equal(cupCard.table?.rows[1], ["Cache", "71% ✓", "54%"], "the round's winner ticked")
        expect(cupCard.leaks.isEmpty, "cup card has no private names: \(cupCard.leaks)")

        // On Battery: tokens per watt-hour from the meter, the charge used, the day of the stretch.
        let unplugged = Date(timeIntervalSince1970: 1_764_000_000)
        let stretch = BatterySession(start: unplugged, end: unplugged.addingTimeInterval(7800), startPercent: 92, endPercent: 41,
                                     wattHours: 52, metered: true, requests: 140, prompt: 610_000, output: 156_000,
                                     models: ["Qwen3-Coder-30B-A3B-Q4_K_M": 120_000, "gemma-3-12b": 36_000])
        let batteryCard = ShareCards.battery(stretch, live: false, hardware: "Apple M4 Max", machineName: "tower", options: plain, names: privateNames)
        equal(batteryCard.headline?.value, "3,000", "tokens per watt-hour")
        equal(batteryCard.tiles.map(\.value), ["2 h 10 min", "156K", "51%"], "time, tokens and charge")
        equal(batteryCard.subject, "M4 Max", "machine by its hardware")
        expect(!batteryCard.figures.contains { $0.id == "requests" }, "requests off by default")
        equal(batteryCard.date, ShareCards.day(stretch.end), "the stretch's own day")
        expect(batteryCard.leaks.isEmpty, "battery card has no private names: \(batteryCard.leaks)")
        var unmetered = stretch
        unmetered.metered = false
        equal(ShareCards.battery(unmetered, live: true, hardware: nil, machineName: nil, options: plain, names: []).headline?.id, "hours",
              "no meter: the time leads")

        // Standard Run v1: only a run made exactly to the recipe is one, and the card names the recipe.
        func labFigure(_ key: String, _ median: Double, _ unit: String, _ grade: String = "Timed") -> LabFigure {
            LabFigure(key: key, title: key, unit: unit, higherIsBetter: true, median: median, low: median, high: median, count: 5, grade: grade)
        }
        let labResults = [LabResult(test: .short, samples: [], figures: [labFigure("firstToken", 0.21, "s")], failures: 0),
                          LabResult(test: .cold, samples: [], figures: [labFigure("readSpeed", 2410, "tok/s")], failures: 0),
                          LabResult(test: .warm, samples: [], figures: [labFigure("cached", 99, "%", "Measured")], failures: 0),
                          LabResult(test: .reply, samples: [], figures: [labFigure("writeSpeed", 61.4, "tok/s"),
                                                                         labFigure("perToken", 0.42, "J", "Averaged")], failures: 0),
                          LabResult(test: .atOnce, count: 2, samples: [], figures: [], failures: 0),
                          LabResult(test: .atOnce, count: 4, samples: [], figures: [labFigure("throughput", 168, "tok/s")], failures: 0)]
        var standardRun = LabRun(started: unplugged, finished: unplugged.addingTimeInterval(300), server: "localhost:8080", engine: "llama.cpp",
                                 model: "Qwen3-Coder-30B-A3B-Q4_K_M", mode: "full", repeats: 5, shape: .synthetic,
                                 noisy: ["The machine was busy at 192.168.1.40:8080."], results: labResults, concurrency: 4)
        equal(LabRecipe.of(standardRun), "standard-v1", "the full test as it starts is Standard Run v1")
        var quick = standardRun
        quick.mode = "quick"
        expect(LabRecipe.of(quick) == nil, "a quick run is not")
        var bigger = standardRun
        bigger.shape.longPrompt = 32_768
        expect(LabRecipe.of(bigger) == nil, "a longer prompt is not")
        var traffic = standardRun
        traffic.shape.basis = "traffic"
        expect(LabRecipe.of(traffic) == nil, "sizes from traffic are not")
        standardRun.recipe = LabRecipe.of(standardRun)
        let standardCard = ShareCards.standard(standardRun, hardware: "AMD Ryzen 9 7950X · NVIDIA GeForce RTX 4090", machineName: "tower",
                                               options: plain, names: privateNames)
        equal(standardCard.headline?.value, "61.4", "writing speed leads")
        equal(standardCard.tiles.map(\.id), ["firstToken", "readSpeed", "cached", "throughput"], "the other tests")
        expect(standardCard.chips.contains("Recipe standard-v1") && standardCard.chips.contains("Ryzen 9 7950X + RTX 4090"), "recipe and hardware")
        equal(standardCard.lines, ["May be off: The machine was busy at a server."], "noted, scrubbed")
        equal(standardCard.marks, ["measured", "timed", "averaged"], "grades kept")
        expect(standardCard.leaks.isEmpty, "standard card has no private names: \(standardCard.leaks)")

        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        // A friend's card: read strictly from a picture or a page, then set beside yours figure by figure.
        equal(ShareCompare.number("1,180"), 1180, "grouped number")
        equal(ShareCompare.number("156K"), 156_000, "compact number")
        equal(ShareCompare.number("0.21 s"), 0.21, "seconds")
        equal(ShareCompare.number("2 h 10 min"), 7800, "hours and minutes")
        equal(ShareCompare.number("99%"), 99, "percent")
        expect(ShareCompare.number("a 30B model") == nil, "words are not numbers")
        equal(ShareCompare.difference(id: "writeSpeed", mine: 38, theirs: 61, percent: false).0, "1.6× slower", "slower writer")
        equal(ShareCompare.difference(id: "firstToken", mine: 0.09, theirs: 0.18, percent: false).0, "2× faster", "less wait is faster")
        equal(ShareCompare.difference(id: "tokens", mine: 100, theirs: 102, percent: false).0, "about the same", "within 5%")
        equal(ShareCompare.difference(id: "cached", mine: 99, theirs: 87, percent: true).0, "12 points higher", "percent in points")
        var friendCard = standardCard
        friendCard.headline?.value = "38"
        friendCard.chips = ["M3 Ultra", "oMLX", "Recipe standard-v1"]
        friendCard.subject = "gemma-3-27b"
        let side = ShareCompare.compare(mine: standardCard, theirs: friendCard)
        expect(side.comparable, "same recipe: comparable")
        equal(side.rows.first?.difference, "1.6× faster", "your writing speed against theirs")
        equal(side.theirs, "Card · M3 Ultra · oMLX", "their side by its chips")
        expect(side.notes.contains { $0.hasPrefix("Different models") }, "different models said")
        var otherRecipe = friendCard
        otherRecipe.chips = ["M3 Ultra"]
        expect(!ShareCompare.compare(mine: standardCard, theirs: otherRecipe).comparable, "no recipe: not comparable")
        equal(ShareCompare.compare(mine: nil, theirs: friendCard).rows.first?.mine, "—", "nothing of yours yet")
        let friendJSON = try! JSONEncoder().encode(friendCard)
        let friendPNG = SharePNG.embed(png, card: friendJSON)
        equal(try? ShareReader.card(from: friendPNG).get().subject, "gemma-3-27b", "card read from a picture")
        let page = Data(("<html><head><script type=\"application/json\" id=\"tokenmeter-share\">" + String(decoding: friendJSON, as: UTF8.self)
                         + "</script></head><body></body></html>").utf8)
        equal(try? ShareReader.card(from: page).get().subject, "gemma-3-27b", "card read from a page")
        let escaped = String(decoding: friendJSON, as: UTF8.self).replacingOccurrences(of: "gemma-3-27b", with: "gemma\\u003c/script\\u003e")
        let escapedPage = Data(("<!doctype html><html><head><meta charset=utf-8><script type=\"application/json\" id=\"tokenmeter-share\">"
                                + escaped + "</script></head><body><img src=\"data:image/png;base64,AAAA\"></body></html>").utf8)
        equal(try? ShareReader.card(from: escapedPage).get().subject, "gemma</script>", "a page's escaped JSON read back whole")
        expect((try? ShareReader.card(from: png).get()) == nil, "a plain picture has no card")
        var flood = friendCard
        flood.subject = String(repeating: "x", count: 5000)
        flood.lines = Array(repeating: "line", count: 100)
        let trimmed = try? ShareReader.card(from: SharePNG.embed(png, card: try! JSONEncoder().encode(flood))).get()
        expect((trimmed?.subject.count ?? 0) <= ShareReader.longestText && (trimmed?.lines.count ?? 99) <= 8, "a hand-made card is cut short")
        expect(ShareReader.card(from: SharePNG.embed(png, card: Data(#"{"kind":"selfie"}"#.utf8))) == .failure(.unreadable), "not a card")

        // The picture carries its card, and a friend's Tokenmeter reads it back.
        let withCard = SharePNG.embed(png, card: Data(#"{"subject":"M3 Ultra · 97°"}"#.utf8))
        expect(withCard.count > png.count && withCard.starts(with: png.prefix(33)), "chunk after the header")
        let readBack = SharePNG.card(in: withCard).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        equal(readBack?["subject"] as? String, "M3 Ultra · 97°", "card read back from the picture")
        expect(SharePNG.card(in: png) == nil, "a plain picture carries no card")
        equal(SharePNG.crc32([UInt8]("IEND".utf8)), 0xAE42_6082, "PNG checksum")
    }
}
