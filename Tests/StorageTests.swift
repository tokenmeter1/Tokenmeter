import Foundation

/// Storage: how long each kind is kept, what an export writes, and a history copied for another machine.
extension Tests {
    private static func storageScratch(_ name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-storage-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func storage() {
        // The days kept stay within what can be set.
        for length in HistoryLength.allCases {
            let before = Prefs.defaults.object(forKey: length.key)
            defer { Prefs.defaults.set(before, forKey: length.key) }
            Prefs.defaults.removeObject(forKey: length.key)
            equal(length.days, length.standard, "\(length.rawValue) are kept the usual days until that is changed")
            length.set(10_000)
            equal(length.days, length.range.upperBound, "\(length.rawValue): more days than can be kept are the most")
            length.set(1)
            equal(length.days, length.range.lowerBound, "\(length.rawValue): fewer are the least")
            length.set(45)
            equal(length.days, 45, "\(length.rawValue): a number in between is kept as it is")
        }

        // A CSV field is quoted only when it has to be.
        equal(StorageExport.field("qwen3-coder-30b"), "qwen3-coder-30b", "a plain field is written as it is")
        equal(StorageExport.field("a, b"), "\"a, b\"", "one with a comma is quoted")
        equal(StorageExport.field("it said \"no\"\nand stopped"), "\"it said \"\"no\"\"\nand stopped\"", "quotes are doubled and a line break stays inside the quotes")

        // What is history, and so goes along in a copy.
        expect(Storage.isHistoryFile("usage.json") && Storage.isHistoryFile("room-history.jsonl") && Storage.isHistoryFile("usage.journal"),
               "usage and the Machine Room's recording are history")
        expect(!Storage.isHistoryFile("tokenmeter.db") && !Storage.isHistoryFile("cloud-prices.json") && !Storage.isHistoryFile("room-borrowed.jsonl")
               && !Storage.isHistoryFile("service.lock") && !Storage.isHistoryFile("requests.jsonl"),
               "the database, a cache, what other machines sent, a lock and the files of before 0.9.0 are not")

        let folder = storageScratch("from"), out = storageScratch("out"), other = storageScratch("other")
        defer { for each in [folder, out, other] { try? FileManager.default.removeItem(at: each) } }
        guard let database = try? Database.forTesting(folder) else { return expect(false, "a database opens in an empty folder") }
        var first = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3, the \"coder\"", requests: 1, prompt: 9000, cached: 7200,
                                  output: 412, at: Date(timeIntervalSince1970: 1_800_000_000))
        first.client = "pi"
        first.session = "s-1"
        let second = LoggedRequest(server: "studio:8000", engine: "oMLX", model: "gemma-3-27b", requests: 3, prompt: 52_000, cached: 0, output: 3100,
                                   at: Date(timeIntervalSince1970: 1_800_000_100))
        var reply = SavedReply(time: 1_800_000_050, agent: "oh-my-pi", session: "s-1", project: "/home/dev/shop", server: "127.0.0.1:8080", model: "m",
                               prompt: 900, cached: 700, output: 41, durationMs: 1100, ttftMs: 64, stop: "stop", error: nil)
        reply.toolCalls = ["c-1"]
        database.writeNow { connection in
            for row in [first, second] { try? RequestTable.table.add(row, to: connection) }
            try? ReplyTable.table.add(reply, to: connection)
        }

        // CSV: a heading, then a line a request, oldest first, the time readable.
        let csv = out.appendingPathComponent("requests.csv")
        let wrote = try? StorageExport.write(table: "requests", from: database, to: csv, csv: true)
        equal(wrote?.rows, 2, "both requests are written")
        let lines = (try? String(contentsOf: csv, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        equal(lines.count, 3, "a heading and a line a request")
        expect(lines.first?.hasPrefix("time,t,") == true, "the heading starts with the time, then the database's columns")
        expect(lines.dropFirst().first?.hasPrefix("2027-01-15T08:00:00Z,1800000000") == true, "a request's time is written as a date too: \(lines.dropFirst().first?.prefix(40) ?? "")")
        expect(lines.dropFirst().first?.contains("\"qwen3, the \"\"coder\"\"\"") == true, "a model's name with a comma and quotes is one field")
        equal(wrote?.bytes, (try? Data(contentsOf: csv))?.count, "the size told is the file's")

        // JSON: a line a row, nothing for what a row doesn't have.
        let json = out.appendingPathComponent("requests.jsonl")
        _ = try? StorageExport.write(table: "requests", from: database, to: json, csv: false)
        let objects = ((try? String(contentsOf: json, encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        equal(objects.count, 2, "two requests are two lines of JSON")
        equal(objects.first?["m"] as? String, "qwen3, the \"coder\"", "the model is under the short key the history files had")
        equal(objects.first?["o"] as? Int, 412, "and the output tokens are a number")
        expect(objects.first?["c"] != nil && objects.last?["c"] == nil, "a request with no client has no key for it")
        let replies = out.appendingPathComponent("replies.csv")
        equal((try? StorageExport.write(table: "replies", from: database, to: replies, csv: true))?.rows, 1, "the agents' lines are written the same way")
        expect((try? StorageExport.write(table: "notes; DROP TABLE requests", from: database, to: replies, csv: true)) == nil, "only requests and replies can be asked for")

        // A copy for another machine: the database as it is, the history files, and what it is.
        try? Data("{\"days\":[]}".utf8).write(to: folder.appendingPathComponent("usage.json"))
        try? Data("{}".utf8).write(to: folder.appendingPathComponent("cloud-prices.json"))
        let made = out.appendingPathComponent("copy")
        let copied = try? StorageExport.copy(database, to: made, now: Date(timeIntervalSince1970: 1_800_000_200))
        equal(copied?.files, 2, "the copy holds the database and the one history file, not the cache")
        let manifest = (try? Data(contentsOf: made.appendingPathComponent(StorageExport.manifestName))).flatMap { try? JSONDecoder().decode(StorageExport.Manifest.self, from: $0) }
        equal(manifest?.files ?? [], [Database.fileName, "usage.json"], "and says which files it holds")
        equal(manifest?.layout, Int(Database.layout), "and how its database is laid out")

        // Taken on a machine with a history of its own: that one is set aside, the copy is in place.
        try? Data("{\"days\":[1]}".utf8).write(to: other.appendingPathComponent("usage.json"))
        try? Data("mine".utf8).write(to: other.appendingPathComponent(Database.fileName))
        try? Data("key".utf8).write(to: other.appendingPathComponent("mesh.json.key"))
        let said = try? StorageExport.take(from: made, into: other)
        expect(said?.contains("is in place (2 files)") == true, "taking it says what was put in place: \(said ?? "nothing")")
        equal(try? String(contentsOf: other.appendingPathComponent(StorageExport.takenAside).appendingPathComponent(Database.fileName), encoding: .utf8), "mine",
              "what was there before is set aside")
        equal(try? String(contentsOf: other.appendingPathComponent("usage.json"), encoding: .utf8), "{\"days\":[]}", "the copied history file is in place")
        expect(FileManager.default.fileExists(atPath: other.appendingPathComponent("mesh.json.key").path), "what isn't history stays where it was")
        if let taken = try? Database.forTesting(other) {
            expect(taken.read { RequestTable.table.rows($0, "ORDER BY t, id") } == [first, second], "the requests are the ones copied")
            expect(taken.read { ReplyTable.table.rows($0, "ORDER BY t, id") } == [reply], "and so are the agents' lines")
        } else {
            expect(false, "the database taken opens")
        }

        // What isn't a copy, or is a later version's, is refused and nothing is touched.
        let empty = storageScratch("empty")
        defer { try? FileManager.default.removeItem(at: empty) }
        expect((try? StorageExport.take(from: empty, into: other)) == nil, "a folder that isn't a copy is refused")
        if var later = manifest {
            later.layout = Int(Database.layout) + 1
            later.version = "99.0.0"
            try? JSONEncoder().encode(later).write(to: made.appendingPathComponent(StorageExport.manifestName))
            var problem = ""
            do { _ = try StorageExport.take(from: made, into: other) } catch { problem = "\(error)" }
            expect(problem.contains("later than this"), "a copy from a later version is refused: \(problem)")
            expect(FileManager.default.fileExists(atPath: other.appendingPathComponent(Database.fileName).path), "and the history here stays")
            later.layout = Int(Database.layout)
            later.files.append("../../etc/passwd")
            try? JSONEncoder().encode(later).write(to: made.appendingPathComponent(StorageExport.manifestName))
            expect((try? StorageExport.take(from: made, into: other)) == nil, "a copy naming a file that isn't history is refused")
        }

        // The kinds, with what each holds.
        let kinds = Storage.kinds(in: folder, database: database, now: Date(timeIntervalSince1970: 1_800_000_300))
        equal(kinds.map(\.id), ["requests", "replies", "sessions", "machine", "room", "usage", "other"], "every kind is listed, the database's first")
        equal(kinds.first?.holds, "2 requests", "with what it holds in words")
        equal(kinds.first { $0.id == "replies" }?.holds, "1 line", "one is one")
        equal(kinds.first { $0.id == "usage" }?.bytes, 11, "and the size of its files")
        expect(kinds.first { $0.id == "other" }?.bytes == 2, "a file that belongs to no kind is counted with everything else")
    }
}
