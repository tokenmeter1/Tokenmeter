import Foundation

/// Updates: when a machine looks, what it takes among what is offered, and whether a package fits.
extension Tests {
    static func updates() {
        typealias Offer = Updates.Offer
        let day = 86_400.0
        expect(!Updates.due(last: 0, now: 1e9, check: .off), "switched off, a machine never looks by itself")
        expect(Updates.due(last: 0, now: 1e9, check: .daily), "a machine that never looked is due")
        expect(!Updates.due(last: 1e9 - day + 60, now: 1e9, check: .daily) && Updates.due(last: 1e9 - day, now: 1e9, check: .daily), "daily means a day apart")
        expect(!Updates.due(last: 1e9 - day - 60, now: 1e9, check: .twoDays) && Updates.due(last: 1e9 - 2 * day, now: 1e9, check: .twoDays), "every two days")
        expect(Updates.due(last: 2e9, now: 1e9, check: .daily), "a last look in the future (a clock set back) doesn't stop the looking")

        let settings = Updates.Settings()
        expect(settings.check == .daily && settings.source == .both && settings.action == .download, "the defaults: daily, both, download and tell")
        var theirs = settings
        theirs.action = .install
        theirs.changed = 50
        equal(Updates.later(theirs, than: settings), theirs, "a member's later change is taken")
        var mine = settings
        mine.check = .off
        mine.changed = 60
        expect(Updates.later(theirs, than: mine) == nil && Updates.later(nil, than: mine) == nil, "an earlier change, or none from an old Tokenmeter, changes nothing")
        let old = try? JSONDecoder().decode(Updates.Settings.self, from: Data(#"{"check": "weekly", "action": "install", "changed": 7}"#.utf8))
        expect(old?.check == .daily && old?.action == .install && old?.source == .both && old?.changed == 7, "a value this version doesn't know reads as the default")
        expect(Updates.Source.folder.folder && !Updates.Source.folder.releases && Updates.Source.both.releases && !Updates.Source.releases.folder, "where a machine looks")

        let github = #"{"tag_name": "v0.8.1", "draft": false, "prerelease": false, "assets": [{"name": "tokenmeter-service-0.8.1-linux-aarch64.tar.gz", "browser_download_url": "https://example.com/a.tar.gz"}, {"name": "tokenmeter-service-0.8.1-linux-aarch64.tar.gz.sha256", "browser_download_url": "https://example.com/a.sha256"}, {"name": "Tokenmeter-0.8.1.dmg", "browser_download_url": "https://example.com/t.dmg"}, {"name": "x", "browser_download_url": "ftp://example.com/x"}]}"#
        let release = Updates.release(json: Data(github.utf8))
        expect(release?.version == "0.8.1" && release?.assets.count == 3, "a release's version and its downloads")
        expect(Updates.release(json: Data(#"{"tag_name": "v0.9.0", "prerelease": true}"#.utf8)) == nil && Updates.release(json: Data(#"{"message": "Not Found"}"#.utf8)) == nil
               && Updates.release(json: Data(#"{"tag_name": "nightly"}"#.utf8)) == nil, "a prerelease, a missing release or a tag that is no version offers nothing")
        if let release {
            equal(Updates.offer(from: release, platform: "linux-aarch64"),
                  Offer(version: "0.8.1", origin: .release(url: "https://example.com/a.tar.gz", checksumURL: "https://example.com/a.sha256")), "the release's package for a platform, with its checksum")
            expect(Updates.offer(from: release, platform: "macos-arm64") == nil, "a release without a package for this platform offers nothing")
        }

        let folder = Offer(version: "0.8.1", origin: .file("/u/tokenmeter-service-0.8.1-linux-x86_64.tar.gz"))
        let member = Offer(version: "0.8.1", origin: .member(address: "studio:7733", name: "studio"))
        let download = Offer(version: "0.8.1", origin: .release(url: "https://example.com/a", checksumURL: nil))
        let newest = Offer(version: "0.8.2", origin: .release(url: "https://example.com/b", checksumURL: nil))
        equal(Updates.best([download, member, folder], current: "0.8.0"), folder, "of one version, the file here is taken before a member's and a download")
        equal(Updates.best([download, member], current: "0.8.0"), member, "and a member's before a download")
        equal(Updates.best([folder, member, newest], current: "0.8.0"), newest, "the latest version wins wherever it is")
        expect(Updates.best([folder, member], current: "0.8.1") == nil && Updates.best([folder], current: "0.9.0") == nil && Updates.best([], current: "0.8.0") == nil,
               "nothing is taken that isn't later than what runs")
        equal(folder.from, "the updates folder", "where an offer is from, for a person")
        equal(member.from, "studio", "a member by its name")

        equal(Updates.checksum(file: "AB12" + String(repeating: "0", count: 60) + "  tokenmeter-service-0.8.1-linux-x86_64.tar.gz\n"), "ab12" + String(repeating: "0", count: 60), "a checksum file's sum")
        expect(Updates.checksum(file: "<html>Not Found</html>") == nil && Updates.checksum(file: "") == nil, "anything else is no checksum")

        let manifest = ServicePackage.Manifest(name: "tokenmeter-service", version: "0.8.1", os: "linux", arch: "x86_64", sha256: "AA")
        func problem(_ m: ServicePackage.Manifest?, sum: String = "aa", expected: String = "0.8.1", platform: String = "linux-x86_64", current: String = "0.8.0", back: Bool = false) -> String? {
            Updates.problem(manifest: m, programSum: sum, expected: expected, platform: platform, current: current, goingBack: back)
        }
        expect(problem(manifest) == nil, "a package that is what it says fits")
        expect(problem(nil) != nil, "a package without a manifest doesn't")
        expect(problem(manifest, platform: "linux-aarch64")?.contains("linux-x86_64") == true, "nor one for another platform")
        expect(problem(manifest, expected: "0.8.2") != nil, "nor one of another version than was offered")
        expect(problem(manifest, current: "0.8.1") != nil && problem(manifest, current: "0.9.0") != nil, "nor one that isn't later than what runs")
        expect(problem(manifest, current: "0.9.0", back: true) == nil, "going back takes an earlier one")
        expect(problem(manifest, sum: "bb") != nil && problem(manifest, sum: "") != nil, "nor one whose program isn't the one its manifest names")

        equal(Updates.standing(of: "0.8.0", against: "0.8.1"), "older", "a member behind")
        equal(Updates.standing(of: "0.8.1", against: "0.8.1"), "current", "a member up to date")
        equal(Updates.standing(of: "0.9.0", against: "0.8.1"), "newer", "a member ahead")

        func nothing(_ files: [String]?, asked: Int = 2, answered: Int = 2, release: String? = "?") -> String {
            Updates.nothingFound(current: "0.8.53", platform: "macos-arm64", folder: "~/.tokenmeter/updates", folderFiles: files,
                                 asked: asked, answered: answered, release: release)
        }
        expect(nothing([]).hasPrefix("Nothing later than 0.8.53") && nothing([]).contains("~/.tokenmeter/updates is empty"), "Check Now with an empty folder says so")
        expect(nothing(["tokenmeter-service-0.8.53-linux-x86_64.tar.gz"]).contains("no service package for macos-arm64 (one is for other systems)"), "only another system's package")
        expect(nothing(["Tokenmeter-0.8.53.dmg"]).contains("Tokenmeter-0.8.53.dmg isn't a service package"), "a DMG in the folder is named as not a service package")
        expect(nothing(["tokenmeter-service-0.8.50-macos-arm64.tar.gz", "tokenmeter-service-0.8.50-macos-arm64.tar.gz.sha256"]).contains("holds 0.8.50 at the latest"), "an earlier package, checksum files not counted")
        expect(nothing(nil, release: nil).contains("wasn't looked in") && nothing(nil, release: nil).contains("releases weren't looked in"), "places not looked in")
        expect(nothing([], asked: 0).contains("no other machine is in the mesh"), "alone")
        expect(nothing([], asked: 2, answered: 0).contains("none of the 2 other machines answered"), "nobody answered")
        expect(nothing([], release: "0.8.40").contains("latest release is 0.8.40") && nothing([]).contains("couldn't be read"), "the releases")

        equal(AppVersions.serviceText(running: "0.8.56", installed: "0.8.56"), "version 0.8.56", "the service answering")
        equal(AppVersions.serviceText(running: nil, installed: "0.8.56"), "version 0.8.56, not answering", "installed, not answering")
        equal(AppVersions.serviceText(running: nil, installed: nil), "not installed", "none")
        expect(AppVersions.serviceText(running: "0.8.55", installed: "0.8.56").contains("0.8.56 installed"), "a later one waiting for a restart")
        equal(AppVersions.label(app: "0.8.1", service: "0.8.53"), "App 0.8.1\nService 0.8.53", "the sidebar names both when they differ, one under the other")
        expect(AppVersions.explanation(app: "0.8.1", service: "0.8.53").contains("Install Tokenmeter.app 0.8.53"), "a later service: install the app")
        expect(AppVersions.explanation(app: "0.8.53", service: "0.8.1").contains("Restart the service"), "an earlier service: restart it")

        let plist = Data(#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>io.github.tokenmeter1.tokenmeter</string><key>CFBundleShortVersionString</key><string>0.8.55</string></dict></plist>"#.utf8)
        let info = MacAppUpdate.info(plist: plist)
        expect(info?.id == MacService.appDomain && info?.version == "0.8.55", "the app's Info.plist reads")
        expect(MacAppUpdate.problem(info: info, executableSum: "AB", expectedSum: "ab", version: "0.8.55") == nil, "a carried app that is what the manifest says fits")
        expect(MacAppUpdate.problem(info: info, executableSum: "ab", expectedSum: nil, version: "0.8.55") != nil, "an app the manifest doesn't name doesn't")
        expect(MacAppUpdate.problem(info: info, executableSum: "cd", expectedSum: "ab", version: "0.8.55") != nil, "nor a changed one")
        expect(MacAppUpdate.problem(info: info, executableSum: "ab", expectedSum: "ab", version: "0.8.56") != nil, "nor one of another version")
        expect(MacAppUpdate.problem(info: ("other.app", "0.8.55"), executableSum: "ab", expectedSum: "ab", version: "0.8.55") != nil, "nor another app")
        equal(MacAppUpdate.candidates(recorded: "/Users/j/src/Tokenmeter/Tokenmeter.app\n", home: "/Users/j"),
              ["/Users/j/src/Tokenmeter/Tokenmeter.app", "/Applications/Tokenmeter.app", "/Users/j/Applications/Tokenmeter.app"], "the copy that last opened first")
        equal(MacAppUpdate.candidates(recorded: nil, home: "/Users/j"), ["/Applications/Tokenmeter.app", "/Users/j/Applications/Tokenmeter.app"], "else the usual places")
        expect(MacAppUpdate.replaces(installed: "0.8.1", path: "/Applications/Tokenmeter.app", with: "0.8.55"), "an earlier app is replaced")
        expect(!MacAppUpdate.replaces(installed: "0.8.55", path: "/Applications/Tokenmeter.app", with: "0.8.55"), "the same version isn't")
        expect(!MacAppUpdate.replaces(installed: "0.8.1", path: "/Volumes/Tokenmeter/Tokenmeter.app", with: "0.8.55"), "nor one on a disk image")
        let carried = try? JSONDecoder().decode(ServicePackage.Manifest.self, from: Data(#"{"name": "tokenmeter-service", "version": "0.8.55", "os": "macos", "arch": "arm64", "sha256": "aa", "app": "bb"}"#.utf8))
        let plain = try? JSONDecoder().decode(ServicePackage.Manifest.self, from: Data(#"{"name": "tokenmeter-service", "version": "0.8.55", "os": "linux", "arch": "x86_64", "sha256": "aa"}"#.utf8))
        expect(carried?.app == "bb" && plain != nil && plain?.app == nil, "a manifest with and without the app reads")

        // The KDE window's own version, which it shows beside the service's, is bumped with the rest.
        if let pages = FileManager.default.contents(atPath: "Linux/kde/app/AppVersion.js") {
            expect(String(decoding: pages, as: UTF8.self).contains("var version = \"\(StatusReport.releaseVersion)\""),
                   "Linux/kde/app/AppVersion.js says StatusReport.releaseVersion")
        }

        // J's folder on Linux 0.8.75: the Mac package of 0.8.75 is for the Macs still on 0.8.53.
        let jFolder = ["Tokenmeter-0.8.75.dmg", "tokenmeter-service-0.8.53-macos-arm64.tar.gz", "tokenmeter-service-0.8.75-macos-arm64.tar.gz",
                      "tokenmeter-service-0.8.75-macos-arm64.tar.gz.sha256", "tokenmeter-service-0.8.53-linux-x86_64.tar.gz"]
        let macs = [(name: "jacquess-Mac-Mini", version: "0.8.53"), (name: "jacquess-Mac-Studio", version: "0.8.53")]
        let others = Updates.forOthers(current: "0.8.75", platform: "linux-x86_64", folder: "~/.tokenmeter/updates", folderFiles: jFolder, members: macs)
        equal(others?.behind ?? [], ["jacquess-Mac-Mini", "jacquess-Mac-Studio"], "the Macs behind the Mac package here are told to look")
        expect(others?.text.contains("0.8.75 for macos-arm64") == true && others?.text.contains("Update the Others") == true, "and Check Now says so")
        expect(Updates.forOthers(current: "0.8.75", platform: "linux-x86_64", folder: "f", folderFiles: jFolder,
                                 members: [(name: "mini", version: "0.8.75")]) == nil, "nobody behind: nothing to say")
        expect(Updates.forOthers(current: "0.8.75", platform: "linux-x86_64", folder: "f", folderFiles: ["tokenmeter-service-0.8.75-linux-x86_64.tar.gz"],
                                 members: macs) == nil, "only this machine's own packages: nothing for the others")

        #if os(Linux) || TOKENMETER_SERVICE
        // J's Macs (0.8.89) were told to look by Check Now on jampc and stayed "checking" there forever.
        let now = Date()
        let told = UpdateStore.Note(version: "0.8.89", phase: "checking", problem: "", said: now.addingTimeInterval(-300))
        equal(UpdateStore.shown(told, version: "0.8.89", following: false, now: now).phase, "idle", "a look told long ago is over")
        equal(UpdateStore.shown(told, version: "0.8.89", following: true, now: now).phase, "checking", "while followed it stands as said")
        let fresh = UpdateStore.Note(version: "0.8.89", phase: "checking", problem: "", said: now.addingTimeInterval(-10))
        equal(UpdateStore.shown(fresh, version: "0.8.89", following: false, now: now).phase, "checking", "a look just told still shows")
        let found = UpdateStore.Note(version: "0.8.89", phase: "idle", problem: "", found: "0.8.97", said: now)
        equal(UpdateStore.shown(found, version: "0.8.89", following: false, now: now).problem, "found 0.8.97, not installed yet", "what it found says so")
        let installing = UpdateStore.Note(version: "0.8.89", phase: "installing", problem: "", said: now.addingTimeInterval(-300))
        equal(UpdateStore.shown(installing, version: "0.8.89", following: false, now: now).phase, "installing", "only a look runs out")
        let earlier = try? JSONDecoder().decode(UpdateStore.HandOver.self, from: Data(#"{"version": "", "sha256": "", "running": "0.8.89", "phase": "idle", "problem": ""}"#.utf8))
        expect(earlier != nil && earlier?.found == nil, "a member from before found still answers")
        #endif

        let sync = try? JSONDecoder().decode(MeshSync.self, from: Data(#"{"members": [], "requests": [], "reach": {}}"#.utf8))
        expect(sync != nil && sync?.settings == nil, "the lists of a Tokenmeter from before updates still read")
    }
}
