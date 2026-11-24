import Foundation

/// Putting Tokenmeter's service on another machine from this one: over SSH, as the person who runs this
/// service, or with a command they paste there. What is worked out here needs no network: who to offer, how a
/// typed destination reads, what the other machine is, and the texts that are run there. `MeshInstall` (in the
/// service) does the connecting.
///
/// Nothing is looked for on the network: the machines offered come from files already on this one (the SSH
/// configuration, the hosts SSH has connected to before, servers added under Engines), and only a machine the
/// person picks is connected to.
enum RemoteInstall {
    /// Where SSH is to connect: `user@host`, `host`, either with `:port`, or an alias of the SSH configuration.
    struct Target: Equatable {
        var user: String?
        var host: String
        var port: Int?

        /// What SSH is given: the user and the host.
        var destination: String { (user.map { $0 + "@" } ?? "") + host }
        /// As a person writes it.
        var text: String { destination + (port.map { ":\($0)" } ?? "") }
    }

    /// The destination a person typed, or nil when it can't be one. Only letters, digits, dots, dashes and
    /// underscores are taken (and colons in an IPv6 address in brackets), and nothing that starts with a dash,
    /// so it can't be read as an option by SSH.
    static func target(_ typed: String) -> Target? {
        var text = typed.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("ssh://") { text.removeFirst(6) }
        while text.hasSuffix("/") { text.removeLast() }
        var user: String?
        if let at = text.lastIndex(of: "@") {
            user = String(text[..<at])
            text = String(text[text.index(after: at)...])
        }
        var port: Int?
        var host = text
        if text.hasPrefix("[") {
            // [v6]:port
            guard let close = text.firstIndex(of: "]") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            if rest.hasPrefix(":") { port = Int(rest.dropFirst()) } else if !rest.isEmpty { return nil }
            if rest.hasPrefix(":"), port == nil { return nil }
        } else if let colon = text.lastIndex(of: ":"), text.filter({ $0 == ":" }).count == 1 {
            host = String(text[..<colon])
            port = Int(text[text.index(after: colon)...])
            if port == nil { return nil }
        }
        func plain(_ part: String, colons: Bool) -> Bool {
            !part.isEmpty && !part.hasPrefix("-") && part.count <= 253
                && part.unicodeScalars.allSatisfy { ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0)))) || $0 == "." || $0 == "-" || $0 == "_" || (colons && $0 == ":") }
        }
        guard plain(host, colons: true) else { return nil }
        if let user, !plain(user, colons: false) { return nil }
        if let port, !(1...65535).contains(port) { return nil }
        return Target(user: user, host: host, port: port)
    }

    /// The arguments for `ssh` to run `command` there, without ever asking for a password or about a new host:
    /// what SSH can't do by itself is reported instead.
    static func sshArguments(_ target: Target, command: String) -> [String] {
        var arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"]
        if let port = target.port { arguments += ["-p", String(port)] }
        return arguments + [target.destination, command]
    }

    // MARK: Who to offer

    struct Candidate: Encodable, Equatable {
        /// What Install is given: a host or an alias.
        let target: String
        /// Where it is known from: "SSH configuration", "connected to before", "a server under Engines".
        let source: String
    }

    /// The hosts an SSH configuration names (`Host` lines), without patterns.
    static func hosts(sshConfig: String) -> [String] {
        var found: [String] = []
        for line in sshConfig.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map(String.init)
            guard words.count > 1, words[0].lowercased() == "host" else { continue }
            for name in words.dropFirst() where !name.contains("*") && !name.contains("?") && !name.hasPrefix("!") && !found.contains(name) {
                found.append(name)
            }
        }
        return found
    }

    /// The hosts SSH has connected to before (`known_hosts`). Hashed entries say nothing and are left out; an
    /// entry on another port reads `host:port`.
    static func hosts(knownHosts: String) -> [String] {
        var found: [String] = []
        for line in knownHosts.split(whereSeparator: \.isNewline) {
            guard !line.hasPrefix("#"), !line.hasPrefix("|"), !line.hasPrefix("@"), let names = line.split(separator: " ").first else { continue }
            for raw in names.split(separator: ",") {
                var name = String(raw)
                if name.hasPrefix("["), let close = name.firstIndex(of: "]") {
                    let port = name[name.index(after: close)...].dropFirst()
                    name = String(name[name.index(after: name.startIndex)..<close]) + (port.isEmpty || port == "22" ? "" : ":" + port)
                }
                if !name.isEmpty, !name.hasPrefix("|"), !found.contains(name) { found.append(name) }
            }
        }
        return found
    }

    /// The machines to offer, most telling first: the SSH configuration's, then the hosts of servers added
    /// under Engines, then hosts connected to before. `known` are this machine and the mesh's members, which
    /// need no install; a host listed twice is offered once.
    static func candidates(sshConfig: String, knownHosts: String, engines: [String], known: [String], limit: Int = 24) -> [Candidate] {
        func bare(_ host: String) -> String {
            var host = host.lowercased()
            if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
            if host.filter({ $0 == ":" }).count == 1, let colon = host.lastIndex(of: ":") { host = String(host[..<colon]) }
            return host
        }
        var skip = Set(known.map(bare) + ["localhost", "127.0.0.1", "::1", "github.com", "gitlab.com", "bitbucket.org", "ssh.dev.azure.com"])
        var found: [Candidate] = []
        func offer(_ names: [String], _ source: String) {
            for name in names where target(name) != nil && !skip.contains(bare(name)) && found.count < limit {
                skip.insert(bare(name))
                found.append(Candidate(target: name, source: source))
            }
        }
        offer(hosts(sshConfig: sshConfig), "SSH configuration")
        offer(engines, "a server under Engines")
        offer(hosts(knownHosts: knownHosts), "connected to before")
        return found
    }

    // MARK: What the other machine is

    /// The service package's platform for what `uname -s` and `uname -m` said there ("Linux", "aarch64"), or nil
    /// for a system Tokenmeter's service isn't built for.
    static func platform(uname: String) -> String? {
        let words = uname.split(whereSeparator: { $0.isWhitespace }).map { $0.lowercased() }
        guard words.count >= 2 else { return nil }
        let machine = words[1]
        switch words[0] {
        case "linux": return ["aarch64", "arm64"].contains(machine) ? "linux-aarch64" : machine == "x86_64" ? "linux-x86_64" : nil
        case "darwin": return machine == "arm64" ? "macos-arm64" : machine == "x86_64" ? "macos-x86_64" : nil
        default: return nil
        }
    }

    /// The latest service package for a platform among these file names, or nil when there is none.
    static func best(of files: [String], platform: String) -> String? {
        var best: (name: String, version: String)?
        for name in files {
            guard let parsed = ServicePackage.parse(fileName: name), parsed.platform == platform else { continue }
            if best == nil || MacService.newer(parsed.version, than: best!.version) { best = (name, parsed.version) }
        }
        return best?.name
    }

    // MARK: What is run there

    /// What SSH runs there once the package is copied: unpack it, run its installer and take the copy away again.
    /// On a Mac the service is set to start at login, which needs no password.
    static func installCommand(package: String, platform: String) -> String {
        let folder = "$HOME/.tokenmeter/incoming"
        let flags = platform.hasPrefix("macos") ? " --login" : ""
        return "set -e; mkdir -p \"\(folder)/unpacked\"; tar -C \"\(folder)/unpacked\" --strip-components 1 -xzf \"\(folder)/\(package)\"; cd \"\(folder)/unpacked\"; sh ./install.sh\(flags); cd; rm -rf \"${HOME:?}/.tokenmeter/incoming\""
    }

    /// The command to paste on the other machine when SSH from here can't log in: it fetches the script below
    /// from this machine and runs it.
    static func command(from address: String) -> String { "curl -fsS http://\(address)/mesh/install.sh | sh" }

    /// The script the pasted command runs: it takes the service package for that machine from this one,
    /// installs it and asks this machine's mesh to let it in, which someone then allows once.
    static func script(from address: String) -> String {
        """
        #!/bin/sh
        # Installs Tokenmeter's service on this machine, from the Tokenmeter at \(address), and asks to join its mesh.
        set -eu
        from="http://\(address)"
        case "$(uname -s)" in
          Linux) os=linux ;;
          Darwin) os=macos ;;
          *) echo "Tokenmeter's service runs on Linux and macOS, not $(uname -s)." >&2; exit 1 ;;
        esac
        arch=$(uname -m)
        if [ "$os" = linux ] && [ "$arch" = arm64 ]; then arch=aarch64; fi
        platform="$os-$arch"
        folder="${HOME:?}/.tokenmeter/incoming"
        mkdir -p "$folder/unpacked"
        echo "Fetching Tokenmeter's service for $platform from \(address)…"
        if ! curl -fsS "$from/mesh/package?platform=$platform" -o "$folder/tokenmeter-service.tar.gz"; then
          echo "The Tokenmeter at \(address) has no service for $platform. Put tokenmeter-service-<version>-$platform.tar.gz in ~/.tokenmeter/updates there and run this again." >&2
          exit 1
        fi
        tar -C "$folder/unpacked" --strip-components 1 -xzf "$folder/tokenmeter-service.tar.gz"
        cd "$folder/unpacked"
        if [ "$os" = macos ]; then
          sh ./install.sh --login
          program="$HOME/Library/Application Support/Tokenmeter/service/tokenmeter"
        else
          sh ./install.sh
          program="$HOME/.local/bin/tokenmeter"
        fi
        cd
        rm -rf "${folder:?}"
        # The service needs a moment before it can ask.
        for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
          if "$program" join "\(address)" >/dev/null 2>&1; then
            echo
            echo "Asked the mesh at \(address) to let this machine in. Allow it there, on the Mesh page."
            exit 0
          fi
          sleep 1
        done
        echo
        echo "The service is installed, but it couldn't ask \(address) to join yet. Once it runs: \\"$program\\" join \(address)"

        """
    }
}
