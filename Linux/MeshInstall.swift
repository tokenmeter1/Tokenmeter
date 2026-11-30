#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Installing Tokenmeter's service on another machine from this one (see `RemoteInstall`):
///
/// - `GET /mesh/install`: the machines to offer, the platforms this machine has a service package for, the
///   command to paste on the other machine, and how the installs asked for are going.
/// - `POST /mesh/install` `{"host": "user@machine"}`: installs there over SSH, as the person this service runs
///   as, then adds the machine to the mesh. `{"offer": true}` lets other machines fetch the pasted command's
///   script and the package for half an hour. From this machine only.
/// - `GET /mesh/install.sh` and `GET /mesh/package?platform=`: what the pasted command fetches; other machines
///   get them only while offered.
///
/// SSH never asks here: a machine that wants a password, or whose key SSH hasn't seen, is reported with what to
/// do, and the pasted command is the way that always works.
@MainActor
final class MeshInstall {
    static let shared = MeshInstall()

    struct Step: Encodable {
        var title: String
        /// "waiting", "running", "done" or "failed".
        var state: String
        var detail: String
    }

    struct Job: Encodable, Identifiable {
        let id: String
        let target: String
        /// "running", "done" or "failed".
        var state: String
        var steps: [Step]
        /// What went wrong and what to do about it, when it failed.
        var problem: String
        /// The last lines the installer said there.
        var log: String
        let started: Double
    }

    struct Answer: Encodable {
        let candidates: [RemoteInstall.Candidate]
        /// This machine's own platform and the platforms it can install ("linux-x86_64"…).
        let platform: String
        let packages: [String]
        /// Whether this machine has `ssh` at all.
        let ssh: Bool
        /// The command to paste on the other machine, and whether other machines can fetch what it needs now.
        let command: String
        let offered: Bool
        let jobs: [Job]
    }

    private(set) var jobs: [Job] = []
    private var offeredUntil = 0.0
    private var port = StatusReport.defaultPort

    nonisolated static let sshPath: String? = ["/usr/bin/ssh", "/bin/ssh", "/usr/local/bin/ssh", "/opt/homebrew/bin/ssh"].first { FileManager.default.isExecutableFile(atPath: $0) }
    nonisolated static let tarPath: String? = ["/usr/bin/tar", "/bin/tar"].first { FileManager.default.isExecutableFile(atPath: $0) }

    /// Service packages a person put here, and the ones this machine made of itself.
    /// `TOKENMETER_UPDATES_FOLDER` names another folder than `~/.tokenmeter/updates`, such as one several machines share.
    nonisolated static var updatesFolder: URL {
        if let named = ProcessInfo.processInfo.environment["TOKENMETER_UPDATES_FOLDER"], named.hasPrefix("/") { return URL(fileURLWithPath: named) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tokenmeter/updates")
    }
    /// The folder as a person writes it.
    nonisolated static var updatesFolderText: String {
        let path = updatesFolder.path, home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
    nonisolated static var madeFolder: URL { AppPaths.support.appendingPathComponent("packages") }

    var offered: Bool { Date().timeIntervalSince1970 < offeredUntil }

    static func start(port: Int) {
        let endpoint = StatusEndpoint.shared
        shared.port = port
        endpoint.route("GET", "/mesh/install") { _ in TokenmeterService.json(shared.answer()) }
        endpoint.route("POST", "/mesh/install") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            if request.fields["offer"] as? Bool == true {
                shared.offeredUntil = Date().timeIntervalSince1970 + 1800
                return TokenmeterService.json(shared.answer())
            }
            guard let host = (request.fields["host"] as? String)?.trimmingCharacters(in: .whitespaces), !host.isEmpty else {
                return .text("Send JSON with host: the machine to install on, as SSH reaches it (user@machine).\n", code: 400)
            }
            if let problem = shared.install(on: host) { return .text(problem + "\n", code: 400) }
            return TokenmeterService.json(shared.answer())
        }
        endpoint.route("GET", "/mesh/install.sh") { request in
            guard shared.allowed(request) else { return .text("Nothing is offered for installing now. Ask for the command again on the Mesh page.\n", code: 403) }
            return .text(RemoteInstall.script(from: shared.address(for: request)))
        }
        endpoint.route("GET", "/mesh/package") { request in
            guard shared.allowed(request) else { return .text("Nothing is offered for installing now.\n", code: 403) }
            let platform = request.value("platform") ?? ServicePackage.platform
            guard let file = Self.package(for: platform), let data = try? Data(contentsOf: file) else {
                return .text("This machine has no Tokenmeter service for \(platform).\n", code: 404)
            }
            return LocalResponse(type: "application/gzip", body: data, headers: ["Content-Disposition": "attachment; filename=\"\(file.lastPathComponent)\""])
        }
    }

    private func allowed(_ request: LocalRequest) -> Bool {
        request.headers[LocalServer.peerHeader] == "local" || offered
    }

    /// This machine as the other one reaches it: the address it used to ask, else this machine's first address.
    private func address(for request: LocalRequest? = nil) -> String {
        if let host = request?.headers["host"], !host.isEmpty, !host.hasPrefix("127."), !host.hasPrefix("localhost"), !host.hasPrefix("[::1]") {
            return host.contains(":") ? host : "\(host):\(port)"
        }
        return MeshAddresses.own(port: port).first ?? "\(FleetStore.ownHostName()):\(port)"
    }

    func answer() -> Answer {
        let home = FileManager.default.homeDirectoryForCurrentUser
        func text(_ path: String) -> String { (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) ?? "" }
        // This machine, the machines it reads, and the ones installed on since the service started.
        let known = [FleetStore.ownHostName()] + FleetStore.shared.peers.map(\.address) + MeshAddresses.own(port: port)
            + jobs.filter { $0.state == "done" }.map(\.target)
        let engines = EngineConfigStore.shared.engines.map(\.server).filter { !FleetStore.isThisMachine($0, addresses: FleetStore.ownAddresses(), hostName: FleetStore.ownHostName()) }
        let candidates = RemoteInstall.candidates(sshConfig: text(".ssh/config"), knownHosts: text(".ssh/known_hosts"), engines: engines, known: known)
        var platforms = [ServicePackage.platform]
        for name in Self.files(in: Self.updatesFolder) {
            if let parsed = ServicePackage.parse(fileName: name), !platforms.contains(parsed.platform) { platforms.append(parsed.platform) }
        }
        return Answer(candidates: candidates, platform: ServicePackage.platform, packages: platforms, ssh: Self.sshPath != nil,
                      command: RemoteInstall.command(from: address()), offered: offered, jobs: jobs)
    }

    // MARK: Packages

    nonisolated static func files(in folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// The service package for a platform: the latest one in the updates folder, or for this machine's own
    /// platform, when none is there, one made of the running service.
    nonisolated static func package(for platform: String) -> URL? {
        if let name = RemoteInstall.best(of: files(in: updatesFolder), platform: platform) { return updatesFolder.appendingPathComponent(name) }
        return platform == ServicePackage.platform ? ownPackage() : nil
    }

    /// The program this service runs from.
    nonisolated static var ownProgram: String? {
        #if os(Linux)
        if let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") { return path }
        #endif
        return Bundle.main.executablePath ?? CommandLine.arguments.first
    }

    /// A service package of this very service: its program with the installers it carries, as
    /// scripts/package-service.sh would pack them. Made once for a version and kept.
    nonisolated static func ownPackage() -> URL? {
        let files = FileManager.default
        let name = ServicePackage.name(version: StatusReport.appVersion, platform: ServicePackage.platform)
        let archive = madeFolder.appendingPathComponent(name + ".tar.gz")
        guard let program = ownProgram, let tar = tarPath else { return nil }
        // Made again when the program is newer than the package (a rebuilt service of the same version).
        func changed(_ path: String) -> Date { ((try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast }
        #if os(macOS)
        // This Mac's Tokenmeter.app goes along when it is of the same version, so a Mac that takes the package
        // gets its window updated too (`MacAppUpdate`).
        let app = MacAppUpdate.installed().flatMap { $0.version == StatusReport.appVersion ? $0.path : nil }
        let appChanged = app.map { changed($0 + "/" + MacAppUpdate.executable) } ?? .distantPast
        #else
        let app: String? = nil
        let appChanged = Date.distantPast
        #endif
        if files.fileExists(atPath: archive.path), changed(archive.path) >= max(changed(program), appChanged) { return archive }
        let stage = madeFolder.appendingPathComponent(name)
        do {
            try? files.removeItem(at: stage)
            try files.createDirectory(at: stage, withIntermediateDirectories: true)
            try files.copyItem(atPath: program, toPath: stage.appendingPathComponent("tokenmeter").path)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stage.appendingPathComponent("tokenmeter").path)
            #if os(Linux)
            try ServiceInstallerSources.linuxInstall.write(to: stage.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
            try ServiceInstallerSources.linuxUnit.write(to: stage.appendingPathComponent("tokenmeter.service"), atomically: true, encoding: .utf8)
            // The app's pages and the widget, when they are this version, so the machine taking it gets them too.
            KDEPages.carry(into: stage, version: StatusReport.appVersion)
            #else
            try ServiceInstallerSources.macInstall.write(to: stage.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
            #endif
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stage.appendingPathComponent("install.sh").path)
            try (StatusReport.appVersion + "\n").write(to: stage.appendingPathComponent("version"), atomically: true, encoding: .utf8)
            var manifest = ServicePackage.Manifest(name: "tokenmeter-service", version: StatusReport.appVersion, os: ServicePackage.os,
                                                   arch: ServicePackage.arch, sha256: checksum(program))
            if let app {
                let copy = stage.appendingPathComponent(MacAppUpdate.bundleName).path
                if let copied = try? Kapitsa.runSync("/usr/bin/ditto", [app, copy], timeout: 120), copied.code == 0 {
                    manifest.app = checksum(copy + "/" + MacAppUpdate.executable)
                } else {
                    try? files.removeItem(atPath: copy)
                }
            }
            try JSONEncoder().encode(manifest).write(to: stage.appendingPathComponent("manifest.json"))
            let packed = try Kapitsa.runSync(tar, ["-C", madeFolder.path, "-czf", archive.path, name], timeout: 120)
            try? files.removeItem(at: stage)
            return packed.code == 0 ? archive : nil
        } catch {
            try? files.removeItem(at: stage)
            return nil
        }
    }

    /// The SHA-256 of a file in hex, by the system's own tool where there is one (the program is large).
    nonisolated static func checksum(_ path: String) -> String {
        for (tool, arguments) in [("/usr/bin/sha256sum", [path]), ("/usr/bin/shasum", ["-a", "256", path])] where FileManager.default.isExecutableFile(atPath: tool) {
            if let answer = try? Kapitsa.runSync(tool, arguments, timeout: 60), answer.code == 0, let sum = answer.output.split(separator: " ").first {
                return String(sum)
            }
        }
        guard let data = FileManager.default.contents(atPath: path) else { return "" }
        return MeshCrypto.hex(MeshCrypto.sha256([UInt8](data)))
    }

    // MARK: Installing

    /// Starts an install on `host`; returns what is wrong with the request, if anything.
    func install(on host: String) -> String? {
        guard let target = RemoteInstall.target(host) else { return "“\(host)” isn't a machine SSH can be told to reach. Write it as machine, user@machine or user@machine:port." }
        guard let ssh = Self.sshPath else { return "This machine has no ssh. Paste the command on the other machine instead." }
        if FleetStore.isThisMachine(target.host, addresses: FleetStore.ownAddresses(), hostName: FleetStore.ownHostName()) {
            return "“\(host)” is this machine, which has Tokenmeter already."
        }
        if jobs.contains(where: { $0.state == "running" && $0.target == target.text }) { return "Tokenmeter is being installed on \(target.text) already." }
        let id = String(UInt64.random(in: 0...UInt64.max), radix: 16)
        let titles = ["Connecting to \(target.text)", "Finding the service for it", "Copying the service", "Installing it there", "Adding it to the mesh"]
        jobs.insert(Job(id: id, target: target.text, state: "running", steps: titles.map { Step(title: $0, state: "waiting", detail: "") },
                        problem: "", log: "", started: Date().timeIntervalSince1970), at: 0)
        if jobs.count > 6 { jobs.removeLast(jobs.count - 6) }
        let port = self.port
        Thread.detachNewThread { Self.run(id: id, target: target, ssh: ssh, port: port) }
        return nil
    }

    private func update(_ id: String, _ change: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
    }

    private nonisolated static func mark(_ id: String, step: Int, _ state: String, _ detail: String = "") {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                shared.update(id) { job in
                    job.steps[step].state = state
                    if !detail.isEmpty { job.steps[step].detail = detail }
                }
            }
        }
    }

    private nonisolated static func finish(_ id: String, step: Int, problem: String, log: String = "") {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                shared.update(id) { job in
                    if problem.isEmpty {
                        job.state = "done"
                    } else {
                        job.state = "failed"
                        job.steps[step].state = "failed"
                        job.problem = problem
                    }
                    if !log.isEmpty { job.log = log }
                }
            }
        }
    }

    /// Runs `ssh` with these arguments, its input from a file when one is given. Returns the exit code and what
    /// it said; -1 when it took too long or couldn't start.
    private nonisolated static func run(_ ssh: String, _ arguments: [String], input: URL? = nil, timeout: TimeInterval) -> (code: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ssh)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        var handle: FileHandle?
        if let input { handle = try? FileHandle(forReadingFrom: input) }
        process.standardInput = handle ?? FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = SendableBox(Data())
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data.value = pipe.fileHandleForReading.readDataToEndOfFile()
            try? pipe.fileHandleForReading.close()
            read.signal()
        }
        let deadline = DispatchTime.now() + timeout
        if read.wait(timeout: deadline) == .timedOut || exited.wait(timeout: deadline) == .timedOut {
            process.terminate()
            try? handle?.close()
            return (-1, "It took longer than \(Int(timeout)) seconds.")
        }
        try? handle?.close()
        return (process.terminationStatus, String(decoding: data.value, as: UTF8.self))
    }

    /// What SSH's own words mean for the person, and what to do.
    nonisolated static func explain(_ output: String, target: String) -> String {
        let said = output.lowercased()
        if said.contains("permission denied") {
            return "\(target) didn't let this machine's service log in: SSH needs a key it can use without asking (a password or a key's passphrase can't be typed here). Give it one with ssh-copy-id \(target), or use Copy the Command and paste it there."
        }
        if said.contains("host key verification failed") {
            return "SSH hasn't connected to \(target) before, or its key changed. Connect once yourself (ssh \(target)) and answer its question, then install again; or use Copy the Command and paste it there."
        }
        if said.contains("could not resolve hostname") { return "No machine is called \(target) here." }
        if said.contains("connection refused") { return "\(target) doesn't accept SSH connections. Use Copy the Command and paste it there instead." }
        if said.contains("timed out") || said.contains("no route to host") || said.contains("took longer") { return "\(target) didn't answer." }
        let last = output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        return last.isEmpty ? "SSH to \(target) failed." : "SSH to \(target) failed: \(last)"
    }

    /// Whether a Tokenmeter service answers at an address now.
    private nonisolated static func answers(_ address: String) -> Bool {
        guard let base = FleetStore.url(for: address), let url = URL(string: "/status?watch=0", relativeTo: base) else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        let answered = SendableBox(false)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if let (_, response) = try? await HTTPFetch.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 { answered.value = true }
            done.signal()
        }
        done.wait()
        return answered.value
    }

    private nonisolated static func tail(_ text: String, lines: Int = 12) -> String {
        text.split(whereSeparator: \.isNewline).suffix(lines).joined(separator: "\n")
    }

    private nonisolated static func run(id: String, target: RemoteInstall.Target, ssh: String, port: Int) {
        // 1. What kind of machine it is.
        mark(id, step: 0, "running")
        let probe = run(ssh, RemoteInstall.sshArguments(target, command: "uname -s; uname -m"), timeout: 30)
        guard probe.code == 0 else { return finish(id, step: 0, problem: explain(probe.output, target: target.text)) }
        guard let platform = RemoteInstall.platform(uname: probe.output) else {
            return finish(id, step: 0, problem: "\(target.text) runs \(probe.output.split(whereSeparator: \.isNewline).joined(separator: " ")), which Tokenmeter's service isn't built for.")
        }
        mark(id, step: 0, "done", platform)

        // 2. The package for it.
        mark(id, step: 1, "running")
        guard let package = package(for: platform) else {
            let name = ServicePackage.name(version: "<version>", platform: platform) + ".tar.gz"
            return finish(id, step: 1, problem: "This machine is \(ServicePackage.platform) and has no service for \(platform). Put \(name) in ~/.tokenmeter/updates and install again.")
        }
        mark(id, step: 1, "done", package.lastPathComponent)

        // 3. Copied through SSH itself, so nothing but SSH is needed there.
        mark(id, step: 2, "running")
        let incoming = "$HOME/.tokenmeter/incoming"
        let copy = run(ssh, RemoteInstall.sshArguments(target, command: "mkdir -p \"\(incoming)\" && cat > \"\(incoming)/\(package.lastPathComponent)\""), input: package, timeout: 600)
        guard copy.code == 0 else { return finish(id, step: 2, problem: explain(copy.output, target: target.text)) }
        mark(id, step: 2, "done")

        // 4. Its own installer.
        mark(id, step: 3, "running")
        let installed = run(ssh, RemoteInstall.sshArguments(target, command: RemoteInstall.installCommand(package: package.lastPathComponent, platform: platform)), timeout: 300)
        guard installed.code == 0 else {
            return finish(id, step: 3, problem: "The installer on \(target.text) stopped. What it said is below.", log: tail(installed.output))
        }
        mark(id, step: 3, "done")

        // 5. A new service is in no mesh and takes the first machine that adds it, so adding it is all it needs.
        mark(id, step: 4, "running")
        var host = target.host
        if let resolved = try? Kapitsa.runSync(ssh, ["-G"] + (target.port.map { ["-p", String($0)] } ?? []) + [target.destination], timeout: 10), resolved.code == 0 {
            for line in resolved.output.split(whereSeparator: \.isNewline) where line.hasPrefix("hostname ") { host = String(line.dropFirst(9)) }
        }
        let address = host.contains(":") ? "[\(host)]" : host
        var answered = false
        for _ in 0..<20 {
            if answers(address) { answered = true; break }
            Thread.sleep(forTimeInterval: 1.5)
        }
        let log = tail(installed.output)
        guard answered else {
            return finish(id, step: 4, problem: "Tokenmeter is installed on \(target.text), but its service doesn't answer on port \(StatusReport.defaultPort) from here. A firewall there may be closing the port; once it answers, add \(host) on this page.", log: log)
        }
        let semaphore = DispatchSemaphore(value: 0)
        let problem = SendableBox("")
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let said = FleetStore.shared.add(address), !said.contains("already listed") { problem.value = said }
            }
            semaphore.signal()
        }
        semaphore.wait()
        if problem.value.isEmpty { mark(id, step: 4, "done", host) }
        finish(id, step: 4, problem: problem.value, log: log)
    }
}
#endif
