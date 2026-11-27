import Foundation

/// Updates of Tokenmeter's service, for the whole mesh: when to look for a later version, where, and what to do
/// with one. What is worked out here needs no network; `UpdateStore` (in the service) does the looking, the
/// fetching and the installing.
///
/// A later version is a service package (`ServicePackage`) for this machine's platform. It can come from the
/// updates folder on this machine (`~/.tokenmeter/updates`, for packages a person built or downloaded), from
/// another member of the mesh that has one, or from the project's releases. The settings are the mesh's: a
/// change on one machine reaches the others with the lists they exchange, and the later change wins.
enum Updates {
    /// How often a machine looks by itself.
    enum Check: String, Codable, CaseIterable, Sendable {
        case off, daily, twoDays

        /// Seconds between two looks, or nil for never.
        var interval: Double? {
            switch self {
            case .off: return nil
            case .daily: return 86_400
            case .twoDays: return 172_800
            }
        }
    }

    /// Where a machine looks besides the other members, which are always asked.
    enum Source: String, Codable, CaseIterable, Sendable {
        case releases, folder, both

        var folder: Bool { self != .releases }
        var releases: Bool { self != .folder }
    }

    /// What a machine does with a later version it found by itself.
    enum Action: String, Codable, CaseIterable, Sendable {
        /// Says so and leaves the rest to a person.
        case tell
        /// Fetches the package, so installing needs no network, and says so.
        case download
        /// Installs it. Every member does, each when it finds it.
        case install
    }

    struct Settings: Codable, Equatable, Sendable {
        var check: Check = .daily
        var source: Source = .both
        var action: Action = .download
        /// When a person last changed them, in seconds since 1970; 0 for the defaults nobody touched.
        var changed: Double = 0

        init(check: Check = .daily, source: Source = .both, action: Action = .download, changed: Double = 0) {
            self.check = check
            self.source = source
            self.action = action
            self.changed = changed
        }

        /// A value a later version adds reads as the default here instead of failing the whole exchange.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            check = (try? values.decode(Check.self, forKey: .check)) ?? .daily
            source = (try? values.decode(Source.self, forKey: .source)) ?? .both
            action = (try? values.decode(Action.self, forKey: .action)) ?? .download
            changed = (try? values.decode(Double.self, forKey: .changed)) ?? 0
        }
    }

    static let settingsKey = "updateSettings"
    static let lastCheckKey = "updateLastCheck"

    /// The settings another member sent, when they are later than this machine's; nil to keep this machine's.
    static func later(_ theirs: Settings?, than mine: Settings) -> Settings? {
        guard let theirs, theirs.changed > mine.changed, theirs != mine else { return nil }
        return theirs
    }

    /// Whether it is time to look again.
    static func due(last: Double, now: Double, check: Check) -> Bool {
        guard let interval = check.interval else { return false }
        return now - last >= interval || last > now
    }

    // MARK: Releases

    /// The project's latest release, as GitHub describes it.
    static let releasesURL = "https://api.github.com/repos/tokenmeter1/Tokenmeter/releases/latest"

    struct Release: Equatable {
        let version: String
        /// File name to where it is downloaded from.
        let assets: [String: String]
    }

    /// The release in GitHub's answer (`tag_name` "v0.8.0", `assets` with `name` and `browser_download_url`), or
    /// nil when it isn't one. A draft or a prerelease is not offered.
    static func release(json: Data) -> Release? {
        guard let answer = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any], var tag = answer["tag_name"] as? String,
              answer["draft"] as? Bool != true, answer["prerelease"] as? Bool != true else { return nil }
        if tag.hasPrefix("v") || tag.hasPrefix("V") { tag.removeFirst() }
        guard tag.first?.isNumber == true else { return nil }
        var assets: [String: String] = [:]
        for asset in answer["assets"] as? [[String: Any]] ?? [] {
            if let name = asset["name"] as? String, let url = asset["browser_download_url"] as? String, url.hasPrefix("https://") || url.hasPrefix("http://") {
                assets[name] = url
            }
        }
        return Release(version: tag, assets: assets)
    }

    // MARK: Choosing

    /// A later version and where it can be had.
    struct Offer: Equatable, Sendable {
        enum Origin: Equatable, Sendable {
            /// A file in the updates folder, or one fetched before.
            case file(String)
            /// A member of the mesh, by its address in the list of machines, and its name.
            case member(address: String, name: String)
            /// A release's download.
            case release(url: String, checksumURL: String?)
        }
        let version: String
        let origin: Origin

        /// "the updates folder", "studio", "the releases": where it is from, for a person.
        var from: String {
            switch origin {
            case .file: return "the updates folder"
            case .member(_, let name): return name
            case .release: return "the releases"
            }
        }

        /// Files first, then members, then a download: the order of preference among equal versions.
        fileprivate var rank: Int {
            switch origin {
            case .file: return 0
            case .member: return 1
            case .release: return 2
            }
        }
    }

    /// The offer to take among these: the latest version later than `current`, from the nearest place that has it.
    static func best(_ offers: [Offer], current: String) -> Offer? {
        var best: Offer?
        for offer in offers where MacService.newer(offer.version, than: current) {
            guard let held = best else {
                best = offer
                continue
            }
            if MacService.newer(offer.version, than: held.version) || (!MacService.newer(held.version, than: offer.version) && offer.rank < held.rank) {
                best = offer
            }
        }
        return best
    }

    /// The offer a release makes to a platform: its service package, with its checksum file when there is one.
    static func offer(from release: Release, platform: String) -> Offer? {
        let name = ServicePackage.name(version: release.version, platform: platform) + ".tar.gz"
        guard let url = release.assets[name] else { return nil }
        return Offer(version: release.version, origin: .release(url: url, checksumURL: release.assets[name + ".sha256"]))
    }

    /// The checksum a `.sha256` file names ("<hex>  <file>"), in lower case, or nil when it isn't one.
    static func checksum(file text: String) -> String? {
        guard let word = text.split(whereSeparator: { $0.isWhitespace }).first.map({ $0.lowercased() }),
              word.count == 64, word.allSatisfy({ $0.isHexDigit }) else { return nil }
        return word
    }

    /// What is wrong with an unpacked package as an update of this machine, or nil when it fits: it has to be a
    /// service package for this platform, of the version it was offered as, later than what runs, and hold the
    /// program its manifest names.
    static func problem(manifest: ServicePackage.Manifest?, programSum: String, expected: String, platform: String, current: String, goingBack: Bool = false) -> String? {
        guard let manifest, manifest.name == "tokenmeter-service" else { return "It isn't a Tokenmeter service package." }
        if manifest.platform != platform { return "It is for \(manifest.platform), and this machine is \(platform)." }
        if manifest.version != expected { return "It holds version \(manifest.version), not \(expected)." }
        if !goingBack, !MacService.newer(manifest.version, than: current) { return "Version \(manifest.version) isn't later than the \(current) that runs here." }
        if manifest.sha256.lowercased() != programSum.lowercased() || programSum.isEmpty { return "Its program isn't the one its manifest names: the package is damaged or was changed." }
        return nil
    }

    /// What a look that a person asked for says when it found nothing later than `current`: where it looked and
    /// what each place had, so "Check Now" never ends in silence. `folderFiles` are the names in the updates folder
    /// (nil when the folder wasn't looked in); `asked` the other members asked and `answered` those that answered;
    /// `release` the latest release's version, "" when there is none for this platform, nil when the releases
    /// weren't looked in, and "?" when they couldn't be read.
    static func nothingFound(current: String, platform: String, folder: String, folderFiles: [String]?,
                             asked: Int, answered: Int, release: String?) -> String {
        var places: [String] = []
        if let folderFiles {
            let ours = folderFiles.compactMap { name -> String? in
                guard let parsed = ServicePackage.parse(fileName: name), parsed.platform == platform else { return nil }
                return parsed.version
            }
            let others = folderFiles.filter { ServicePackage.parse(fileName: $0) == nil && !$0.hasPrefix(".") && !$0.hasSuffix(".sha256") }
            let elsewhere = folderFiles.filter { ServicePackage.parse(fileName: $0).map { $0.platform != platform } ?? false }
            var said: String
            if let top = ours.max(by: { MacService.newer($1, than: $0) }) {
                said = "\(folder) holds \(top) at the latest"
            } else if folderFiles.isEmpty {
                said = "\(folder) is empty"
            } else {
                said = "\(folder) has no service package for \(platform)"
            }
            if !elsewhere.isEmpty { said += " (\(elsewhere.count == 1 ? "one is" : "\(elsewhere.count) are") for other systems)" }
            if !others.isEmpty {
                said += "; \(others.prefix(3).joined(separator: ", "))\(others.count > 3 ? " and \(others.count - 3) more" : "") \(others.count == 1 ? "isn't a service package" : "aren't service packages"), which are named tokenmeter-service-<version>-\(platform).tar.gz"
            }
            places.append(said)
        } else {
            places.append("\(folder) wasn't looked in (Look In is Releases)")
        }
        if asked == 0 {
            places.append("no other machine is in the mesh to ask")
        } else if answered == 0 {
            places.append("none of the \(asked) other machines answered")
        } else {
            places.append(answered == asked ? "no other machine has a later one" : "no other machine has a later one (\(asked - answered) of \(asked) didn't answer)")
        }
        switch release {
        case nil: places.append("the releases weren't looked in (Look In is Updates Folder)")
        case "?": places.append("the releases couldn't be read (no way out, or no release published yet)")
        case "": places.append("the latest release has no package for \(platform)")
        case let version?: places.append("the latest release is \(version)")
        }
        return "Nothing later than \(current) was found to download or install: " + places.joined(separator: "; ") + "."
    }

    /// What the updates folder holds for the other machines of the mesh, for a "Check Now" that found nothing for
    /// this one: the latest package of each other platform, and the members running an earlier version than the
    /// latest of them (which platform a member is isn't known here, so each is told to look; one that finds
    /// nothing for itself stays as it is). Nil when the folder holds nothing later than what any member runs.
    static func forOthers(current: String, platform: String, folder: String, folderFiles: [String],
                          members: [(name: String, version: String)]) -> (text: String, behind: [String])? {
        var latest: [String: String] = [:]
        for name in folderFiles {
            guard let parsed = ServicePackage.parse(fileName: name), parsed.platform != platform, !name.hasSuffix(".sha256") else { continue }
            if let held = latest[parsed.platform], !MacService.newer(parsed.version, than: held) { continue }
            latest[parsed.platform] = parsed.version
        }
        guard let top = latest.values.max(by: { MacService.newer($1, than: $0) }) else { return nil }
        let behind = members.filter { MacService.newer(top, than: $0.version) }
        guard !behind.isEmpty else { return nil }
        let held = latest.keys.sorted().map { "\(latest[$0]!) for \($0)" }.joined(separator: ", ")
        let names = behind.map { "\($0.name) (\($0.version))" }
        let who = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return ("This machine runs the latest it can find (\(current)). \(folder) holds \(held) for the other machines: "
                + "\(who) \(behind.count == 1 ? "was" : "were") told to look for it, and Update the Others installs it on them now.",
                behind.map(\.name))
    }

    /// How a member stands to the latest version known: "current", "older" or "newer".
    static func standing(of version: String, against latest: String) -> String {
        if MacService.newer(latest, than: version) { return "older" }
        return MacService.newer(version, than: latest) ? "newer" : "current"
    }
}

/// The Mac window and its background service can run different versions: an update through the mesh replaces
/// the service, never Tokenmeter.app. The sidebar says so instead of naming only one of them.
enum AppVersions {
    /// One under the other, so neither is cut beside the search glass.
    static func label(app: String, service: String) -> String { "App \(app)\nService \(service)" }

    /// Settings' "Service" row: the version that answers, and the installed one when it is another (an update in
    /// place that runs once the service starts again).
    static func serviceText(running: String?, installed: String?) -> String {
        let installed = installed.flatMap { $0.isEmpty ? nil : $0 }
        guard let running, !running.isEmpty else {
            return installed.map { "version \($0), not answering" } ?? "not installed"
        }
        if let installed, installed != running { return "version \(running) (\(installed) installed, runs after a restart)" }
        return "version \(running)"
    }

    static func explanation(app: String, service: String) -> String {
        if MacService.newer(service, than: app) {
            return "The background service was updated to \(service), and this window is still Tokenmeter.app \(app): the package it came in didn't carry the app (scripts/package.sh packs it in). Install Tokenmeter.app \(service) on this Mac to update the window too."
        }
        return "This window is Tokenmeter.app \(app) and the background service is the earlier \(service). Restart the service in Settings › General › Background Service to run the app's own copy."
    }
}
