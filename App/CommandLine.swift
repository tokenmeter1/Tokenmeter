import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The `tokenmeter` command: the app's own binary, run with arguments, asks the running app's status endpoint
/// and prints the answer instead of opening a window. Link it into your path to use it by name:
///
///     ln -s /Applications/Tokenmeter.app/Contents/MacOS/Tokenmeter /usr/local/bin/tokenmeter
///
///     tokenmeter status            the machine, then a line per server
///     tokenmeter status --json     the status JSON
///     tokenmeter tps               tokens per second now, as a bare number (for a status bar)
///     tokenmeter metrics           the Prometheus text
///     tokenmeter mcp               an MCP server on standard input and output, for coding agents (`MCPBridge`)
///
/// `--host <name>` asks another machine's Tokenmeter and `--port <n>` another port.
enum CommandLineTool {
    static let commands = ["status", "tps", "metrics", "mcp", "mesh", "join", "update", "alerts", "targets", "spend", "bench", "storage", "tools", "mcp-wrap", "version", "--version", "help", "--help", "-h"]

    /// Whether these arguments are a command rather than a normal launch of the app.
    static func handles(_ arguments: [String]) -> Bool {
        arguments.count > 1 && commands.contains(arguments[1])
    }

    static let usage = """
    usage: tokenmeter <command> [--host <name>] [--port <n>]

      status [--json]   the machine, then a line per server (or the status JSON)
      tps               tokens per second now, as a bare number
      metrics           the figures in the Prometheus text format
      mcp               an MCP server on standard input and output, for coding agents
      mcp-wrap --name <server> -- <command…>   start an MCP server that is a local command and time its tool calls
      version           this Tokenmeter's version and what kind of machine it was built for
      mesh              the machines this one shares with, and the ones asking to join
      mesh allow <name>      let a machine that asks in      mesh not-now <name>   ask me later
      mesh ignore <name>     put its request away            mesh remove <name>    take a member out
      mesh add <address>     add the machine at an address   join <address>        ask the mesh there to let this one in
      update                 this machine's version, a later one if there is, and the mesh's machines
      update check           look for a later version now     update install [--all]   install it here, or on every machine
      update back            go back to the version before    update set <check|source|action> <value>
      mesh install <user@machine>   put Tokenmeter's service on another machine over SSH and add it
      mesh install           the machines known here           mesh offer   a command to paste on the other machine
      alerts                 which alerts are on, where they go, the rate limit and the machine that sends them
      alerts on|off <alert|all>   switch an alert (server-down, memory-pressure, swap-growth, too-hot, disk-full,
                             machine-offline, insights, forecasts)
      alerts rate <n> <minutes>   at most n alerts every so many minutes (alerts rate off: no limit)
      alerts ntfy <address>  send alerts to a ntfy topic (alerts ntfy off: stop)    alerts test   send a test alert
      alerts log             the last alerts and what each channel answered
      alerts add email --server <smtp host> --from <address> --to <address,…> [--user <name>] [--smtp-port <n>]
                             [--security starttls|tls|none]   send alerts by email (asks for the password)
      alerts add webhook --url <address> [--format generic|slack|discord] [--sign yes]
      alerts add pushover --user <user key>    alerts add gotify --url <server>   (each asks for its token)
                             every add takes --name <name>, --min <critical|warning|info>, --quiet 23:00-07:00
      alerts remove <channel>     alerts test [<channel>]   test one channel, or ntfy
      alerts min <channel|ntfy> <critical|warning|info>     alerts quiet <channel|ntfy> <23:00-07:00|off>
      alerts heartbeat <address|off>   call a monitoring service's address (healthchecks.io …) every 5 minutes
      alerts … --machine <name>   the same for another machine of the mesh (but log)
      alerts copy            use this machine's channels, ntfy topic and rate limit on every machine of the mesh
      targets                the targets set here and on the mesh (first token, writing speed, whole request, success, up) and how each stands
      targets add <first-token|speed|whole|success|up> [<seconds or tok/s>] --server <host:port> [--model <name>]
                             [--percent 95] [--days 1|7|30]   targets normal <figure> --server … [--model …]
      targets remove <id>    targets alert <id> on|off
      targets … --machine <name|all>   on another machine of the mesh; all adds on every machine (server '*' = every server)
      spend [--hours 24] [--by key|model]   what each key (or model) spent and would cost in the cloud
      spend name <key> <name>              name a key ("key 3f9a2c1b" is the CI bot); an empty name forgets it
      spend cap <key> <dollars>            warn at 80% and 100% of a key's dollars a day (0 removes it)
      spend rules [--factor 2|3|5] [--floor 1] [--new-key 5] [--alert on|off]
      storage                what is kept on disk: each kind's size and days, and the files set aside
      storage keep <requests|replies> <days>      how long requests (7 to 365) or agent reports (7 to 90) are kept; older ones go at once
      storage export <requests|replies> [csv|json]   write them to a file in Downloads
      storage copy           copy the whole history into a folder in Downloads, for another machine
      storage take <folder>  put a copied history in place of this machine's (stop the service first)
      storage remove-old     delete the files set aside when the history moved into the database
      bench                  the standard runs kept here (stamped or Unofficial) and the servers a run can go against
      bench run [--server <id or name>] [--recipe core-v2] [--anyway] [--note <text>]
                             a standard run: waits for a quiet machine (--anyway starts now, Unofficial), then follows it
      bench show <id>        bench stop             bench export <id> [<file>]   bench check <file.tmbench>
      bench compare <id> <id>     bench delete <id>
      mesh viewer            a code and QR code to pair a phone, tablet or browser that only reads
      mesh remove-viewer <name>   shut a viewer out of every machine of the mesh

    Reads the status endpoint of a running Tokenmeter (Settings › General › Status Endpoint).
    """

    /// Runs the command and returns the exit code.
    static func run(_ arguments: [String]) -> Int32 {
        let command = arguments[1]
        if ["help", "--help", "-h"].contains(command) { print(usage); return 0 }
        if ["version", "--version"].contains(command) { print(ServicePackage.line); return 0 }
        if command == "mcp-wrap" { return MCPWrap.run(Array(arguments.dropFirst(2))) }
        var host = "127.0.0.1", port = StatusReport.defaultPort, json = false
        var index = 2
        var words: [String] = []
        while index < arguments.count {
            switch arguments[index] {
            case let word where (command == "mesh" || command == "join" || command == "update" || command == "alerts" || command == "targets" || command == "spend" || command == "bench" || command == "storage") && !word.hasPrefix("--"): words.append(word)
            case "--anyway" where command == "bench": words.append("--anyway")
            case "--all" where command == "update": words.append("--all")
            // `alerts add …` takes its own options, each with a value (--server smtp.example.com).
            case let option where (command == "alerts" || command == "targets" || command == "spend" || command == "bench") && option.hasPrefix("--") && !["--json", "--host", "--port"].contains(option):
                guard index + 1 < arguments.count else { return fail("\(option) takes a value.") }
                words += [option, arguments[index + 1]]
                index += 1
            case "--json": json = true
            case "--host" where index + 1 < arguments.count: index += 1; host = arguments[index]
            case "--port" where index + 1 < arguments.count:
                index += 1
                guard let value = Int(arguments[index]), (1...65535).contains(value) else { return fail("--port takes a number from 1 to 65535.") }
                port = value
            default: return fail("Unknown option \(arguments[index]).\n\n\(usage)")
            }
            index += 1
        }
        if command == "mcp" { return MCPBridge(port: port).run() }
        if command == "mesh" || command == "join" { return mesh(command == "join" ? ["join"] + words : words, host: host, port: port, json: json) }
        if command == "update" { return update(words, host: host, port: port, json: json) }
        if command == "alerts" { return alerts(words, host: host, port: port, json: json) }
        if command == "targets" { return targets(words, host: host, port: port, json: json) }
        if command == "spend" { return spend(words, host: host, port: port, json: json) }
        if command == "bench" { return bench(words, host: host, port: port, json: json) }
        if command == "storage" { return storage(words, host: host, port: port, json: json) }
        if command == "tools" {
            let (code, data) = send(host: host, port: port, path: "/tools", body: nil)
            guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200, let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return fail(code == 404 ? "The Tokenmeter at \(host):\(port) is from before MCP servers were listed." : String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            print(json ? String(decoding: data, as: UTF8.self) : toolsText(answer))
            return 0
        }
        let path = command == "metrics" ? "/metrics" : "/status"
        guard let data = fetch(host: host, port: port, path: path) else {
            return fail("No answer from Tokenmeter at \(host):\(port). Is it running, with the status endpoint switched on in Settings › General?")
        }
        if command == "metrics" {
            print(String(decoding: data, as: UTF8.self), terminator: "")
            return 0
        }
        guard let report = try? StatusReport.decoder.decode(StatusReport.self, from: data) else {
            return fail("\(host):\(port) answered, but not with Tokenmeter's status.")
        }
        switch command {
        case "tps": print(String(format: "%.1f", report.totals.throughput))
        default: print(json ? String(decoding: report.json(pretty: true), as: UTF8.self) : report.text(), terminator: json ? "\n" : "")
        }
        return 0
    }

    /// `tokenmeter mesh …` and `tokenmeter join <address>`: shows this machine's mesh, or decides something in it.
    private static func mesh(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        let keys = ["allow": "allow", "not-now": "notNow", "ignore": "ignore", "reconsider": "reconsider", "remove": "remove",
                    "join": "join", "add": "add", "cancel": "cancel", "remove-viewer": "removeViewer"]
        if words.first == "install" || words.first == "offer" { return install(words, host: host, port: port, json: json) }
        var body: Data?
        if words.first == "viewer" {
            guard words.count == 1 else { return fail("Say just: tokenmeter mesh viewer") }
            body = try? JSONSerialization.data(withJSONObject: ["viewerCode": true])
        } else if let verb = words.first, verb != "list" {
            guard let key = keys[verb], words.count == 2 else {
                return fail("Say what and which: tokenmeter mesh allow <name>, not-now, ignore, reconsider, remove <name>, add <address>, cancel <address>, or tokenmeter join <address>.")
            }
            body = try? JSONSerialization.data(withJSONObject: [key: words[1]])
        }
        let (code, data) = send(host: host, port: port, path: "/mesh", body: body)
        guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
        guard code == 200 else {
            return fail(code == 404 ? "The Tokenmeter at \(host):\(port) is from before the mesh." : String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if json {
            print(String(decoding: data, as: UTF8.self))
            return 0
        }
        guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return fail("The answer couldn't be read.") }
        if words.first == "viewer" { return pairingText(answer) }
        print(meshText(answer), terminator: "")
        return 0
    }

    /// `tokenmeter mesh viewer`: the code, the link and its QR code, for a phone, tablet or browser to pair.
    private static func pairingText(_ answer: [String: Any]) -> Int32 {
        guard let pairing = answer["pairing"] as? [String: Any], let code = pairing["code"] as? String,
              let link = pairing["link"] as? String else { return fail("No code came back.") }
        if answer["open"] as? Bool == false {
            print("This machine keeps to itself, so no phone can reach it: turn \"Keep This Machine to Itself\" off in Settings first.\n")
        }
        print("Scan this with the phone's camera, or open the link and type the code. It works once, for 10 minutes.\n")
        if let picture = QRCode.terminal(link) { print(picture) }
        print("Link:  \(link)")
        print("Code:  \(code.prefix(3)) \(code.suffix(3))")
        let addresses = pairing["addresses"] as? [String] ?? []
        if !addresses.isEmpty { print("This machine answers at: \(addresses.joined(separator: ", "))") }
        if pairing["tailscale"] as? Bool != true {
            print("Tailscale isn't running here, so the link uses the local network: the phone must be on the same network.")
        }
        print("The viewer can read the mesh's pages and change nothing. Remove it with: tokenmeter mesh remove-viewer <name>")
        return 0
    }

    /// `tokenmeter update …`: shows how this machine and its mesh stand to the latest version, looks for one,
    /// installs it here or on every machine, goes back, or changes the mesh's update settings.
    private static func update(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        func read(_ body: [String: Any]?) -> (answer: [String: Any]?, raw: Data?, problem: String?) {
            let (code, data) = send(host: host, port: port, path: "/updates", body: body.flatMap { try? JSONSerialization.data(withJSONObject: $0) })
            guard let data, code != 0 else { return (nil, nil, "No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200 else {
                return (nil, nil, code == 404 ? "The Tokenmeter at \(host):\(port) is from before updates through the mesh."
                                             : String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], data, nil)
        }
        var body: [String: Any]?
        let all = words.contains("--all")
        let words = words.filter { $0 != "--all" }
        switch words.first {
        case nil, "status": break
        case "check": body = ["check": true]
        case "download": body = ["download": true]
        case "install": body = ["install": all ? "all" : "here"]
        case "back": body = ["back": true]
        case "set":
            let keys = ["check": "updateCheck", "source": "updateSource", "action": "updateAction"]
            guard words.count == 3, let key = keys[words[1]] else {
                return fail("Say what and how: tokenmeter update set check off|daily|twoDays, source releases|folder|both, or action tell|download|install.")
            }
            body = [key: words[2]]
        default:
            return fail("tokenmeter update takes check, download, install [--all], back or set.")
        }
        guard words.count <= (words.first == "set" ? 3 : 1) else { return fail("tokenmeter update \(words[0]) takes nothing more.") }
        let installing = words.first == "install"
        let asked = words.first == "install" || words.first == "back" ? read(nil).answer?["version"] as? String : nil
        if installing {
            // Looked first, so what is installed is the latest there is.
            _ = read(["check": true])
            for _ in 0..<240 {
                Thread.sleep(forTimeInterval: 0.5)
                guard let state = read(nil).answer?["state"] as? String, state == "checking" else { break }
            }
        }
        var result = read(body)
        // The service stops answering for a moment while the new program takes its place.
        guard var answer = result.answer else {
            if asked != nil, result.problem?.hasPrefix("No answer") == true { result = (["state": "installing"], nil, nil) } else { return fail(result.problem ?? "The answer couldn't be read.") }
            return follow(asked: asked, installing: installing, all: all, read: { read(nil).answer })
        }
        // Looking, fetching and installing take a while: the answer is read again until they are through.
        if ["check", "download"].contains(words.first ?? "") {
            for _ in 0..<240 where ["checking", "downloading"].contains(answer["state"] as? String ?? "") {
                Thread.sleep(forTimeInterval: 0.5)
                guard let next = read(nil).answer else { break }
                answer = next
            }
        }
        if asked != nil { return follow(asked: asked, installing: installing, all: all, read: { read(nil).answer }) }
        if json {
            print(String(decoding: (try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])) ?? Data(), as: UTF8.self))
            return 0
        }
        print(updateText(answer), terminator: "")
        return 0
    }

    /// After `update install` or `update back`: waits for the service to come back as another version, or to say
    /// what stopped it.
    private static func follow(asked: String?, installing: Bool, all: Bool, read: () -> [String: Any]?) -> Int32 {
        for _ in 0..<360 {
            Thread.sleep(forTimeInterval: 0.5)
            guard let answer = read() else { continue }
            let version = answer["version"] as? String ?? "", state = answer["state"] as? String ?? ""
            if version != asked, !version.isEmpty {
                print(installing ? "Tokenmeter \(version) is installed and running here." : "Back on Tokenmeter \(version).")
                if all { print("The other machines of the mesh were told to install it; tokenmeter update shows how they stand.") }
                return 0
            }
            if ["installing", "downloading", "checking"].contains(state) { continue }
            let problem = answer["problem"] as? String ?? ""
            if !problem.isEmpty { return fail(problem) }
            if all, installing, (answer["available"] as? String ?? "").isEmpty {
                print("This machine is up to date; the other machines of the mesh were told to install Tokenmeter \(version).")
                return 0
            }
        }
        return fail("The service didn't come back as another version. Its log says more.")
    }

    /// `GET /updates` as lines of text.
    /// `tokenmeter tools`: the MCP servers the agents named, and where each runs.
    static func toolsText(_ answer: [String: Any]) -> String {
        let servers = answer["servers"] as? [[String: Any]] ?? []
        let hosted = answer["hosted"] as? [[String: Any]] ?? []
        if servers.isEmpty && hosted.isEmpty {
            return "No coding agent has sent its MCP servers yet. A reporter sends them when the agent starts a task; see the Agents page."
        }
        var lines: [String] = []
        if !servers.isEmpty {
            lines.append("MCP servers the agents use:")
            for server in servers {
                let agents = (server["agents"] as? [String] ?? []).joined(separator: ", ")
                lines.append("  \(server["name"] as? String ?? "")  \(server["detail"] as? String ?? "")\(agents.isEmpty ? "" : "  (\(agents))")")
                if let split = server["split"] as? String, !split.isEmpty { lines.append("      \(split)") }
            }
        }
        if !hosted.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append("On this machine, for agents on other machines:")
            for server in hosted {
                lines.append("  \(server["name"] as? String ?? "")  port \(server["port"] as? Int ?? 0) · \(server["detail"] as? String ?? "")  (asked by \(server["by"] as? String ?? ""))")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func updateText(_ answer: [String: Any]) -> String {
        func text(_ key: String) -> String { answer[key] as? String ?? "" }
        var lines = ["Tokenmeter \(text("version")) (\(text("platform")))"]
        switch text("state") {
        case "available": lines.append("Tokenmeter \(text("available")) is available from \(text("from")). Install it with: tokenmeter update install")
        case "downloaded": lines.append("Tokenmeter \(text("available")) is here, from \(text("from")). Install it with: tokenmeter update install (--all for every machine)")
        case "current": lines.append((answer["lastCheck"] as? Double ?? 0) > 0 ? "No later version was found." : "Not looked for a later version yet: tokenmeter update check")
        default: lines.append("\(text("state").capitalized) Tokenmeter \(text("available"))…")
        }
        if !text("problem").isEmpty { lines.append(text("problem")) }
        if !text("managed").isEmpty { lines.append(text("managed")) }
        if !text("previous").isEmpty { lines.append("Tokenmeter \(text("previous")) ran before and is kept: tokenmeter update back") }
        let members = answer["members"] as? [[String: Any]] ?? []
        if members.count > 1 {
            lines.append("")
            lines.append("In the mesh:")
            for member in members {
                var notes = [member["version"] as? String ?? ""]
                if member["me"] as? Bool == true { notes.append("this machine") }
                switch member["standing"] as? String {
                case "older": notes.append("behind")
                case "newer": notes.append("ahead of this machine")
                default: break
                }
                if let phase = member["phase"] as? String, phase != "idle", !phase.isEmpty { notes.append(phase) }
                if let problem = member["problem"] as? String, !problem.isEmpty { notes.append(problem) }
                lines.append("  \(member["name"] as? String ?? "")  (\(notes.joined(separator: ", ")))")
            }
        }
        let checks = ["off": "never by itself", "daily": "every day", "twoDays": "every two days"]
        let sources = ["releases": "the releases", "folder": "the updates folder (\(text("folder")))", "both": "the updates folder (\(text("folder"))) and the releases"]
        let actions = ["tell": "say so", "download": "fetch it and say so", "install": "install it on every machine"]
        lines.append("")
        lines.append("The mesh looks \(checks[text("check")] ?? text("check")), in \(sources[text("source")] ?? text("source")) and at its other machines, and when it finds a later version: \(actions[text("action")] ?? text("action")).")
        return lines.joined(separator: "\n") + "\n"
    }

    /// `tokenmeter mesh install [<machine>]` and `tokenmeter mesh offer`: puts Tokenmeter's service on another
    /// machine over SSH and follows the install, lists the machines known here, or prints the command to paste
    /// on a machine SSH can't get in to.
    private static func install(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        guard words.count <= (words[0] == "offer" ? 1 : 2) else { return fail("Say one machine: tokenmeter mesh install user@machine") }
        var body: Data?
        if words[0] == "offer" { body = try? JSONSerialization.data(withJSONObject: ["offer": true]) }
        if words.count == 2 { body = try? JSONSerialization.data(withJSONObject: ["host": words[1]]) }
        func read(_ body: Data?) -> (answer: [String: Any]?, raw: Data?, problem: String?) {
            let (code, data) = send(host: host, port: port, path: "/mesh/install", body: body)
            guard let data, code != 0 else { return (nil, nil, "No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200 else {
                return (nil, nil, code == 404 ? "The Tokenmeter at \(host):\(port) is from before installing on other machines."
                                             : String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], data, nil)
        }
        let first = read(body)
        guard var answer = first.answer else { return fail(first.problem ?? "The answer couldn't be read.") }
        if words[0] == "offer" {
            if json { print(String(decoding: first.raw ?? Data(), as: UTF8.self)); return 0 }
            print("Paste this on the other machine within half an hour, then allow it here (tokenmeter mesh allow <name>):\n")
            print("  \(answer["command"] as? String ?? "")")
            return 0
        }
        guard words.count == 2 else {
            if json { print(String(decoding: first.raw ?? Data(), as: UTF8.self)); return 0 }
            print(installText(answer), terminator: "")
            return 0
        }
        // The install runs in the service; its steps are printed as they go.
        var said = 0
        while true {
            guard let job = (answer["jobs"] as? [[String: Any]])?.first(where: { RemoteInstall.target($0["target"] as? String ?? "") == RemoteInstall.target(words[1]) }) else {
                return fail("The service lost track of the install.")
            }
            let steps = (job["steps"] as? [[String: Any]] ?? []).filter { ["done", "failed"].contains($0["state"] as? String ?? "") }
            for step in steps.dropFirst(said) {
                let detail = step["detail"] as? String ?? ""
                print("\(step["state"] as? String == "done" ? "✓" : "✗") \(step["title"] as? String ?? "")\(detail.isEmpty ? "" : "  (\(detail))")")
            }
            said = max(said, steps.count)
            switch job["state"] as? String {
            case "done":
                print("Tokenmeter's service runs on \(words[1]) and is in this mesh.")
                return 0
            case "failed":
                fflush(stdout)
                let log = job["log"] as? String ?? ""
                return fail((job["problem"] as? String ?? "The install stopped.") + (log.isEmpty ? "" : "\n\n" + log))
            default: break
            }
            Thread.sleep(forTimeInterval: 1)
            let next = read(nil)
            guard let fresh = next.answer else { return fail(next.problem ?? "The answer couldn't be read.") }
            answer = fresh
        }
    }

    /// Who Tokenmeter's service can be installed on from here, as lines of text.
    static func installText(_ answer: [String: Any]) -> String {
        var lines: [String] = []
        let candidates = answer["candidates"] as? [[String: Any]] ?? []
        if answer["ssh"] as? Bool == false {
            lines.append("This machine has no ssh, so it can't install on another from here.")
        } else if candidates.isEmpty {
            lines.append("No other machine is known here. Install on one with: tokenmeter mesh install user@machine")
        } else {
            lines.append("Machines known here  (install with: tokenmeter mesh install <machine>)")
            for row in candidates { lines.append("  \(row["target"] as? String ?? "")  (\(row["source"] as? String ?? ""))") }
        }
        let packages = answer["packages"] as? [String] ?? []
        if !packages.isEmpty {
            lines.append("")
            lines.append("This machine can install on \(packages.joined(separator: ", ")). For another kind, put its service package in ~/.tokenmeter/updates.")
        }
        lines.append("")
        lines.append("Where SSH can't get in from here: tokenmeter mesh offer prints a command to paste on the other machine.")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The mesh as lines of text: the members, then who asks to join, who was put away, and whom this machine asks.
    static func meshText(_ answer: [String: Any]) -> String {
        func rows(_ key: String) -> [[String: Any]] { answer[key] as? [[String: Any]] ?? [] }
        func text(_ row: [String: Any], _ key: String) -> String { row[key] as? String ?? "" }
        var lines: [String] = []
        let members = rows("members")
        lines.append(members.count == 1 ? "This machine is alone in its mesh." : "\(members.count) machines in the mesh:")
        for member in members {
            var notes: [String] = []
            if member["me"] as? Bool == true { notes.append("this machine") } else if member["online"] as? Bool == true {
                notes.append(text(member, "via").isEmpty ? "online" : "online through \(text(member, "via"))")
            } else {
                notes.append("not answering")
            }
            if !text(member, "address").isEmpty { notes.append(text(member, "address")) }
            notes.append(text(member, "version"))
            lines.append("  \(text(member, "name"))  (\(notes.joined(separator: ", ")))")
        }
        if answer["open"] as? Bool == false {
            lines.append("This machine keeps to itself: other machines can't reach it until \"Keep This Machine to Itself\" is off in Settings.")
        }
        for (key, title, hint) in [("requests", "Wants to join:", "tokenmeter mesh allow <name>, not-now or ignore"),
                                   ("later", "Asked, put away for now:", "tokenmeter mesh allow <name>"),
                                   ("ignored", "Ignored:", "tokenmeter mesh allow <name> lets it in after all")] where !rows(key).isEmpty {
            lines.append("")
            lines.append("\(title)  (\(hint))")
            for row in rows(key) { lines.append("  \(text(row, "name"))  (\(text(row, "address")), \(text(row, "version")), id \(text(row, "id").prefix(8)))") }
        }
        if !rows("asking").isEmpty {
            lines.append("")
            lines.append("Asked from here:")
            for row in rows("asking") {
                let name = text(row, "name").isEmpty ? text(row, "address") : "\(text(row, "name")) at \(text(row, "address"))"
                let state: String
                switch text(row, "state") {
                case "waiting": state = "waiting for someone there to allow it"
                case "old": state = "runs a Tokenmeter from before the mesh"
                default: state = text(row, "problem").isEmpty ? "no answer yet" : text(row, "problem").lowercased()
                }
                lines.append("  \(name)  (\(state))")
            }
        }
        if !rows("found").isEmpty {
            lines.append("")
            lines.append("Found on this network:  (tokenmeter mesh add <name>, or tokenmeter join <name> to ask to join its mesh)")
            for row in rows("found") {
                let size = row["members"] as? Int ?? 1
                lines.append("  \(text(row, "name"))  (\(text(row, "address")), \(text(row, "version")), \(size > 1 ? "in a mesh of \(size)" : "in no mesh"))")
            }
        }
        if !rows("viewers").isEmpty {
            lines.append("")
            lines.append("Viewers (read only):  (tokenmeter mesh viewer pairs another, tokenmeter mesh remove-viewer <name>)")
            for row in rows("viewers") {
                let seen = (row["seen"] as? Double).map { "last read here \(Self.ago($0))" } ?? "not seen here since the service started"
                lines.append("  \(text(row, "name"))  (paired on \(text(row, "pairedOn")), \(seen))")
            }
        }
        if let problem = answer["discoveryProblem"] as? String, !problem.isEmpty {
            lines.append("")
            lines.append(problem)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// "just now", "5 minutes ago", "3 hours ago" or "2 days ago".
    static func ago(_ time: Double, now: Double = Date().timeIntervalSince1970) -> String {
        let seconds = max(0, now - time)
        if seconds < 60 { return "just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) minutes ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) hours ago" }
        return "\(Int(seconds / 86_400)) days ago"
    }

    // MARK: Alerts

    /// The alerts' names on the command line, and their settings' keys.
    static let alertNames: [(name: String, key: String)] = [
        ("server-down", "alertServerDown"), ("memory-pressure", "alertMemoryPressure"), ("swap-growth", "alertSwapGrowth"),
        ("too-hot", "alertTooHot"), ("disk-full", "alertDiskFull"), ("machine-offline", "alertMachineOffline"),
        ("insights", "alertInsights"), ("forecasts", "alertForecasts")
    ]

    /// `tokenmeter alerts …`: shows the alerts and where they go, switches one, sets the rate limit or the ntfy
    /// topic, sends a test, or lists the last ones. Works on a machine with no screen (`install.sh --service-only`).
    private static func alerts(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        // `--machine <name>` reads and changes another member's alerts, through this machine.
        var words = words
        var machine: String?
        if let at = words.firstIndex(of: "--machine"), at + 1 < words.count {
            machine = words[at + 1]
            words.removeSubrange(at...(at + 1))
        }
        /// One of the alert routes ("settings", "channels" or "test"), here or on `machine`.
        func call(_ kind: String, _ body: [String: Any]?) -> (Int, Data?) {
            guard let machine else {
                let path = kind == "settings" ? "/settings" : kind == "channels" ? "/alerts/channels" : "/alerts/test"
                return send(host: host, port: port, path: path, body: body.flatMap { try? JSONSerialization.data(withJSONObject: $0) })
            }
            let asked: [String: Any] = ["machine": machine, "action": kind == "settings" && body == nil ? "get" : kind, "fields": body ?? [:]]
            return send(host: host, port: port, path: "/alerts/remote", body: try? JSONSerialization.data(withJSONObject: asked), timeout: 20)
        }
        func settings(_ body: [String: Any]?) -> (answer: [String: Any]?, problem: String?) {
            let (code, data) = call("settings", body)
            guard let data, code != 0 else { return (nil, "No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200, let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return (nil, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return (answer, nil)
        }
        let verb = words.first ?? "list"
        var change: [String: Any]?
        switch verb {
        case "list": break
        case "on", "off":
            guard words.count == 2 else { return fail("Say which: tokenmeter alerts \(verb) <alert>, or all. The alerts: " + alertNames.map(\.name).joined(separator: ", ")) }
            let picked = words[1] == "all" ? alertNames : alertNames.filter { $0.name == words[1].lowercased() }
            guard !picked.isEmpty else { return fail("No alert is called \(words[1]). The alerts: " + alertNames.map(\.name).joined(separator: ", ")) }
            change = Dictionary(uniqueKeysWithValues: picked.map { ($0.key, verb == "on") })
        case "rate":
            if words.count == 2, words[1] == "off" { change = ["alertRateMinutes": 0] }
            else if words.count == 3, let count = Int(words[1]), let minutes = Double(words[2]) { change = ["alertRateCount": count, "alertRateMinutes": minutes] }
            else { return fail("Say how many and over how many minutes: tokenmeter alerts rate 1 2 (the default), or tokenmeter alerts rate off.") }
        case "ntfy":
            guard words.count == 2 else { return fail("Say the topic's address: tokenmeter alerts ntfy https://ntfy.sh/your-topic, or tokenmeter alerts ntfy off.") }
            change = ["alertNtfyURL": words[1] == "off" ? "" : words[1]]
        case "test":
            let channel = words.count > 1 ? words[1] : "ntfy"
            func status(_ answer: [String: Any]?) -> String? {
                if channel.lowercased() == "ntfy" { return answer?["alertNtfyStatus"] as? String }
                let rows = answer?["alertChannels"] as? [[String: Any]] ?? []
                return rows.first { $0["id"] as? String == channel || ($0["name"] as? String)?.lowercased() == channel.lowercased() }?["status"] as? String
            }
            let before = status(settings(nil).answer)
            let (code, data) = call("test", channel.lowercased() == "ntfy" ? [:] : ["channel": channel])
            guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200 else { return fail(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }
            // What the channel said comes back with the settings a moment later (mail can take a while).
            for _ in 0..<(channel.lowercased() == "ntfy" ? 10 : 70) {
                Thread.sleep(forTimeInterval: 0.5)
                if let now = status(settings(nil).answer), now != before || channel.lowercased() == "ntfy" {
                    print(now)
                    return now.hasPrefix("Last try") ? 1 : 0
                }
            }
            print("Sent; no answer from \(channel) yet.")
            return 0
        case "add":
            guard words.count >= 2, let kind = AlertChannel.Kind(rawValue: words[1].lowercased()) else {
                return fail("Say which: tokenmeter alerts add email, webhook, pushover or gotify, with its options (tokenmeter help).")
            }
            var options: [String: String] = [:]
            var rest = words.dropFirst(2)
            while let option = rest.first {
                guard option.hasPrefix("--"), rest.count >= 2 else { return fail("Unknown: \(option). Options come as --name value.") }
                options[String(option.dropFirst(2))] = rest.dropFirst().first
                rest = rest.dropFirst(2)
            }
            let known: Set<String> = ["name", "min", "quiet", "url", "format", "user", "server", "smtp-port", "security", "from", "to", "sign"]
            if let unknown = options.keys.first(where: { !known.contains($0) }) { return fail("Unknown option --\(unknown).") }
            let quiet = options["quiet"].map(quietHours)
            if let quiet, quiet == nil { return fail("Quiet hours are two times: --quiet 23:00-07:00.") }
            var body: [String: Any] = ["action": "add", "kind": kind.rawValue]
            for (option, field) in [("name", "name"), ("min", "minSeverity"), ("url", "url"), ("format", "format"), ("user", "user"),
                                    ("server", "server"), ("security", "security"), ("from", "from")] {
                if let value = options[option] { body[field] = value }
            }
            if let quiet = quiet ?? nil { body["quietFrom"] = quiet.from; body["quietTo"] = quiet.to }
            if let to = options["to"] { body["to"] = to.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            if let text = options["smtp-port"] {
                guard let number = Int(text) else { return fail("--smtp-port takes a number.") }
                body["port"] = number
            }
            // The secret is asked for (or read from TOKENMETER_SECRET), never taken on the command line.
            switch kind {
            case .pushover: body["secret"] = secretInput("Pushover application API token: ")
            case .gotify: body["secret"] = secretInput("Gotify application token: ")
            case .email where options["user"] != nil: body["secret"] = secretInput("Password for \(options["user"] ?? "") at \(options["server"] ?? "the mail server"): ")
            case .webhook where ["yes", "true", "on"].contains(options["sign"]?.lowercased() ?? ""): body["secret"] = secretInput("Signing secret: ")
            default: break
            }
            return channelChange(body)
        case "remove":
            guard words.count == 2 else { return fail("Say which: tokenmeter alerts remove <channel>.") }
            return channelChange(["action": "remove", "id": words[1]])
        case "min":
            guard words.count == 3, AlertSeverity(rawValue: words[2].lowercased()) != nil else {
                return fail("Say the channel and its lowest severity: tokenmeter alerts min ntfy warning (critical, warning or info).")
            }
            return channelChange(["action": "update", "id": words[1], "minSeverity": words[2].lowercased()])
        case "quiet":
            guard words.count == 3 else { return fail("Say the channel and its quiet hours: tokenmeter alerts quiet ntfy 23:00-07:00, or off.") }
            if words[2] == "off" { return channelChange(["action": "update", "id": words[1], "quietFrom": "", "quietTo": ""]) }
            guard let quiet = quietHours(words[2]) else { return fail("Quiet hours are two times: 23:00-07:00.") }
            return channelChange(["action": "update", "id": words[1], "quietFrom": quiet.from, "quietTo": quiet.to])
        case "heartbeat":
            guard words.count == 2 else { return fail("Say the address: tokenmeter alerts heartbeat https://hc-ping.com/your-check, or off.") }
            change = [AlertHeartbeat.key: words[1] == "off" ? "" : words[1]]
        case "copy":
            // This machine's channels, ntfy topic and rate limit, secrets included (sealed), on every member.
            let (code, data) = send(host: host, port: port, path: "/alerts/copy", body: Data("{}".utf8), timeout: 60)
            guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200, let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return fail(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if json { print(String(decoding: data, as: UTF8.self)); return 0 }
            let machines = answer["machines"] as? [[String: Any]] ?? []
            for row in machines {
                let name = row["name"] as? String ?? ""
                print(row["done"] as? Bool == true ? "\(name): now uses this machine's channels." : "\(name): not copied. \(row["problem"] as? String ?? "")")
            }
            return machines.allSatisfy { $0["done"] as? Bool == true } ? 0 : 1
        case "log":
            guard machine == nil else { return fail("Each machine keeps its own log: run tokenmeter alerts log on it, or read its Settings › Alerts.") }
            guard let data = fetch(host: host, port: port, path: "/alerts/log?limit=40") else {
                return fail("No answer from Tokenmeter at \(host):\(port), or it is from before the alert log.")
            }
            if json { print(String(decoding: data, as: UTF8.self)); return 0 }
            guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return fail("The answer couldn't be read.") }
            print(alertLogText(answer), terminator: "")
            return 0
        default:
            return fail("Unknown: alerts \(verb). Say tokenmeter alerts, alerts on|off <alert>, rate, ntfy, add, remove, min, quiet, heartbeat, test, copy or log.")
        }
        func channelChange(_ body: [String: Any]) -> Int32 {
            let (code, data) = call("channels", body)
            guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200, let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return fail(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            print(alertsText(answer), terminator: "")
            return 0
        }
        let (answer, problem) = settings(change)
        guard let answer else { return fail(problem ?? "No answer.") }
        if json, let data = try? JSONSerialization.data(withJSONObject: answer, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
            return 0
        }
        print(alertsText(answer), terminator: "")
        return 0
    }

    // MARK: Targets

    /// `tokenmeter targets …`: lists the targets and how each stands, adds, removes, or suggests a value.
    private static func targets(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        var options: [String: String] = [:]
        var plain: [String] = []
        var index = 0
        while index < words.count {
            if words[index].hasPrefix("--"), index + 1 < words.count {
                options[String(words[index].dropFirst(2))] = words[index + 1]
                index += 2
            } else {
                plain.append(words[index])
                index += 1
            }
        }
        let figures: [String: ServiceTarget.Figure] = ["first-token": .firstToken, "ttft": .firstToken, "speed": .writeSpeed, "tps": .writeSpeed,
                                                       "whole": .wholeRequest, "total": .wholeRequest, "success": .success, "up": .up]
        func post(_ body: [String: Any]) -> Int32 {
            var body = body
            // --machine: a member of the mesh by name, or "all" (adding only) for this machine and every member.
            if let machine = options["machine"] { body["machine"] = machine }
            let (code, data) = send(host: host, port: port, path: "/targets", body: try? JSONSerialization.data(withJSONObject: body), timeout: 45)
            guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200, let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return fail(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            print(targetsText(answer), terminator: "")
            return 0
        }
        switch plain.first ?? "list" {
        case "list":
            guard let data = fetch(host: host, port: port, path: "/targets") else {
                return fail("No answer from Tokenmeter at \(host):\(port), or it is from before targets.")
            }
            if json { print(String(decoding: data, as: UTF8.self)); return 0 }
            guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return fail("The answer couldn't be read.") }
            print(targetsText(answer), terminator: "")
            return 0
        case "add":
            guard plain.count >= 2, let figure = figures[plain[1].lowercased()] else {
                return fail("Say the figure: tokenmeter targets add first-token 2 --server localhost:8080 --model qwen3 (or speed, whole, success, up).")
            }
            guard let server = options["server"] ?? (options["machine"]?.lowercased() == "all" ? "*" : nil) else {
                return fail("Say the server: --server localhost:8080, or --server '*' for every server (tokenmeter targets lists the ones seen).")
            }
            var body: [String: Any] = ["action": "add", "server": server, "figure": figure.rawValue,
                                       "percent": Double(options["percent"] ?? "") ?? (figure == .up ? 99.5 : figure == .success ? 99 : 95)]
            if let model = options["model"] { body["model"] = model }
            if let days = options["days"].flatMap(Double.init) { body["days"] = days }
            if figure.hasThreshold {
                guard plain.count >= 3, let value = Double(plain[2]) else {
                    return fail(figure == .writeSpeed ? "Say the speed: tokenmeter targets add speed 25 …" : "Say the seconds: tokenmeter targets add \(plain[1]) 2 …")
                }
                body["threshold"] = value
            }
            return post(body)
        case "remove":
            guard plain.count == 2 else { return fail("Say which: tokenmeter targets remove <id> (tokenmeter targets lists them).") }
            return post(["action": "remove", "id": plain[1]])
        case "alert":
            guard plain.count == 3, ["on", "off"].contains(plain[2]) else { return fail("Say tokenmeter targets alert <id> on, or off.") }
            return post(["action": "update", "id": plain[1], "alert": plain[2] == "on"])
        case "normal":
            guard plain.count == 2, let figure = figures[plain[1].lowercased()], let server = options["server"] else {
                return fail("Say tokenmeter targets normal first-token --server localhost:8080 [--model qwen3].")
            }
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~:")
            let query = "server=\(server.addingPercentEncoding(withAllowedCharacters: allowed) ?? server)&figure=\(figure.rawValue)"
                + (options["model"].map { "&model=" + ($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0) } ?? "")
                + (options["machine"].map { "&machine=" + ($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0) } ?? "")
            guard let data = fetch(host: host, port: port, path: "/targets/normal?" + query),
                  let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return fail("No answer.") }
            if let value = answer["value"] as? Double { print("\(ServiceTarget.number(value)) \(figure.unit). \(answer["why"] as? String ?? "")") }
            else { print(answer["why"] as? String ?? "No normal yet.") }
            return 0
        default:
            return fail("Unknown: targets \(plain[0]). Say tokenmeter targets, targets add, remove, alert or normal.")
        }
    }

    // MARK: Spend

    /// `tokenmeter spend …`: the cost ledger by key or model, or names a key.
    private static func spend(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        var options: [String: String] = [:]
        var plain: [String] = []
        var index = 0
        while index < words.count {
            if words[index].hasPrefix("--"), index + 1 < words.count {
                options[String(words[index].dropFirst(2))] = words[index + 1]
                index += 2
            } else {
                plain.append(words[index])
                index += 1
            }
        }
        var change: [String: Any]?
        switch plain.first {
        case "name":
            guard plain.count >= 2 else { return fail("Say tokenmeter spend name \"key 3f9a2c1b\" \"CI bot\".") }
            change = ["action": "name", "key": plain[1], "name": plain.dropFirst(2).joined(separator: " ")]
        case "cap":
            guard plain.count == 3, let dollars = Double(plain[2].replacingOccurrences(of: "$", with: "")) else {
                return fail("Say tokenmeter spend cap <key> <dollars a day> (0 removes it).")
            }
            change = ["action": "cap", "key": plain[1], "dollars": dollars]
        case "rules":
            var body: [String: Any] = ["action": "rules"]
            if let value = options["factor"].flatMap(Double.init) { body["factor"] = value }
            if let value = options["floor"].flatMap(Double.init) { body["floor"] = value }
            if let value = options["new-key"].flatMap(Double.init) { body["newKey"] = value }
            if let value = options["alert"] { body["alert"] = value == "on" }
            change = body
        default: break
        }
        if let body = change {
            let (code, data) = send(host: host, port: port, path: "/spend", body: try? JSONSerialization.data(withJSONObject: body))
            guard let data, code != 0 else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200, let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return fail(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            print(spendText(answer), terminator: "")
            return 0
        }
        guard plain.isEmpty else { return fail("Unknown: spend \(plain[0]). Say tokenmeter spend, spend name, spend cap or spend rules.") }
        let hours = Int(options["hours"] ?? "24") ?? 24
        let by = options["by"] == "model" ? "model" : "key"
        guard let data = fetch(host: host, port: port, path: "/spend?hours=\(hours)&by=\(by)") else {
            return fail("No answer from Tokenmeter at \(host):\(port), or it is from before the cost ledger.")
        }
        if json { print(String(decoding: data, as: UTF8.self)); return 0 }
        guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return fail("The answer couldn't be read.") }
        print(spendText(answer), terminator: "")
        return 0
    }

    /// The ledger as `tokenmeter spend` prints it: Spent (reported) and Would Cost (calculated) apart.
    static func spendText(_ answer: [String: Any]) -> String {
        func money(_ value: Any?) -> String { (value as? Double).map(dollars) ?? "–" }
        let hours = answer["hours"] as? Int ?? 24
        let byModel = answer["by"] as? String == "model"
        var lines = ["Spend on \(answer["machine"] as? String ?? "this machine") over the last \(hours == 1 ? "hour" : "\(hours) hours"), by \(byModel ? "model" : "key"):"]
        let rows = answer["rows"] as? [[String: Any]] ?? []
        if rows.isEmpty { lines.append("  Nothing yet.") }
        for row in rows {
            let name = (row["name"] as? String ?? "") + ((row["key"] as? String).flatMap { $0 == row["name"] as? String ? nil : " (\($0))" } ?? "")
            let tokens = (row["prompt"] as? Int ?? 0) + (row["output"] as? Int ?? 0)
            let with = (row["with"] as? [String] ?? []).prefix(3).joined(separator: ", ")
            lines.append("  \(name.padding(toLength: 28, withPad: " ", startingAt: 0))  spent \(money(row["spent"]).padding(toLength: 9, withPad: " ", startingAt: 0))"
                         + "  would cost \(money(row["wouldCost"]).padding(toLength: 9, withPad: " ", startingAt: 0))  \(row["requests"] as? Int ?? 0) requests, \(tokens) tokens"
                         + (with.isEmpty ? "" : "  (\(with))"))
        }
        lines.append("Total: spent \(money(answer["spent"])) (reported by the engines), would cost \(money(answer["wouldCost"])) (calculated).")
        for notice in answer["notices"] as? [[String: Any]] ?? [] {
            let severity = notice["severity"] as? String == "critical" ? "CRITICAL" : "Warning"
            lines.append("\(severity): \(notice["title"] as? String ?? ""). \(notice["text"] as? String ?? "")")
            let factors = (notice["factors"] as? [[String: Any]] ?? []).map { String(format: "%@ %.1f×", $0["name"] as? String ?? "", $0["factor"] as? Double ?? 0) }
            if !factors.isEmpty { lines.append("  " + factors.joined(separator: " · ")) }
            let more = (notice["details"] as? [String] ?? []) + [notice["who"] as? String].compactMap { $0 }
            if !more.isEmpty { lines.append("  " + more.joined(separator: "; ")) }
        }
        if let settings = answer["settings"] as? [String: Any] {
            let caps = (settings["caps"] as? [String: Double] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \(dollars($0.value)) a day" }
            lines.append(String(format: "Rules: a spike is %.0f× the usual and %@ above it; a new key over %@ in its first hour", settings["factor"] as? Double ?? 3,
                                dollars(settings["floor"] as? Double ?? 1), dollars(settings["newKey"] as? Double ?? 5))
                         + (caps.isEmpty ? "; no caps" : "; caps: " + caps.joined(separator: ", ")) + (settings["alert"] as? Bool == false ? "; not alerting." : "."))
        }
        if let priced = answer["priced"] as? String { lines.append(priced) }
        for change in answer["priceChanges"] as? [String] ?? [] { lines.append("Price change: " + change) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The targets as `tokenmeter targets` prints them.
    static func targetsText(_ answer: [String: Any]) -> String {
        let rows = answer["targets"] as? [[String: Any]] ?? []
        var lines = ["Targets on \(answer["machine"] as? String ?? "this machine"):"]
        if rows.isEmpty { lines.append("  None yet. Add one: tokenmeter targets add first-token 2 --server localhost:8080 --model <name>") }
        for row in rows {
            let state = (row["status"] as? [String: Any])?["state"] as? String ?? "nothing"
            let mark = ["burningFast": "BURNING FAST", "burningSteadily": "burning", "usedUp": "used up", "ok": "ok", "tooFew": "too few", "nothing": "–"][state] ?? state
            let place = (row["machine"] as? String).map { " on " + $0 } ?? ""
            lines.append("  \(row["id"] as? String ?? "")  \(mark.padding(toLength: 12, withPad: " ", startingAt: 0))  \(row["sentence"] as? String ?? "") (\(row["scope"] as? String ?? "")\(place))"
                         + (row["alert"] as? Bool == false ? ", no alert" : ""))
            lines.append("      " + (row["text"] as? String ?? ""))
        }
        let servers = answer["servers"] as? [[String: Any]] ?? []
        if !servers.isEmpty {
            lines.append("Servers seen here: " + servers.map { server in
                let models = server["models"] as? [String] ?? []
                return (server["server"] as? String ?? "") + (models.isEmpty ? "" : " (" + models.joined(separator: ", ") + ")")
            }.joined(separator: "; "))
        }
        // The other machines of the fleet: their servers, or why their targets can't be set from here.
        for machine in (answer["machines"] as? [[String: Any]] ?? []) where machine["here"] as? Bool != true {
            let servers = (machine["servers"] as? [[String: Any]] ?? []).compactMap { $0["server"] as? String }
            var line = "Servers on \(machine["name"] as? String ?? ""): " + (servers.isEmpty ? "none seen" : servers.joined(separator: ", "))
            if let note = machine["note"] as? String { line += ". " + note }
            lines.append(line)
        }
        for result in answer["results"] as? [String] ?? [] { lines.append(result) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// "23:00-07:00" as two times, or nil.
    static func quietHours(_ text: String) -> (from: String, to: String)? {
        let parts = text.split(separator: "-").map(String.init)
        guard parts.count == 2, AlertChannel.minutes(parts[0]) != nil, AlertChannel.minutes(parts[1]) != nil else { return nil }
        return (parts[0], parts[1])
    }

    /// A secret: TOKENMETER_SECRET when it is set (for scripts), else asked for without showing what is typed.
    private static func secretInput(_ prompt: String) -> String {
        if let secret = ProcessInfo.processInfo.environment["TOKENMETER_SECRET"], !secret.isEmpty { return secret }
        guard isatty(0) != 0 else { return readLine() ?? "" }
        #if os(Windows)
        print(prompt, terminator: "")
        return readLine() ?? ""
        #else
        guard let typed = getpass(prompt) else { return "" }
        return String(cString: typed)
        #endif
    }

    /// The alerts as `tokenmeter alerts` prints them.
    static func alertsText(_ answer: [String: Any]) -> String {
        var lines: [String] = []
        let width = alertNames.map(\.name.count).max() ?? 0
        for (name, key) in alertNames {
            let severity = AlertCenter.Key(rawValue: key)?.severity.label ?? ""
            lines.append("  " + (answer[key] as? Bool == true ? "on " : "off") + "  " + name.padding(toLength: width, withPad: " ", startingAt: 0) + "  " + severity)
        }
        let ntfy = answer["alertNtfyURL"] as? String ?? ""
        let channels = answer["alertChannels"] as? [[String: Any]] ?? []
        func rules(min: String?, from: String?, to: String?) -> String {
            var parts: [String] = []
            if let min, min != "info", let severity = AlertSeverity(rawValue: min) { parts.append(severity.label + " and up") }
            if let from, let to, !from.isEmpty, !to.isEmpty { parts.append("quiet \(from)-\(to) except Critical") }
            return parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
        }
        lines.append("")
        lines.append("Where they go: this machine's desktop" + (ntfy.isEmpty && channels.isEmpty ? " only" : ", and:"))
        if !ntfy.isEmpty {
            lines.append("  ntfy  \(ntfy)" + rules(min: answer["alertNtfyMinSeverity"] as? String, from: answer["alertNtfyQuietFrom"] as? String, to: answer["alertNtfyQuietTo"] as? String))
            if let status = answer["alertNtfyStatus"] as? String { lines.append("        \(status)") }
        }
        for channel in channels {
            let kind = AlertChannel.Kind(rawValue: channel["kind"] as? String ?? "")?.title ?? ""
            lines.append("  \(channel["name"] as? String ?? "")  \(kind): \(channel["summary"] as? String ?? "")"
                         + rules(min: channel["minSeverity"] as? String, from: channel["quietFrom"] as? String, to: channel["quietTo"] as? String))
            if let status = channel["status"] as? String { lines.append("        \(status)") }
        }
        if let heartbeat = answer["alertHeartbeatURL"] as? String, !heartbeat.isEmpty {
            lines.append("Heartbeat: \(URL(string: heartbeat)?.host ?? heartbeat) every 5 minutes" + ((answer["alertHeartbeatStatus"] as? String).map { ". \($0)" } ?? "."))
        }
        let count = answer["alertRateCount"] as? Int ?? AlertThrottle.defaultCount
        let minutes = (answer["alertRateMinutes"] as? NSNumber)?.doubleValue ?? AlertThrottle.defaultMinutes
        lines.append("Rate limit: " + AlertThrottle.Limit.clamped(count: count, minutes: minutes).text + ". Held alerts go out together as one summary.")
        if let sender = answer["alertSender"] as? String {
            lines.append(answer["alertSenderIsHere"] as? Bool == true ? "This machine sends the mesh's alerts."
                         : "\(sender) sends the mesh's alerts; this machine hands its own to it, and sends them itself when it can't reach it.")
        }
        let title = (answer["machine"] as? String).map { "Alerts on \($0):" } ?? "Alerts:"
        return ([title] + lines).joined(separator: "\n") + "\n"
    }

    /// `tokenmeter alerts log`: the newest first, one line each.
    static func alertLogText(_ answer: [String: Any]) -> String {
        let entries = answer["entries"] as? [[String: Any]] ?? []
        guard !entries.isEmpty else { return "No alerts in the last 30 days.\n" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d HH:mm"
        return entries.map { entry in
            let time = formatter.string(from: Date(timeIntervalSince1970: entry["time"] as? Double ?? 0))
            let severity = (entry["resolved"] as? Bool == true) ? "Clear" : (AlertSeverity(rawValue: entry["severity"] as? String ?? "")?.label ?? "")
            let machine = (entry["machine"] as? String).map { " (\($0))" } ?? ""
            return "\(time)  \(severity.padding(toLength: 8, withPad: " ", startingAt: 0))  \(entry["title"] as? String ?? "")\(machine): \(entry["outcomeText"] as? String ?? "")"
        }.joined(separator: "\n") + "\n"
    }

    // MARK: Standard runs

    private static func bench(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        var options: [String: String] = [:]
        var plain: [String] = []
        var anyway = false
        var index = 0
        while index < words.count {
            if words[index] == "--anyway" { anyway = true; index += 1; continue }
            if words[index].hasPrefix("--"), index + 1 < words.count {
                options[String(words[index].dropFirst(2))] = words[index + 1]
                index += 2
            } else {
                plain.append(words[index])
                index += 1
            }
        }
        func answer(_ path: String, body: Data? = nil, method: String? = nil, timeout: TimeInterval = 10) -> (Int, Data?) {
            request(host: host, port: port, path: path, method: method ?? (body == nil ? "GET" : "POST"), body: body, timeout: timeout)
        }
        func object(_ data: Data?) -> [String: Any]? { data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
        func problem(_ code: Int, _ data: Data?) -> Int32 {
            guard code != 0, let data else { return fail("No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return fail(code == 404 && !text.contains("standard run") && !text.contains("GET /bench") ? "The Tokenmeter at \(host):\(port) is from before standard runs." : text)
        }
        let encode: (String) -> String = { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0 }
        switch plain.first {
        case nil, "list":
            let (code, data) = answer("/bench")
            guard code == 200, let state = object(data) else { return problem(code, data) }
            if json { print(String(decoding: data ?? Data(), as: UTF8.self)); return 0 }
            print(benchListText(state), terminator: "")
            return 0
        case "run":
            let (code, data) = answer("/bench")
            guard code == 200, let state = object(data) else { return problem(code, data) }
            let servers = state["servers"] as? [[String: Any]] ?? []
            var picked = servers
            if let wanted = options["server"]?.lowercased() {
                picked = servers.filter { ($0["id"] as? String)?.lowercased() == wanted }
                if picked.isEmpty {
                    picked = servers.filter { (($0["title"] as? String ?? "") + " " + ($0["id"] as? String ?? "")).lowercased().contains(wanted) }
                }
            }
            guard picked.count == 1, let server = picked[0]["id"] as? String else {
                let list = servers.map { "  \($0["id"] as? String ?? "")   \($0["title"] as? String ?? "")" }.joined(separator: "\n")
                return fail(servers.isEmpty ? "No server with a model loaded is up." : "Pick one server with --server <id or part of its name>:\n" + list)
            }
            var body: [String: Any] = ["server": server, "recipe": options["recipe"] ?? BenchRecipe.core.id, "anyway": anyway]
            if let note = options["note"] { body["note"] = note }
            let (started, startData) = answer("/bench/run", body: try? JSONSerialization.data(withJSONObject: body))
            guard started == 200 else { return problem(started, startData) }
            let before = Set(((object(startData)?["runs"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String })
            print("Started \(body["recipe"] as? String ?? "") on \(picked[0]["title"] as? String ?? server). Ctrl-C leaves it running; tokenmeter bench stop stops it.")
            var last = ""
            while true {
                Thread.sleep(forTimeInterval: 2)
                guard let state = object(fetch(host: host, port: port, path: "/bench")) else { continue }
                if let progress = state["progress"] as? [String: Any] {
                    var line = progress["step"] as? String ?? ""
                    if progress["phase"] as? String == "waiting" {
                        let failing = (progress["checks"] as? [[String: Any]] ?? []).filter { $0["ok"] as? Bool == false }
                            .map { ($0["title"] as? String ?? "") + (($0["detail"] as? String).map { " (\($0))" } ?? "") }
                        if !failing.isEmpty { line += ": " + failing.joined(separator: "; ") }
                    }
                    if line != last { print(line); last = line }
                    continue
                }
                let runs = state["runs"] as? [[String: Any]] ?? []
                guard let new = runs.first(where: { !before.contains($0["id"] as? String ?? "") }), let id = new["id"] as? String else {
                    return fail(state["problem"] as? String ?? "The run ended with nothing kept.")
                }
                guard let detail = object(fetch(host: host, port: port, path: "/bench/run?id=" + encode(id))) else { return fail("Couldn't read the run.") }
                print(benchRunText(detail), terminator: "")
                return (detail["official"] as? Bool ?? false) ? 0 : 2
            }
        case "show":
            guard plain.count == 2 else { return fail("Say tokenmeter bench show <id> (ids from tokenmeter bench).") }
            let (code, data) = answer("/bench/run?id=" + encode(benchID(plain[1], host: host, port: port)))
            guard code == 200, let detail = object(data) else { return problem(code, data) }
            print(json ? String(decoding: data ?? Data(), as: UTF8.self) : benchRunText(detail), terminator: json ? "\n" : "")
            return 0
        case "stop":
            let (code, data) = answer("/bench/cancel", body: Data("{}".utf8))
            guard code == 200 else { return problem(code, data) }
            print("Stopping. What ran is kept as Unofficial.")
            return 0
        case "delete":
            guard plain.count == 2 else { return fail("Say tokenmeter bench delete <id>.") }
            let (code, data) = answer("/bench/run?id=" + encode(benchID(plain[1], host: host, port: port)), method: "DELETE")
            guard code == 200 else { return problem(code, data) }
            print("Deleted.")
            return 0
        case "export":
            guard plain.count >= 2 else { return fail("Say tokenmeter bench export <id> [<file>].") }
            let id = benchID(plain[1], host: host, port: port)
            let (code, data) = answer("/bench/file?id=" + encode(id))
            guard code == 200, let data else { return problem(code, data) }
            let path = plain.count >= 3 ? plain[2] : "tokenmeter-\(id.prefix(8)).\(BenchFile.fileExtension)"
            do { try data.write(to: URL(fileURLWithPath: path)) } catch { return fail("Couldn't write \(path): \(error.localizedDescription)") }
            print("Saved \(path)")
            return 0
        case "check":
            guard plain.count == 2, let data = FileManager.default.contents(atPath: plain[1]) else { return fail("Say tokenmeter bench check <file.tmbench>.") }
            let (code, answerData) = answer("/bench/check", body: data, timeout: 30)
            guard code == 200, let checked = object(answerData) else { return problem(code, answerData) }
            var text = ""
            switch checked["signature"] as? String {
            case "valid": text += "Signature: valid. The file wasn't changed after the run (that can't show the run was honest).\n"
            case "changed": text += "Signature: does NOT match. The file was changed after it was signed.\n"
            default: text += "Signature: none.\n"
            }
            if checked["knownRecipe"] as? Bool == false { text += "Recipe: not one this Tokenmeter knows (another version?).\n" }
            if let run = (checked["file"] as? [String: Any])?["run"] as? [String: Any] {
                text += benchRunText(["run": run, "official": checked["official"] ?? false, "unofficialBecause": checked["unofficialBecause"] ?? []])
            }
            print(text, terminator: "")
            return 0
        case "compare":
            guard plain.count == 3 else { return fail("Say tokenmeter bench compare <id> <id>.") }
            let a = benchID(plain[1], host: host, port: port), b = benchID(plain[2], host: host, port: port)
            let (code, data) = answer("/bench/compare?a=\(encode(a))&b=\(encode(b))")
            guard code == 200, let comparison = object(data) else { return problem(code, data) }
            if json { print(String(decoding: data ?? Data(), as: UTF8.self)); return 0 }
            var text = "\(comparison["sentence"] as? String ?? "")\n\n"
            for row in comparison["rows"] as? [[String: Any]] ?? [] {
                let title = "\(row["test"] as? String ?? ""), \((row["title"] as? String ?? "").lowercased())"
                let unit = row["unit"] as? String ?? ""
                text += title.padding(toLength: 44, withPad: " ", startingAt: 0)
                    + benchNumber(row["a"] as? Double, unit).padding(toLength: 16, withPad: " ", startingAt: 0)
                    + benchNumber(row["b"] as? Double, unit).padding(toLength: 16, withPad: " ", startingAt: 0)
                    + (row["words"] as? String ?? "") + "\n"
            }
            print(text, terminator: "")
            return 0
        default:
            return fail("tokenmeter bench [run|show|stop|export|check|compare|delete]. See tokenmeter help.")
        }
    }

    /// A full id from the first characters of one, as the list prints them.
    private static func benchID(_ start: String, host: String, port: Int) -> String {
        guard let data = fetch(host: host, port: port, path: "/bench"),
              let runs = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["runs"] as? [[String: Any]] else { return start }
        let ids = runs.compactMap { $0["id"] as? String }.filter { $0.lowercased().hasPrefix(start.lowercased()) }
        return ids.count == 1 ? ids[0] : start
    }

    static func benchNumber(_ value: Double?, _ unit: String) -> String {
        guard let value else { return "-" }
        let number = value >= 100 ? String(format: "%.0f", value) : value >= 10 ? String(format: "%.1f", value) : String(format: "%.2f", value)
        return unit == "%" ? number + "%" : number + " " + unit
    }

    static func benchListText(_ state: [String: Any]) -> String {
        var text = ""
        let runs = state["runs"] as? [[String: Any]] ?? []
        if runs.isEmpty { text += "No standard runs yet. Start one: tokenmeter bench run\n" }
        for run in runs {
            let id = String((run["id"] as? String ?? "").prefix(8))
            let day = String((run["started"] as? String ?? "").prefix(16)).replacingOccurrences(of: "T", with: " ")
            let stamped = benchOfficial(run)
            var headline = ""
            for result in run["results"] as? [[String: Any]] ?? [] where (result["test"] as? String) == "reply" {
                if let figure = (result["figures"] as? [[String: Any]])?.first(where: { $0["key"] as? String == "writeSpeed" }) {
                    headline = "writes " + benchNumber(figure["median"] as? Double, figure["unit"] as? String ?? "")
                }
            }
            text += "\(id)  \(day)  \((stamped ? "Standard" : "Unofficial").padding(toLength: 10, withPad: " ", startingAt: 0))  "
                + "\(run["recipe"] as? String ?? "")  \(run["model"] as? String ?? "") · \(run["engine"] as? String ?? "")"
                + (headline.isEmpty ? "" : "  \(headline)") + ((run["ranFrom"] as? String).map { "  from \($0)" } ?? "") + "\n"
        }
        let servers = state["servers"] as? [[String: Any]] ?? []
        if !servers.isEmpty {
            text += "\nServers a run can go against:\n"
            for server in servers { text += "  \(server["id"] as? String ?? "")   \(server["title"] as? String ?? "")\n" }
        }
        return text
    }

    /// The service's own word on a run in a list: stamped when every check held and nothing stopped it.
    private static func benchOfficial(_ run: [String: Any]) -> Bool {
        let gate = (run["gate"] as? [[String: Any]] ?? []).allSatisfy { $0["ok"] as? Bool == true }
        let fits = (run["sizes"] as? [[String: Any]] ?? []).allSatisfy { $0["fits"] as? Bool == true }
        let figures = (run["results"] as? [[String: Any]] ?? []).allSatisfy { !(($0["figures"] as? [Any]) ?? []).isEmpty }
        return run["stopped"] == nil && run["anyway"] as? Bool != true && gate && fits && figures && ((run["during"] as? [Any]) ?? []).isEmpty
    }

    static func benchRunText(_ detail: [String: Any]) -> String {
        guard let run = detail["run"] as? [String: Any] else { return "" }
        let official = detail["official"] as? Bool ?? false
        var text = "\n\(official ? "Standard" : "Unofficial") · \(run["recipe"] as? String ?? "") · \(String((run["recipeHash"] as? String ?? "").prefix(4)))"
        text += "  \(run["model"] as? String ?? "") on \(run["engine"] as? String ?? "")\n"
        let facts = ((run["fingerprint"] as? [String: Any])?["facts"] as? [[String: Any]]) ?? []
        let setup = facts.filter { ["chip", "gpu", "memory", "os", "version", "weights", "bits", "context", "slots"].contains($0["key"] as? String ?? "") }
            .compactMap { $0["value"] as? String }
        if !setup.isEmpty { text += setup.joined(separator: " · ") + "\n" }
        let sizes = (run["sizes"] as? [[String: Any]] ?? []).map { size in
            "\((size["asked"] as? Int ?? 0).formatted())→\((size["counted"] as? Int).map { $0.formatted() } ?? "?")"
        }
        text += "prompts " + sizes.joined(separator: ", ") + "   answers \(run["stop"] as? String ?? "")"
            + ((run["overNetwork"] as? Bool == true) ? "   timed over the network" : "") + "\n\n"
        text += "test".padding(toLength: 44, withPad: " ", startingAt: 0) + "median".padding(toLength: 16, withPad: " ", startingAt: 0)
            + "middle half".padding(toLength: 22, withPad: " ", startingAt: 0) + "repeats\n"
        let middle = run["middle"] as? [String: [Double]] ?? [:]
        for result in run["results"] as? [[String: Any]] ?? [] {
            let slot = (result["test"] as? String) == "atOnce" || (result["test"] as? String) == "two" || (result["test"] as? String) == "four"
                ? "atOnce-\(result["count"] as? Int ?? 2)" : result["test"] as? String ?? ""
            for figure in result["figures"] as? [[String: Any]] ?? [] where (figure["key"] as? String) != "watts" {
                let key = figure["key"] as? String ?? ""
                let unit = figure["unit"] as? String ?? ""
                let band = middle[slot + "." + key].map { $0.count == 2 ? benchNumber($0[0], "") + "–" + benchNumber($0[1], unit) : "" } ?? ""
                text += "\(result["title"] as? String ?? ""), \((figure["title"] as? String ?? "").lowercased())".padding(toLength: 44, withPad: " ", startingAt: 0)
                    + benchNumber(figure["median"] as? Double, unit).padding(toLength: 16, withPad: " ", startingAt: 0)
                    + band.padding(toLength: 22, withPad: " ", startingAt: 0) + "\(figure["count"] as? Int ?? 0)\n"
            }
        }
        let because = detail["unofficialBecause"] as? [String] ?? []
        if !because.isEmpty { text += "\nNot stamped: " + because.joined(separator: " ") + "\n" }
        if let signature = detail["signature"] as? String { text += "Signature: \(signature)\n" }
        text += "id \(run["id"] as? String ?? "")\n"
        return text
    }

    /// One blocking request with any method.
    private static func request(host: String, port: Int, path: String, method: String, body: Data?, timeout: TimeInterval) -> (Int, Data?) {
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(name):\(port)\(path)") else { return (0, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let done = DispatchSemaphore(value: 0)
        let result = SendableBox<(Int, Data?)>((0, nil))
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse { result.value = (http.statusCode, data) }
            done.signal()
        }.resume()
        done.wait()
        return result.value
    }

    /// One blocking request to the service; the answer's code (0 for none) and body.
    private static func send(host: String, port: Int, path: String, body: Data?, timeout: TimeInterval = 5) -> (Int, Data?) {
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(name):\(port)\(path)") else { return (0, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let done = DispatchSemaphore(value: 0)
        let result = SendableBox<(Int, Data?)>((0, nil))
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse { result.value = (http.statusCode, data) }
            done.signal()
        }.resume()
        done.wait()
        return result.value
    }

    // MARK: Storage

    static func megabytes(_ bytes: Int) -> String {
        bytes >= 1_000_000_000 ? String(format: "%.1f GB", Double(bytes) / 1e9)
            : bytes >= 1_000_000 ? String(format: "%.1f MB", Double(bytes) / 1e6) : String(format: "%.0f KB", max(Double(bytes) / 1e3, bytes > 0 ? 1 : 0))
    }

    /// `GET /storage` in words: a line a kind, then the data folder, what is set aside and the last export.
    static func storageText(_ answer: [String: Any]) -> String {
        var lines: [String] = []
        for kind in answer["kinds"] as? [[String: Any]] ?? [] {
            let title = (kind["title"] as? String ?? "").padding(toLength: 24, withPad: " ", startingAt: 0)
            let size = ((kind["bytes"] as? Int).map(megabytes) ?? "").padding(toLength: 10, withPad: " ", startingAt: 0)
            let days = (kind["days"] as? Int).map { "kept \($0) days" } ?? "kept"
            lines.append("\(title)\(size)\(days.padding(toLength: 16, withPad: " ", startingAt: 0))\(kind["holds"] as? String ?? "")")
        }
        if let problem = answer["problem"] as? String, !problem.isEmpty { lines.append("The history database couldn't be opened: \(problem)") }
        if let folder = answer["folder"] as? String { lines.append("All of it: \(megabytes(answer["bytes"] as? Int ?? 0)) in \(folder)") }
        if let aside = answer["aside"] as? [String: Any], let files = aside["files"] as? [String], !files.isEmpty {
            lines.append("Set aside when the history moved into the database: \(megabytes(aside["bytes"] as? Int ?? 0)) (\(files.joined(separator: ", "))). Delete them with: tokenmeter storage remove-old")
        }
        for (file, why) in (answer["unread"] as? [String: String] ?? [:]).sorted(by: { $0.key < $1.key }) {
            lines.append("\(file) couldn't be moved into the database: \(why)")
        }
        if answer["reading"] as? Bool == true { lines.append("The saved history is still being read.") }
        if let export = answer["export"] as? [String: Any] { lines.append(exportText(export)) }
        return lines.joined(separator: "\n")
    }

    static func exportText(_ export: [String: Any]) -> String {
        let path = export["path"] as? String ?? ""
        if let problem = export["problem"] as? String { return "The export to \(path) failed: \(problem)" }
        guard export["done"] as? Bool == true else { return "Writing \(path) …" }
        let rows = export["rows"] as? Int ?? 0, bytes = megabytes(export["bytes"] as? Int ?? 0)
        return export["kind"] as? String == "everything" ? "The history is copied to \(path) (\(rows) files, \(bytes))."
            : "\(rows) rows written to \(path) (\(bytes))."
    }

    private static func storage(_ words: [String], host: String, port: Int, json: Bool) -> Int32 {
        // The one thing done here and not by the service, which must be stopped for it.
        if words.first == "take" {
            guard words.count == 2 else { return fail("Say which folder: tokenmeter storage take <folder made by tokenmeter storage copy>") }
            guard WorkLock.take() else {
                return fail("Tokenmeter's service is running (\(WorkLock.holder ?? "another process")). Stop it first, take the history, then start it again.")
            }
            do {
                print(try StorageExport.take(from: URL(fileURLWithPath: (words[1] as NSString).expandingTildeInPath)))
                return 0
            } catch Database.Problem.failed(let why) {
                return fail(why)
            } catch {
                return fail("\(error.localizedDescription)")
            }
        }
        func ask(_ body: [String: Any]?) -> (answer: [String: Any]?, raw: Data?, problem: String?) {
            let (code, data) = send(host: host, port: port, path: "/storage", body: body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }, timeout: 30)
            guard let data, code != 0 else { return (nil, nil, "No answer from Tokenmeter at \(host):\(port). Is its service running?") }
            guard code == 200 else {
                return (nil, nil, code == 404 ? "The Tokenmeter at \(host):\(port) is from before 0.9.0, which keeps no history database."
                                             : String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], data, nil)
        }
        var body: [String: Any]?
        var exporting = false
        switch words.first {
        case nil: break
        case "keep":
            guard words.count == 3, let length = HistoryLength(rawValue: words[1]), let days = Int(words[2]) else {
                return fail("Say what and for how long: tokenmeter storage keep requests <7 to 365>, or keep replies <7 to 90>.")
            }
            body = ["keep": [length.rawValue: days], "now": true]
        case "export":
            guard (2...3).contains(words.count), ["requests", "replies"].contains(words[1]), words.count == 2 || StorageExport.formats.contains(words[2]) else {
                return fail("Say what: tokenmeter storage export requests|replies [csv|json].")
            }
            body = ["export": ["kind": words[1], "format": words.count == 3 ? words[2] : "csv"]]
            exporting = true
        case "copy":
            guard words.count == 1 else { return fail("tokenmeter storage copy takes nothing more.") }
            body = ["export": ["kind": "everything"]]
            exporting = true
        case "remove-old":
            guard words.count == 1 else { return fail("tokenmeter storage remove-old takes nothing more.") }
            body = ["remove": Database.backupFolder]
        default:
            return fail("tokenmeter storage takes keep, export, copy, take or remove-old.")
        }
        var result = ask(body)
        if exporting {
            // The service writes the file beside its other work; this waits for it.
            for _ in 0..<1200 {
                guard result.problem == nil, let export = result.answer?["export"] as? [String: Any], export["done"] as? Bool != true else { break }
                Thread.sleep(forTimeInterval: 0.25)
                result = ask(nil)
            }
        }
        if let problem = result.problem { return fail(problem) }
        guard let answer = result.answer, let raw = result.raw else { return fail("\(host):\(port) answered, but not with Tokenmeter's storage.") }
        if json {
            print(String(decoding: raw, as: UTF8.self))
        } else if exporting, let export = answer["export"] as? [String: Any] {
            print(exportText(export))
            if export["kind"] as? String == "everything", export["problem"] == nil {
                print("On the other machine, with its service stopped: tokenmeter storage take <that folder>")
            }
            return export["problem"] == nil ? 0 : 1
        } else {
            print(storageText(answer))
        }
        return 0
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }

    /// One blocking GET; the command has nothing else to do while it waits.
    private static func fetch(host: String, port: Int, path: String) -> Data? {
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(name):\(port)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        let done = DispatchSemaphore(value: 0)
        let result = SendableBox<Data?>(nil)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result.value = data }
            done.signal()
        }.resume()
        done.wait()
        return result.value
    }
}

/// `tokenmeter mcp`: an MCP server on standard input and output, for agents that start their servers as a
/// command. Each message is passed to the running Tokenmeter's `POST /mcp` and its answer printed. While
/// Tokenmeter doesn't answer, the handshake and tool list are answered here, `report_task` still writes to the
/// reports folder, and the other tools say Tokenmeter isn't running.
struct MCPBridge {
    let port: Int
    /// Header naming the agent, for a server that doesn't know this bridge's session (it started after the bridge).
    static let agentHeader = "x-tokenmeter-agent"

    func run() -> Int32 {
        var session: String?
        var agent = MCP.agentName(nil)
        let ownSession = UUID().uuidString
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
                write(MCP.error(nil, -32700, "Each line must be one JSON-RPC message as a JSON object."))
                continue
            }
            if message["method"] as? String == "initialize" {
                let info = (message["params"] as? [String: Any])?["clientInfo"] as? [String: Any]
                agent = MCP.agentName(info?["name"] as? String)
            }
            if let (code, body, newSession) = post(Data(line.utf8), session: session, agent: agent), code != 404, code != 403 {
                if let newSession { session = newSession }
                if code == 200 || code == 400, !body.isEmpty {
                    FileHandle.standardOutput.write(body)
                    FileHandle.standardOutput.write(Data("\n".utf8))
                }
                continue
            }
            // Tokenmeter isn't answering, or is from before its MCP server.
            if let answer = offline(message, agent: agent, session: session ?? ownSession) { write(answer) }
        }
        return 0
    }

    func offline(_ message: [String: Any], agent: String, session: String) -> [String: Any]? {
        if let answer = MCP.common(message) { return answer }
        guard let id = message["id"], message["method"] as? String == "tools/call" else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        let text: String, failed: Bool
        if params["name"] as? String == "report_task" {
            (text, failed) = MCP.reportTask(params["arguments"] as? [String: Any] ?? [:], agent: agent, session: session)
        } else {
            text = "Tokenmeter isn't answering on port \(port). Start it (on Linux: systemctl --user start tokenmeter; on a Mac, open Tokenmeter and switch on Settings › General › Status Endpoint)."
            failed = true
        }
        return MCP.result(id, ["content": [["type": "text", "text": text]], "isError": failed])
    }

    private func write(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    /// One blocking post: the status code, the body, and the session id the answer gave, if any; nil when
    /// nothing answered.
    private func post(_ body: Data, session: String?, agent: String) -> (Int, Data, String?)? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(MCP.path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(agent, forHTTPHeaderField: Self.agentHeader)
        if let session { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        let done = DispatchSemaphore(value: 0)
        let result = SendableBox<(Int, Data, String?)?>(nil)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                let session = http.allHeaderFields.first { ($0.key as? String)?.lowercased() == MCP.sessionHeader }?.value as? String
                result.value = (http.statusCode, data ?? Data(), session)
            }
            done.signal()
        }.resume()
        done.wait()
        return result.value
    }
}
