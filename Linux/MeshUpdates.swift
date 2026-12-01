#if os(Linux) || TOKENMETER_SERVICE
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Updating Tokenmeter's service, on this machine and through the mesh (see App/Updates.swift).
///
/// - `GET /updates`, `POST /updates`: what Settings › General › Updates and `tokenmeter update` show and do.
///   This machine only.
/// - `GET /mesh/update?platform=`: the latest service package this machine can hand a member for a platform.
/// - `GET /mesh/update/package?platform=&version=`: that package. Both members only, also through another member.
/// - `POST /mesh/update`: a member says there is a later version (`{"version": …}`), or that the mesh installs
///   it now (`"install": true`). Members only.
///
/// A machine installs by itself: it unpacks the package, checks it is what it says, puts the new program where
/// the running one is (the old one stays beside it as `tokenmeter.previous`) and starts it in its own place,
/// so whatever started the service (systemd, launchd, a person) keeps the same process.
@MainActor
final class UpdateStore {
    static let shared = UpdateStore()

    private(set) var settings: Updates.Settings
    private var offer: Updates.Offer?
    /// The package of `offer` on this machine, once it is here.
    private var file: URL?
    /// "idle", "checking", "downloading" or "installing".
    private var phase = "idle"
    private var problem = ""
    private var port = StatusReport.defaultPort
    /// The archive checksums members named for their packages, by version.
    private var sums: [String: String] = [:]
    /// What each member answered when it was last asked or told, by id.
    private var notes: [String: Note] = [:]
    /// Until when the members are asked how their install goes, after they were told to.
    private var followUntil = Date.distantPast
    private var lastAsked = Date.distantPast
    /// A look is under way; and whether the mesh said to install while it was.
    /// Offers that turned out not to be what they said (`key(of:)`): not taken again, nor handed to a member,
    /// while the service runs.
    private var refused: Set<String> = [] {
        didSet {
            // Files stay refused over a start of the service, as long as they are the same files.
            let files = refused.filter { $0.hasPrefix("/") }.sorted().suffix(40).map { "\(Self.stamp($0))|\($0)" }
            if files != Prefs.defaults.stringArray(forKey: Self.refusedKey) ?? [] { Prefs.defaults.set(Array(files), forKey: Self.refusedKey) }
        }
    }

    /// When a file was last changed, in whole seconds since 1970: a file put there anew is tried again.
    private nonisolated static func stamp(_ path: String) -> Int {
        Int((((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970)
    }

    private func key(of offer: Updates.Offer) -> String {
        switch offer.origin {
        case .file(let path): return path
        case .member(let address, _): return offer.version + "|" + address
        case .release(let url, _): return url
        }
    }
    private var looking = false
    private var installAfterLook = false

    struct Note {
        var version: String
        var phase: String
        var problem: String
        /// A later version it found for itself and hasn't installed; empty when none (or it runs a version that doesn't say).
        var found = ""
        /// When it said so.
        var said = Date()
    }

    private static let skipKey = "updateSkip"
    private static let previousKey = "updatePrevious"
    private static let cameFromKey = "updateCameFrom"
    private static let tellKey = "updateTellMembers"
    private static let notifiedKey = "updateNotified"
    private static let refusedKey = "updateRefused"
    /// What went wrong putting Tokenmeter.app in place, said once the new service runs; and the app to open then.
    private nonisolated static let appProblemKey = "updateAppProblem"
    private nonisolated static let reopenKey = "updateReopenApp"
    private nonisolated static let appTriedKey = "updateAppTried"

    private init() {
        settings = (Prefs.defaults.data(forKey: Updates.settingsKey).flatMap { try? JSONDecoder().decode(Updates.Settings.self, from: $0) }) ?? Updates.Settings()
        for entry in Prefs.defaults.stringArray(forKey: Self.refusedKey) ?? [] {
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2, Int(parts[0]) == Self.stamp(parts[1]) { refused.insert(parts[1]) }
        }
    }

    private var lastCheck: Double {
        get { Prefs.defaults.double(forKey: Updates.lastCheckKey) }
        set { Prefs.defaults.set(newValue, forKey: Updates.lastCheckKey) }
    }

    /// Where fetched packages are kept, so they can be handed on: next to the ones this machine makes of itself.
    nonisolated static var keptFolder: URL { MeshInstall.madeFolder }

    /// Why this machine can't replace its own program, or nil when it can.
    nonisolated static var managed: String? {
        guard let program = MeshInstall.ownProgram else { return "The service can't tell where its program is." }
        if ProcessInfo.processInfo.environment["FLATPAK_ID"] != nil || program.hasPrefix("/app/") { return "This Tokenmeter is a Flatpak, which Flatpak updates." }
        let folder = (program as NSString).deletingLastPathComponent
        return FileManager.default.isWritableFile(atPath: folder) ? nil : "The service's program is in \(folder), which it may not write to. Update it the way it was installed."
    }

    // MARK: Starting

    static func start(port: Int) {
        let endpoint = StatusEndpoint.shared
        shared.port = port
        endpoint.route("GET", "/updates") { _ in TokenmeterService.json(shared.answer()) }
        endpoint.route("POST", "/updates") { request in
            if let refusal = TokenmeterService.refusal(request) { return refusal }
            if let problem = shared.act(request.fields) { return .text(problem + "\n", code: 400) }
            return TokenmeterService.json(shared.answer())
        }
        endpoint.route("GET", "/mesh/update") { request in
            guard let member = MeshStore.shared.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            // Told to look (`look=1`) or to install (`install=1`) through another member: a relay passes on reads
            // only, so a member this one's teller can't reach directly hears it this way.
            if request.value("look") == "1" || request.value("install") == "1" {
                let teller = request.value("from").flatMap { MeshStore.shared.state.keys[$0] } ?? MeshStore.shared.state.keys[member.id]
                return TokenmeterService.json(shared.told(install: request.value("install") == "1", first: teller))
            }
            return TokenmeterService.json(shared.handOver(platform: request.value("platform") ?? ServicePackage.platform))
        }
        endpoint.route("GET", "/mesh/update/package") { request in
            guard MeshStore.shared.member(signing: request) != nil else { return .text("Members of this mesh only.\n", code: 403) }
            let platform = request.value("platform") ?? ServicePackage.platform
            guard let package = Self.package(for: platform, without: shared.refused), package.version == request.value("version") ?? package.version,
                  let data = try? Data(contentsOf: package.file) else {
                return .text("This machine has no such Tokenmeter service for \(platform).\n", code: 404)
            }
            return LocalResponse(type: "application/gzip", body: data)
        }
        endpoint.route("POST", "/mesh/update") { request in
            guard let member = MeshStore.shared.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            return TokenmeterService.json(shared.told(install: request.fields["install"] as? Bool == true,
                                                      first: MeshStore.shared.state.keys[member.id]))
        }
        MeshStore.shared.settings = { shared.settings }
        MeshStore.shared.onSettings = { theirs in shared.take(theirs) }
        shared.afterRestart()
        Task { @MainActor in
            // Not in the first minute: the machines of the mesh have to be reached first.
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            while true {
                if Updates.due(last: shared.lastCheck, now: Date().timeIntervalSince1970, check: shared.settings.check) { await shared.check(auto: true) }
                try? await Task.sleep(nanoseconds: 600_000_000_000)
            }
        }
    }

    /// What is left to do once the new program runs: say so, and tell the members when the mesh updates.
    private func afterRestart() {
        let defaults = Prefs.defaults
        if let from = defaults.string(forKey: Self.cameFromKey), !from.isEmpty {
            defaults.removeObject(forKey: Self.cameFromKey)
            if from != StatusReport.appVersion {
                print("Tokenmeter's service went from \(from) to \(StatusReport.appVersion).")
                DesktopNotification.post(title: "Tokenmeter \(StatusReport.appVersion) is installed",
                                         body: "The service on \(StatusReport.machineName) went from \(from) to \(StatusReport.appVersion).", id: "update-installed")
            }
        }
        #if os(Linux)
        if defaults.string(forKey: KDEPages.noteKey) == StatusReport.appVersion {
            DesktopNotification.post(title: "Tokenmeter's Plasma widget is updated",
                                     body: "Log out and back in (or run: systemctl --user restart plasma-plasmashell) to see the new widget.",
                                     id: "update-widget")
        }
        defaults.removeObject(forKey: KDEPages.noteKey)
        #endif
        #if os(macOS)
        if let said = defaults.string(forKey: Self.appProblemKey), !said.isEmpty {
            defaults.removeObject(forKey: Self.appProblemKey)
            problem = said
        } else {
            Task.detached {
                Self.catchUpApp()
                if let said = Prefs.defaults.string(forKey: Self.appProblemKey), !said.isEmpty {
                    Prefs.defaults.removeObject(forKey: Self.appProblemKey)
                    await MainActor.run { UpdateStore.shared.problem = said }
                }
            }
        }
        if let place = defaults.string(forKey: Self.reopenKey), !place.isEmpty {
            defaults.removeObject(forKey: Self.reopenKey)
            // The window the update quit, opened again as the new app; a moment after the start, so the app
            // finds this service answering.
            Task.detached {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                _ = try? Kapitsa.runSync("/usr/bin/open", [place], timeout: 20)
            }
        }
        #endif
        if defaults.string(forKey: Self.tellKey) == StatusReport.appVersion {
            Task { @MainActor in
                // The members are reached a little after the start.
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                await self.tell(version: StatusReport.appVersion, install: true)
                Prefs.defaults.removeObject(forKey: Self.tellKey)
            }
        } else {
            defaults.removeObject(forKey: Self.tellKey)
        }
    }

    // MARK: Settings

    private func save(_ new: Updates.Settings) {
        settings = new
        if let data = try? JSONEncoder().encode(new) { Prefs.defaults.set(data, forKey: Updates.settingsKey) }
    }

    /// Another member's settings: taken when they were changed later than this machine's.
    private func take(_ theirs: Updates.Settings?) {
        if let later = Updates.later(theirs, than: settings) { save(later) }
    }

    // MARK: What the window asks

    struct Answer: Encodable {
        struct Member: Encodable {
            let name: String
            let version: String
            let me: Bool
            /// "current", "older" or "newer", against the latest version known here.
            let standing: String
            /// What it is doing about it ("checking", "downloading", "installing") and what stopped it, when it said.
            let phase: String
            let problem: String
        }
        let version: String
        let platform: String
        let check: String
        let source: String
        let action: String
        /// Seconds since 1970, 0 for never.
        let lastCheck: Double
        /// "current" (nothing later is known), "available", "downloaded", or what is going on: "checking",
        /// "downloading", "installing".
        let state: String
        /// The later version and where it is from; empty when there is none.
        let available: String
        let from: String
        let problem: String
        /// Why this machine can't update itself; empty when it can.
        let managed: String
        /// The version that ran before the last update and can be gone back to; empty when there is none.
        let previous: String
        let folder: String
        let members: [Member]
    }

    func answer() -> Answer {
        let mesh = MeshStore.shared
        let latest = offer?.version ?? StatusReport.appVersion
        let members = mesh.state.members.filter { !$0.removed }.map { member -> Answer.Member in
            let me = member.id == mesh.state.machineID
            let note = notes[member.id]
            // What it said itself is fresher than the list, which the members pass around.
            let version = me ? StatusReport.appVersion : (note.map { MacService.newer($0.version, than: member.version) ? $0.version : member.version } ?? member.version)
            if me {
                // What this machine says is shown once, above the list; its row only says what it runs and does.
                return Answer.Member(name: member.name, version: version, me: true, standing: Updates.standing(of: version, against: latest),
                                     phase: phase, problem: "")
            }
            let shown = Self.shown(note, version: version, following: Date() < followUntil)
            return Answer.Member(name: member.name, version: version, me: false, standing: Updates.standing(of: version, against: latest),
                                 phase: shown.phase, problem: shown.problem)
        }
        // While the members install, they are asked how it goes.
        if Date() < followUntil, !looking, Date().timeIntervalSince(lastAsked) > 4 {
            lastAsked = Date()
            Task { await self.askMembers() }
        }
        let previous = Prefs.defaults.string(forKey: Self.previousKey) ?? ""
        let state = phase != "idle" ? phase : offer == nil ? "current" : file != nil ? "downloaded" : "available"
        return Answer(version: StatusReport.appVersion, platform: ServicePackage.platform, check: settings.check.rawValue,
                      source: settings.source.rawValue, action: settings.action.rawValue, lastCheck: lastCheck, state: state,
                      available: offer?.version ?? "", from: offer?.from ?? "", problem: problem, managed: Self.managed ?? "",
                      previous: Self.previousProgram != nil && !Database.holdsBack(previous) ? previous : "", folder: MeshInstall.updatesFolderText,
                      members: members.sorted { $0.me != $1.me ? $0.me : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
    }

    /// How a member's row reads from what it last said. "checking" that it said (or was told) long ago and never
    /// followed up is over: a member that is told to look answers at once, then looks by itself.
    nonisolated static func shown(_ note: Note?, version: String, following: Bool, now: Date = Date()) -> (phase: String, problem: String) {
        guard let note else { return ("idle", "") }
        var phase = note.phase
        if phase == "checking", !following, now.timeIntervalSince(note.said) > 60 { phase = "idle" }
        if phase == "idle", note.problem.isEmpty, !note.found.isEmpty, MacService.newer(note.found, than: version) {
            return ("idle", "found \(note.found), not installed yet")
        }
        return (phase, note.problem)
    }

    /// One thing the window or the command asks: `{"check": true}`, `{"download": true}`, `{"install": "here"}`
    /// or `"all"`, `{"back": true}`, or settings (`check`: off, daily, twoDays; `source`: releases, folder, both;
    /// `action`: tell, download, install). Returns what was wrong, if anything.
    func act(_ fields: [String: Any]) -> String? {
        var new = settings
        var touched = false
        if let value = fields["updateCheck"] as? String {
            guard let check = Updates.Check(rawValue: value) else { return "updateCheck is off, daily or twoDays." }
            new.check = check
            touched = true
        }
        if let value = fields["updateSource"] as? String {
            guard let source = Updates.Source(rawValue: value) else { return "updateSource is releases, folder or both." }
            new.source = source
            touched = true
        }
        if let value = fields["updateAction"] as? String {
            guard let action = Updates.Action(rawValue: value) else { return "updateAction is tell, download or install." }
            new.action = action
            touched = true
        }
        if touched {
            if new != settings {
                new.changed = Date().timeIntervalSince1970
                save(new)
            }
            return nil
        }
        if fields["check"] as? Bool == true {
            guard phase == "idle" else { return nil }
            Task { await self.check(auto: false) }
            phase = "checking"
            return nil
        }
        if fields["download"] as? Bool == true {
            guard offer != nil else { return "No later version is known. Check first." }
            guard phase == "idle" else { return nil }
            Task { _ = await self.download() }
            phase = "downloading"
            return nil
        }
        if let whom = fields["install"] as? String {
            guard whom == "here" || whom == "all" else { return "install is \"here\" or \"all\"." }
            guard phase == "idle" else { return "An update is being worked on already." }
            if whom == "all", offer == nil {
                // This machine is up to date: the others are told to catch up with it.
                followUntil = Date().addingTimeInterval(180)
                Task { await self.tell(version: StatusReport.appVersion, install: true) }
                return nil
            }
            guard offer != nil else { return "No later version is known. Check first." }
            if let managed = Self.managed { return managed }
            Task { await self.install(tellMembers: whom == "all", byPerson: true) }
            phase = "installing"
            return nil
        }
        if fields["back"] as? Bool == true {
            guard phase == "idle" else { return "An update is being worked on already." }
            return goBack()
        }
        return "Send one of check, download, install, back, updateCheck, updateSource or updateAction."
    }

    // MARK: What members ask

    struct HandOver: Codable {
        /// The latest service package this machine has for the platform asked about; empty when it has none.
        var version: String
        /// The SHA-256 of that package's file.
        var sha256: String
        /// What this machine runs, and what it is doing about updating.
        var running: String
        var phase: String
        var problem: String
        /// A later version this machine found for itself and hasn't installed. Optional: earlier versions don't send it.
        var found: String?
    }

    private var summed: [String: (changed: Date, sum: String)] = [:]

    /// A member said to look, or to install: this machine does, and answers at once how it stands. Without a
    /// package: the teller reads only how it stands, and making this machine's own package (a Mac copies its
    /// Tokenmeter.app into it) took longer than the teller waits, so the teller took it for unreachable.
    func told(install: Bool, first: String?) -> HandOver {
        Task { await self.check(auto: !install, install: install, first: first) }
        return HandOver(version: "", sha256: "", running: StatusReport.appVersion, phase: phase, problem: problem,
                        found: offer.map { MacService.newer($0.version, than: StatusReport.appVersion) ? $0.version : "" } ?? "")
    }

    private func handOver(platform: String) -> HandOver {
        var answer = HandOver(version: "", sha256: "", running: StatusReport.appVersion, phase: phase, problem: problem,
                              found: offer.map { MacService.newer($0.version, than: StatusReport.appVersion) ? $0.version : "" } ?? "")
        if let package = Self.package(for: platform, without: refused) {
            let changed = ((try? FileManager.default.attributesOfItem(atPath: package.file.path))?[.modificationDate] as? Date) ?? .distantPast
            if summed[package.file.path]?.changed != changed { summed[package.file.path] = (changed, MeshInstall.checksum(package.file.path)) }
            answer.version = package.version
            answer.sha256 = summed[package.file.path]?.sum ?? ""
        }
        return answer
    }

    /// The latest service package this machine has for a platform: in the updates folder, among the ones it
    /// fetched, or for its own platform the one it makes of its running program.
    /// `without` are files that turned out not to be what their names say.
    nonisolated static func package(for platform: String, without: Set<String> = []) -> (file: URL, version: String)? {
        var best: (file: URL, version: String)?
        for folder in [MeshInstall.updatesFolder, keptFolder] {
            for name in MeshInstall.files(in: folder) {
                guard let parsed = ServicePackage.parse(fileName: name), parsed.platform == platform,
                      !without.contains(folder.appendingPathComponent(name).path) else { continue }
                if best == nil || MacService.newer(parsed.version, than: best!.version) { best = (folder.appendingPathComponent(name), parsed.version) }
            }
        }
        if platform == ServicePackage.platform, best == nil || MacService.newer(StatusReport.appVersion, than: best!.version),
           let own = MeshInstall.ownPackage() {
            best = (own, StatusReport.appVersion)
        }
        return best
    }

    // MARK: Looking

    private func url(_ address: String, _ path: String, _ query: [URLQueryItem]) -> URL? {
        guard let place = FleetStore.url(for: address), var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        return parts.url
    }

    /// Asks one member what it has and how it stands.
    private func ask(_ member: MeshMember) async -> HandOver? {
        guard let key = MeshStore.shared.state.keys[member.id],
              let url = url(key, "/mesh/update", [URLQueryItem(name: "platform", value: ServicePackage.platform)]) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let asked = request
        guard let (data, response) = try? await MeshFetch.data(for: asked, peer: key), (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONDecoder().decode(HandOver.self, from: data) else { return nil }
        notes[member.id] = Note(version: answer.running, phase: answer.phase, problem: answer.problem, found: answer.found ?? "")
        return answer
    }

    private func askMembers() async {
        for member in MeshStore.shared.others { _ = await ask(member) }
    }

    /// Looks for a later version: in the updates folder, at the other members, and at the releases, as the
    /// settings say. Found by itself (`auto`), it is then told, fetched or installed, as the settings say; with
    /// `install` it is installed whatever they say (the mesh updates). `first` is the member that said so.
    func check(auto: Bool, install: Bool = false, first: String? = nil, again: Bool = false) async {
        if looking {
            // What a member asked for while this machine was looking is done once it has looked.
            if install { installAfterLook = true }
            return
        }
        guard phase == "idle" || phase == "checking" else { return }
        looking = true
        // What a member or a download didn't deliver last time may be there now; a file that didn't fit stays out.
        if !again { refused = refused.filter { $0.hasPrefix("/") } }
        phase = "checking"
        problem = ""
        var offers: [Updates.Offer] = []
        let platform = ServicePackage.platform
        // What was looked at, to say so when a person asked and nothing later turned up.
        var folderFiles: [String]?
        var asked = 0, answered = 0
        var release: String?
        if settings.source.folder || install {
            folderFiles = MeshInstall.files(in: MeshInstall.updatesFolder)
            for folder in [MeshInstall.updatesFolder, Self.keptFolder] {
                for name in MeshInstall.files(in: folder) {
                    guard let parsed = ServicePackage.parse(fileName: name), parsed.platform == platform else { continue }
                    offers.append(Updates.Offer(version: parsed.version, origin: .file(folder.appendingPathComponent(name).path)))
                }
            }
        }
        // The members are always asked: a machine without a way out gets its update from one that has it.
        let mesh = MeshStore.shared
        let others = mesh.others
        for member in others.filter({ mesh.state.keys[$0.id] == first }) + others.filter({ mesh.state.keys[$0.id] != first }) {
            guard let key = mesh.state.keys[member.id] else { continue }
            asked += 1
            guard let answer = await ask(member) else { continue }
            answered += 1
            guard !answer.version.isEmpty else { continue }
            sums[answer.version + "|" + key] = answer.sha256
            offers.append(Updates.Offer(version: answer.version, origin: .member(address: key, name: member.name)))
        }
        if settings.source.releases {
            if let latest = await Self.latestRelease() {
                if let offer = Updates.offer(from: latest, platform: platform) {
                    offers.append(offer)
                    release = latest.version
                } else {
                    release = ""
                }
            } else {
                release = "?"
            }
        }
        lastCheck = Date().timeIntervalSince1970
        let best = Updates.best(offers.filter { !refused.contains(key(of: $0)) }, current: StatusReport.appVersion)
        var news = false
        if best != offer {
            news = best != nil && best?.version != offer?.version
            offer = best
            file = nil
        }
        if case .file(let path)? = best?.origin { file = URL(fileURLWithPath: path) }
        phase = "idle"
        looking = false
        let install = install || installAfterLook
        installAfterLook = false
        guard let best else {
            // "Check Now" that found nothing says so, and where it looked; a look of its own or one a member asked
            // for stays quiet.
            if !auto, !install, first == nil, problem.isEmpty {
                // Packages here for the other machines (a Mac's, kept on a Linux machine) are theirs to take: the
                // members behind are told to look, and each asks this machine for its own platform's package.
                let members = mesh.others.map { member -> (name: String, version: String) in
                    let said = notes[member.id]?.version ?? member.version
                    return (member.name, MacService.newer(said, than: member.version) ? said : member.version)
                }
                if let folderFiles, let others = Updates.forOthers(current: StatusReport.appVersion, platform: platform, folder: MeshInstall.updatesFolderText,
                                                                   folderFiles: folderFiles, members: members) {
                    problem = others.text
                    await tell(version: StatusReport.appVersion, install: false)
                } else {
                    problem = Updates.nothingFound(current: StatusReport.appVersion, platform: platform, folder: MeshInstall.updatesFolderText,
                                                   folderFiles: folderFiles, asked: asked, answered: answered, release: release)
                }
            }
            return
        }
        // A version a person went back from isn't installed again by itself, nor because the mesh says so.
        let skipped = Prefs.defaults.string(forKey: Self.skipKey) == best.version
        if install, skipped {
            problem = "This machine went back from Tokenmeter \(best.version), so it isn't installed again by itself. Install it here to take it."
            return
        }
        if install {
            // Passed on, for the members the first machine couldn't reach itself. A machine that is up to date
            // finds nothing to install and tells nobody, so this stops by itself.
            await self.install(tellMembers: true)
            return
        }
        guard auto else { return }
        // What this machine found by itself, the others hear at once, and look. Not what a member told it: that
        // member told the others too.
        if news, first == nil {
            if case .member = best.origin {} else { await tell(version: best.version, install: false) }
        }
        switch settings.action {
        case .tell:
            notify(best, ready: false)
        case .download:
            if await download() { notify(best, ready: true) } else { await lookPast(best, auto: true) }
        case .install:
            if skipped || Self.managed != nil {
                if await download() { notify(best, ready: true) } else { await lookPast(best, auto: true) }
            } else {
                await self.install(tellMembers: false)
            }
        }
    }

    /// An offer that didn't deliver, or didn't fit, is left out and the next best looked for; what was wrong with
    /// it stays said unless something else goes wrong.
    private func lookPast(_ offer: Updates.Offer, auto: Bool) async {
        let said = problem
        refused.insert(key(of: offer))
        self.offer = nil
        file = nil
        phase = "idle"
        await check(auto: auto, again: true)
        if problem.isEmpty { problem = said }
    }

    private func notify(_ offer: Updates.Offer, ready: Bool) {
        guard Prefs.defaults.string(forKey: Self.notifiedKey) != offer.version + (ready ? "+" : "") else { return }
        Prefs.defaults.set(offer.version + (ready ? "+" : ""), forKey: Self.notifiedKey)
        DesktopNotification.post(title: "Tokenmeter \(offer.version) is available",
                                 body: (ready ? "It is here, from \(offer.from). " : "") + "Install it in Settings › General › Updates, or run: tokenmeter update install",
                                 id: "update-" + offer.version)
    }

    /// The project's latest release, or nil when it can't be read (no way out, or no release yet).
    private nonisolated static func latestRelease() async -> Updates.Release? {
        let place = ProcessInfo.processInfo.environment["TOKENMETER_RELEASES_URL"] ?? Updates.releasesURL
        guard let url = URL(string: place) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tokenmeter", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await HTTPFetch.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Updates.release(json: data)
    }

    // MARK: Fetching

    /// Brings the offered package here. Returns whether it is here now.
    @discardableResult
    private func download() async -> Bool {
        guard let offer else { return false }
        if let file, FileManager.default.fileExists(atPath: file.path) { return true }
        guard phase == "idle" || phase == "installing" || phase == "downloading" else { return false }
        let before = phase == "installing" ? phase : "idle"
        phase = "downloading"
        defer { phase = before }
        let name = ServicePackage.name(version: offer.version, platform: ServicePackage.platform) + ".tar.gz"
        var data: Data?
        var expected: String?
        switch offer.origin {
        case .file(let path):
            file = URL(fileURLWithPath: path)
            return true
        case .member(let address, let memberName):
            guard let url = url(address, "/mesh/update/package", [URLQueryItem(name: "platform", value: ServicePackage.platform),
                                                                   URLQueryItem(name: "version", value: offer.version)]) else { break }
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            let asked = request
            if let (body, response) = try? await MeshFetch.data(for: asked, peer: address), (response as? HTTPURLResponse)?.statusCode == 200 { data = body }
            expected = sums[offer.version + "|" + address]
            if data == nil { problem = "\(memberName) didn't hand over Tokenmeter \(offer.version)." }
        case .release(let place, let checksumURL):
            if let url = URL(string: place) {
                var request = URLRequest(url: url)
                request.timeoutInterval = 120
                request.setValue("Tokenmeter", forHTTPHeaderField: "User-Agent")
                if let (body, response) = try? await HTTPFetch.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 { data = body }
            }
            if let checksumURL, let url = URL(string: checksumURL) {
                var request = URLRequest(url: url)
                request.timeoutInterval = 30
                request.setValue("Tokenmeter", forHTTPHeaderField: "User-Agent")
                if let (body, response) = try? await HTTPFetch.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
                    expected = Updates.checksum(file: String(decoding: body, as: UTF8.self))
                }
            }
            if data == nil { problem = "Tokenmeter \(offer.version) couldn't be downloaded from the releases." }
        }
        guard let data else { return false }
        let target = Self.keptFolder.appendingPathComponent(name)
        let wanted = expected
        let version = offer.version, from = offer.from
        let stored: String? = await Task.detached { () -> String? in
            do {
                try FileManager.default.createDirectory(at: Self.keptFolder, withIntermediateDirectories: true)
                let partial = target.appendingPathExtension("part")
                try data.write(to: partial)
                if let wanted, !wanted.isEmpty, MeshInstall.checksum(partial.path).lowercased() != wanted.lowercased() {
                    try? FileManager.default.removeItem(at: partial)
                    return "What arrived isn't the package that was offered (its checksum differs)."
                }
                // Checked before it is kept, so this machine never hands on a package that isn't what it says.
                let stage = Self.keptFolder.appendingPathComponent("checking")
                defer { try? FileManager.default.removeItem(at: stage) }
                if let wrong = Self.unpack(package: partial, version: version, into: stage) {
                    try? FileManager.default.removeItem(at: partial)
                    return "Tokenmeter \(version) from \(from) wasn't kept. \(wrong)"
                }
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: partial, to: target)
                return nil
            } catch {
                return "The package couldn't be kept in \(Self.keptFolder.path): \(error.localizedDescription)"
            }
        }.value
        if let stored {
            problem = stored
            return false
        }
        file = target
        problem = ""
        return true
    }

    // MARK: Installing

    private nonisolated static var previousProgram: String? {
        guard let program = MeshInstall.ownProgram else { return nil }
        let previous = program + ".previous"
        return FileManager.default.isExecutableFile(atPath: previous) ? previous : nil
    }

    /// Fetches the offered version if it isn't here, checks it, puts it in place and starts it. On success this
    /// never returns: the new program takes this one's place.
    /// `byPerson`: asked for on this machine. When the package then doesn't fit, the next best is only offered;
    /// a machine that installs by itself, or because the mesh does, takes it.
    private func install(tellMembers: Bool, byPerson: Bool = false) async {
        guard let offer else {
            phase = "idle"
            return
        }
        phase = "installing"
        if let managed = Self.managed {
            problem = managed
            phase = "idle"
            return
        }
        guard await download(), let file, let program = MeshInstall.ownProgram else {
            if problem.isEmpty { problem = "Tokenmeter \(offer.version) couldn't be fetched." }
            // Another member, or the releases, may have it.
            await lookPast(offer, auto: false)
            if self.offer != nil, !byPerson { await install(tellMembers: tellMembers) }
            return
        }
        let version = offer.version
        let failed: String? = await Task.detached { Self.place(package: file, version: version, over: program) }.value
        if let failed {
            problem = "Tokenmeter \(version) wasn't installed. \(failed)"
            // A package that doesn't fit is not taken again: one in the updates folder stays there, a fetched one goes.
            if !file.path.hasPrefix(MeshInstall.updatesFolder.path + "/") { try? FileManager.default.removeItem(at: file) }
            // What else is offered may fit: the next best is taken instead.
            await lookPast(offer, auto: false)
            if self.offer != nil, !byPerson { await install(tellMembers: tellMembers) }
            return
        }
        let defaults = Prefs.defaults
        defaults.set(StatusReport.appVersion, forKey: Self.previousKey)
        defaults.set(StatusReport.appVersion, forKey: Self.cameFromKey)
        defaults.removeObject(forKey: Self.skipKey)
        if tellMembers { defaults.set(version, forKey: Self.tellKey) }
        defaults.synchronize()
        print("Tokenmeter's service installs \(version) and starts again.")
        Self.restart(program)
        // Only reached when the new program couldn't be started in this one's place.
        problem = "Tokenmeter \(version) is in place and runs once the service is started again."
        phase = "idle"
    }

    /// Unpacks a package into `stage` and checks it is the service package it was offered as. Returns what is
    /// wrong with it, or nil.
    private nonisolated static func unpack(package: URL, version: String, into stage: URL, sameVersion: Bool = false) -> String? {
        let files = FileManager.default
        guard let tar = MeshInstall.tarPath else { return "This machine has no tar to unpack it with." }
        try? files.removeItem(at: stage)
        do {
            try files.createDirectory(at: stage, withIntermediateDirectories: true)
        } catch {
            return "It couldn't be unpacked in \(keptFolder.path)."
        }
        guard let unpacked = try? Kapitsa.runSync(tar, ["-C", stage.path, "--strip-components", "1", "-xzf", package.path], timeout: 120), unpacked.code == 0 else {
            return "The package couldn't be unpacked."
        }
        let new = stage.appendingPathComponent("tokenmeter").path
        let manifest = (try? Data(contentsOf: stage.appendingPathComponent("manifest.json"))).flatMap { try? JSONDecoder().decode(ServicePackage.Manifest.self, from: $0) }
        return Updates.problem(manifest: manifest, programSum: files.fileExists(atPath: new) ? MeshInstall.checksum(new) : "", expected: version,
                               platform: ServicePackage.platform, current: StatusReport.appVersion, goingBack: sameVersion)
    }

    /// Unpacks a package, checks it and puts its program over the running one, keeping that as `.previous`.
    /// Returns what was wrong, or nil.
    private nonisolated static func place(package: URL, version: String, over program: String) -> String? {
        let files = FileManager.default
        let stage = keptFolder.appendingPathComponent("unpacked")
        defer { try? files.removeItem(at: stage) }
        if let problem = unpack(package: package, version: version, into: stage) { return problem }
        let new = stage.appendingPathComponent("tokenmeter").path
        // It has to run here and be what it says before it replaces anything.
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: new)
        guard let said = try? Kapitsa.runSync(new, ["version"], timeout: 20), said.code == 0,
              said.output.trimmingCharacters(in: .whitespacesAndNewlines) == "Tokenmeter \(version) (\(ServicePackage.platform))" else {
            return "Its program doesn't run on this machine."
        }
        if let failed = swap(new, over: program, version: version, keepPrevious: true) { return failed }
        #if os(Linux)
        // The app's pages and the Plasma widget, when the package carries them (see `KDEPages`).
        if KDEPages.place(from: stage) {
            Prefs.defaults.set(version, forKey: KDEPages.noteKey)
        } else {
            Prefs.defaults.removeObject(forKey: KDEPages.noteKey)
        }
        #endif
        #if os(macOS)
        // The window too, when the package carries it. The service is in place either way; what went wrong
        // with the app is said once the new service runs.
        let problem = placeApp(from: stage, version: version)
        if let problem { Prefs.defaults.set(problem, forKey: appProblemKey) } else { Prefs.defaults.removeObject(forKey: appProblemKey) }
        #endif
        return nil
    }

    #if os(macOS)
    /// Puts the Tokenmeter.app a package carries in the place of the one on this Mac, keeping that one for Go
    /// Back, and quits the running window (opened again by the new service, see `afterRestart`). Returns what
    /// went wrong, or nil (also when the package carries no app, or this Mac has none to replace).
    private nonisolated static func placeApp(from stage: URL, version: String) -> String? {
        let files = FileManager.default
        let new = stage.appendingPathComponent(MacAppUpdate.bundleName).path
        guard files.fileExists(atPath: new + "/Contents/Info.plist") else { return nil }
        guard let installed = MacAppUpdate.installed(), MacAppUpdate.replaces(installed: installed.version, path: installed.path, with: version) else { return nil }
        let manifest = (try? Data(contentsOf: stage.appendingPathComponent("manifest.json"))).flatMap { try? JSONDecoder().decode(ServicePackage.Manifest.self, from: $0) }
        let info = files.contents(atPath: new + "/Contents/Info.plist").flatMap { MacAppUpdate.info(plist: $0) }
        let executable = new + "/" + MacAppUpdate.executable
        if let wrong = MacAppUpdate.problem(info: info, executableSum: files.fileExists(atPath: executable) ? MeshInstall.checksum(executable) : "",
                                             expectedSum: manifest?.app, version: version) {
            return "Tokenmeter.app wasn't updated. " + wrong
        }
        let place = installed.path
        let parent = (place as NSString).deletingLastPathComponent
        guard files.isWritableFile(atPath: parent) else {
            return "Tokenmeter.app wasn't updated: \(parent) can't be written to by this user. Install Tokenmeter.app \(version) by hand."
        }
        let incoming = parent + "/.Tokenmeter-\(version).app"
        try? files.removeItem(atPath: incoming)
        guard let copied = try? Kapitsa.runSync("/usr/bin/ditto", [new, incoming], timeout: 120), copied.code == 0 else {
            try? files.removeItem(atPath: incoming)
            return "Tokenmeter.app wasn't updated: it couldn't be copied next to \(place)."
        }
        _ = try? Kapitsa.runSync("/usr/bin/xattr", ["-dr", "com.apple.quarantine", incoming], timeout: 30)
        let kept = MacAppUpdate.previous.path
        try? files.removeItem(atPath: kept)
        do {
            try files.moveItem(atPath: place, toPath: kept)
        } catch {
            try? files.removeItem(atPath: incoming)
            return "Tokenmeter.app wasn't updated: \(place) couldn't be moved aside (\(error.localizedDescription))."
        }
        do {
            try files.moveItem(atPath: incoming, toPath: place)
        } catch {
            try? files.moveItem(atPath: kept, toPath: place)
            try? files.removeItem(atPath: incoming)
            return "Tokenmeter.app wasn't updated: the new one couldn't be put at \(place)."
        }
        quitWindow(reopening: place)
        return nil
    }

    /// Quits the running window, if there is one, so the app opened next is the new one; the new service
    /// opens it (`afterRestart`). The window only shows the service, so nothing is lost by stopping it.
    private nonisolated static func quitWindow(reopening place: String) {
        guard let found = try? Kapitsa.runSync("/usr/bin/pgrep", ["-x", "-U", String(getuid()), MacAppUpdate.processName], timeout: 5), found.code == 0 else { return }
        let pids = found.output.split(whereSeparator: \.isNewline).compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
        guard !pids.isEmpty else { return }
        Prefs.defaults.set(place, forKey: reopenKey)
        for pid in pids { kill(pid, SIGTERM) }
    }

    /// The app of this service's own version, when this Mac's is earlier and a package of this version that
    /// carries it is here. A service before 0.8.56 installed packages without looking at the app they carry, so
    /// the first service that knows about it puts the app in place once it runs. Tried once for each version.
    private nonisolated static func catchUpApp() {
        let version = StatusReport.appVersion
        let defaults = Prefs.defaults
        guard defaults.string(forKey: appTriedKey) != version, let installed = MacAppUpdate.installed(),
              MacAppUpdate.replaces(installed: installed.version, path: installed.path, with: version) else { return }
        defaults.set(version, forKey: appTriedKey)
        let name = ServicePackage.name(version: version, platform: ServicePackage.platform)
        let package = [MeshInstall.updatesFolder, keptFolder].map { $0.appendingPathComponent(name + ".tar.gz") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let package else { return }
        let stage = keptFolder.appendingPathComponent("unpacked-app")
        defer { try? FileManager.default.removeItem(at: stage) }
        guard unpack(package: package, version: version, into: stage, sameVersion: true) == nil else { return }
        if let problem = placeApp(from: stage, version: version) {
            defaults.set(problem, forKey: appProblemKey)
            return
        }
        // Quit by `placeApp`: opened again at once, this service already runs.
        if let place = defaults.string(forKey: reopenKey), !place.isEmpty {
            defaults.removeObject(forKey: reopenKey)
            usleep(1_000_000)
            _ = try? Kapitsa.runSync("/usr/bin/open", [place], timeout: 20)
        }
    }

    /// Back to the app kept by the last update, with the service going back to the version before.
    private nonisolated static func appGoBack() {
        let files = FileManager.default
        let kept = MacAppUpdate.previous.path
        guard files.fileExists(atPath: kept + "/Contents/Info.plist"), let installed = MacAppUpdate.installed() else { return }
        let place = installed.path
        let aside = (place as NSString).deletingLastPathComponent + "/.Tokenmeter-undone.app"
        try? files.removeItem(atPath: aside)
        guard (try? files.moveItem(atPath: place, toPath: aside)) != nil else { return }
        if (try? files.moveItem(atPath: kept, toPath: place)) != nil {
            try? files.removeItem(atPath: aside)
            quitWindow(reopening: place)
        } else {
            try? files.moveItem(atPath: aside, toPath: place)
        }
    }
    #endif

    /// Puts `new` where `program` is, in one step, so there is never a moment without a whole program there.
    private nonisolated static func swap(_ new: String, over program: String, version: String, keepPrevious: Bool) -> String? {
        let files = FileManager.default
        let incoming = program + ".new"
        do {
            if keepPrevious {
                try? files.removeItem(atPath: program + ".previous")
                try files.copyItem(atPath: program, toPath: program + ".previous")
            }
            try? files.removeItem(atPath: incoming)
            try files.copyItem(atPath: new, toPath: incoming)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: incoming)
            #if os(Windows)
            // Windows doesn't let a running program be written over.
            return "A Windows machine isn't updated from here yet: run install.ps1 from the new package on it."
            #else
            guard rename(incoming, program) == 0 else { return "The new program couldn't be put in place." }
            #endif
        } catch {
            return "The new program couldn't be put in place: \(error.localizedDescription)"
        }
        #if os(macOS)
        // The app compares its own copy of the service with this (App/MacService.swift), and keeps a later one.
        let note = ((program as NSString).deletingLastPathComponent as NSString).appendingPathComponent("version")
        try? (version + "\n").write(toFile: note, atomically: true, encoding: .utf8)
        #endif
        return nil
    }

    /// Starts the program at `path` in this process's place, with the arguments this one was started with.
    /// Everything this process had open is closed first, so the new one can listen on the same ports.
    private nonisolated static func restart(_ path: String) {
        #if !os(Windows)
        fflush(stdout)
        var arguments: [UnsafeMutablePointer<CChar>?] = ([path] + CommandLine.arguments.dropFirst()).map { strdup($0) }
        arguments.append(nil)
        for descriptor in Int32(3)..<Int32(4096) { close(descriptor) }
        execv(path, &arguments)
        #endif
    }

    /// Back to the program that ran before the last update. The version left isn't installed again by itself.
    private func goBack() -> String? {
        guard let program = MeshInstall.ownProgram, let previous = Self.previousProgram else { return "There is no earlier version to go back to." }
        if let managed = Self.managed { return managed }
        // The history is kept in a database that an earlier version can't read; it would start with none.
        let before = Prefs.defaults.string(forKey: Self.previousKey) ?? ""
        if Database.holdsBack(before) {
            return "Tokenmeter \(before) can't read the history as \(StatusReport.appVersion) keeps it, so there is no going back to it."
        }
        let files = FileManager.default
        let aside = program + ".undone"
        try? files.removeItem(atPath: aside)
        guard (try? files.copyItem(atPath: program, toPath: aside)) != nil else { return "The running program couldn't be set aside." }
        let earlier = Prefs.defaults.string(forKey: Self.previousKey) ?? ""
        if let problem = Self.swap(previous, over: program, version: earlier, keepPrevious: false) { return problem }
        try? files.removeItem(atPath: previous)
        try? files.removeItem(atPath: aside)
        let defaults = Prefs.defaults
        defaults.set(StatusReport.appVersion, forKey: Self.skipKey)
        defaults.set(StatusReport.appVersion, forKey: Self.cameFromKey)
        defaults.removeObject(forKey: Self.previousKey)
        #if os(macOS)
        Self.appGoBack()
        #endif
        defaults.synchronize()
        print("Tokenmeter's service goes back to \(earlier.isEmpty ? "the version before" : earlier) and starts again.")
        Self.restart(program)
        return "The earlier version is in place and runs once the service is started again."
    }

    // MARK: Telling the members

    /// Tells every member there is a later version, or that the mesh installs it now. Each then looks for its
    /// own package: here first, then wherever its settings say.
    private func tell(version: String, install: Bool) async {
        let mesh = MeshStore.shared
        // How they take it is asked again while the window looks: a minute for a look, three for an install.
        followUntil = Date().addingTimeInterval(install ? 180 : 60)
        for member in mesh.others {
            guard let key = mesh.state.keys[member.id], let url = url(key, "/mesh/update", []) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 8
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["version": version, "install": install])
            let asked = request
            // Its own addresses first, waiting the whole time even when it was lately read through another member;
            // then through another member, as a read (a relay doesn't pass a POST on). A member reached only that
            // way (a Mac the others reach and this machine doesn't) used to be left out without a word.
            var answered: HandOver?
            if let (data, response) = try? await MeshFetch.data(for: asked, peer: key, relay: false, direct: true),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                answered = try? JSONDecoder().decode(HandOver.self, from: data)
            }
            if answered == nil, let read = self.url(key, "/mesh/update", [URLQueryItem(name: "platform", value: ServicePackage.platform),
                                                                    URLQueryItem(name: install ? "install" : "look", value: "1"),
                                                                    URLQueryItem(name: "from", value: mesh.state.machineID)]) {
                var relayed = URLRequest(url: read)
                relayed.timeoutInterval = 8
                let passed = relayed
                if let (data, response) = try? await MeshFetch.data(for: passed, peer: key), (response as? HTTPURLResponse)?.statusCode == 200 {
                    answered = try? JSONDecoder().decode(HandOver.self, from: data)
                }
            }
            if let answer = answered {
                notes[member.id] = Note(version: answer.running, phase: "checking", problem: "", found: answer.found ?? "")
            } else {
                notes[member.id] = Note(version: notes[member.id]?.version ?? member.version, phase: "idle",
                                        problem: install ? "not reached from here; a member that reaches it tells it" : "not reached from here or through another machine")
            }
        }
    }
}
#endif

#if os(Linux)
/// The KDE app's pages and the Plasma widget, which a Linux service package carries in `pages/` beside the
/// program (scripts/package-service.sh, `MeshInstall.ownPackage`). An update by the mesh used to replace the
/// service alone, so the window and the widget stayed at the version install.sh last put there, and the widget
/// never showed what came after (the mesh's machines added up, from 0.8.99).
enum KDEPages {
    static let applet = "io.github.tokenmeter1.tokenmeter"
    /// Said after the restart when the widget was replaced: Plasma loads a widget when it starts.
    static let noteKey = "updatePagesNote"

    static var share: URL {
        if let named = ProcessInfo.processInfo.environment["XDG_DATA_HOME"], named.hasPrefix("/") { return URL(fileURLWithPath: named) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
    }
    /// Where install.sh put the app's pages, and the widget kpackagetool6 installed for this person.
    static var appPages: URL { share.appendingPathComponent("tokenmeter-kde") }
    static var widget: URL { share.appendingPathComponent("plasma/plasmoids/" + applet) }
    static let packageTool: String? = ["/usr/bin/kpackagetool6", "/bin/kpackagetool6", "/usr/local/bin/kpackagetool6"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// The version a page set says it is: the app's `var version = "…"` in app/AppVersion.js.
    static func appVersion(in app: URL) -> String? {
        guard let text = try? String(contentsOf: app.appendingPathComponent("AppVersion.js"), encoding: .utf8) else { return nil }
        return version(after: "var version = \"", in: text)
    }
    /// The widget's own version, from its metadata.json.
    static func widgetVersion(in plasmoid: URL) -> String? {
        guard let data = try? Data(contentsOf: plasmoid.appendingPathComponent("metadata.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let plugin = json["KPlugin"] as? [String: Any] else { return nil }
        return plugin["Version"] as? String
    }
    private static func version(after marker: String, in text: String) -> String? {
        guard let start = text.range(of: marker) else { return nil }
        let rest = text[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// Copies this machine's installed pages and widget into a package being made, when they are of the
    /// service's own version (an older set would update another machine's window to something older).
    static func carry(into stage: URL, version: String) {
        let files = FileManager.default
        let pages = stage.appendingPathComponent("pages")
        let app = appPages.appendingPathComponent("app"), ui = appPages.appendingPathComponent("ui")
        guard appVersion(in: app) == version, files.fileExists(atPath: ui.path) else { return }
        do {
            try files.createDirectory(at: pages, withIntermediateDirectories: true)
            try files.copyItem(at: ui, to: pages.appendingPathComponent("ui"))
            try files.copyItem(at: app, to: pages.appendingPathComponent("app"))
            if widgetVersion(in: widget) == version {
                let plasmoid = pages.appendingPathComponent("plasmoid")
                try files.copyItem(at: widget, to: plasmoid)
                // Its copy of the pages is added again from pages/ui where it is put in place.
                try? files.removeItem(at: plasmoid.appendingPathComponent("contents/ui/shared"))
            }
        } catch {
            try? files.removeItem(at: pages)
        }
    }

    /// Puts the pages and the widget an unpacked package carries in place of the installed ones. Only what is
    /// installed is replaced: a machine without the app or the widget gets neither. Returns whether the widget
    /// was replaced (Plasma shows it at its next start).
    @discardableResult
    static func place(from stage: URL) -> Bool {
        let files = FileManager.default
        let pages = stage.appendingPathComponent("pages")
        let ui = pages.appendingPathComponent("ui")
        guard files.fileExists(atPath: ui.appendingPathComponent("Backend.qml").path) else { return false }
        // The window's pages: each folder copied beside the old one first, then swapped.
        if files.fileExists(atPath: appPages.appendingPathComponent("app").path) {
            for part in ["ui", "app"] {
                let source = pages.appendingPathComponent(part), target = appPages.appendingPathComponent(part)
                let fresh = appPages.appendingPathComponent(part + ".new")
                guard files.fileExists(atPath: source.path) else { continue }
                try? files.removeItem(at: fresh)
                guard (try? files.copyItem(at: source, to: fresh)) != nil else { continue }
                try? files.removeItem(at: target)
                if (try? files.moveItem(at: fresh, to: target)) == nil { try? files.removeItem(at: fresh) }
            }
        }
        // The widget, as install.sh installs it: its package with the pages as contents/ui/shared.
        let plasmoid = pages.appendingPathComponent("plasmoid")
        guard files.fileExists(atPath: widget.path), files.fileExists(atPath: plasmoid.path), let tool = packageTool else { return false }
        let package = stage.appendingPathComponent("widget-package")
        defer { try? files.removeItem(at: package) }
        do {
            try? files.removeItem(at: package)
            try files.copyItem(at: plasmoid, to: package)
            let shared = package.appendingPathComponent("contents/ui/shared")
            try? files.removeItem(at: shared)
            try files.copyItem(at: ui, to: shared)
        } catch {
            return false
        }
        guard let upgraded = try? Kapitsa.runSync(tool, ["-t", "Plasma/Applet", "-u", package.path], timeout: 60) else { return false }
        return upgraded.code == 0
    }
}
#endif
