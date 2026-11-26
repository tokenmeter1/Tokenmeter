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
        let topology: [String: Any] = ["nodes": [["kind": "client", "name": "claude-code", "machine": "here"],
                                                 ["kind": "client", "name": "my-own-client", "machine": "studio.local"]]]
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

        // The picture carries its card, and a friend's Tokenmeter reads it back.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let withCard = SharePNG.embed(png, card: Data(#"{"subject":"M3 Ultra · 97°"}"#.utf8))
        expect(withCard.count > png.count && withCard.starts(with: png.prefix(33)), "chunk after the header")
        let readBack = SharePNG.card(in: withCard).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        equal(readBack?["subject"] as? String, "M3 Ultra · 97°", "card read back from the picture")
        expect(SharePNG.card(in: png) == nil, "a plain picture carries no card")
        equal(SharePNG.crc32([UInt8]("IEND".utf8)), 0xAE42_6082, "PNG checksum")
    }
}
