import Foundation

/// The service package's names, the Mac service's launchd job and which version is later.
extension Tests {
    static func servicePackage() {
        expect(MacService.newer("0.7.13", than: "0.7.9"), "versions compare by their numbers, not as text")
        expect(MacService.newer("0.8.0", than: "0.7.13") && MacService.newer("1.0", than: "0.9.9"), "a later minor or major wins")
        expect(!MacService.newer("0.7.13", than: "0.7.13") && !MacService.newer("0.7", than: "0.7.0"), "the same version isn't later, however it is written")
        expect(!MacService.newer("", than: "0.7.13") && MacService.newer("0.7.13", than: ""), "an unknown version is the earliest")
        expect(MacService.newer("0.8.0-beta", than: "0.7.99"), "a suffix doesn't hide the number")

        let agent = MacService.plist(program: "/Users/j/Library/Application Support/Tokenmeter/service/tokenmeter")
        expect(agent.contains("<key>Label</key><string>io.github.tokenmeter1.tokenmeter.service</string>"), "the job's label")
        expect(agent.contains("<array><string>/Users/j/Library/Application Support/Tokenmeter/service/tokenmeter</string><string>serve</string></array>"),
               "it runs the installed program with serve")
        expect(agent.contains("<key>RunAtLoad</key><true/>") && !agent.contains("UserName"), "a launch agent starts when loaded, as whoever logs in")
        let daemon = MacService.plist(program: "/Users/a&b/tokenmeter", user: "a&b", home: "/Users/a&b")
        expect(daemon.contains("<key>UserName</key><string>a&amp;b</string>") && daemon.contains("<key>HOME</key><string>/Users/a&amp;b</string>"),
               "a launch daemon names who it runs as and their home, written as XML")

        equal(ServicePackage.name(version: "0.7.13", platform: "linux-aarch64"), "tokenmeter-service-0.7.13-linux-aarch64", "a package's name")
        let parsed = ServicePackage.parse(fileName: "tokenmeter-service-0.7.13-linux-aarch64.tar.gz")
        expect(parsed?.version == "0.7.13" && parsed?.platform == "linux-aarch64", "and read back from a file's name")
        expect(ServicePackage.parse(fileName: "tokenmeter-service-0.8.0-macos-arm64.tgz")?.platform == "macos-arm64", "a .tgz too")
        expect(ServicePackage.parse(fileName: "Tokenmeter-0.7.13-linux-x86_64.tar.gz") == nil, "the app's download isn't a service package")
        expect(ServicePackage.parse(fileName: "tokenmeter-service-latest.tar.gz") == nil, "nor is a name without a version and a platform")
        #if os(Linux)
        expect(ServicePackage.platform.hasPrefix("linux-") && ["linux-x86_64", "linux-aarch64"].contains(ServicePackage.platform), "this build's platform")
        #endif
        equal(ServicePackage.line, "Tokenmeter \(StatusReport.appVersion) (\(ServicePackage.platform))", "what tokenmeter version prints")
        let manifest = try? JSONDecoder().decode(ServicePackage.Manifest.self, from: Data(#"{"name": "tokenmeter-service", "version": "0.7.13", "os": "linux", "arch": "x86_64", "sha256": "ab"}"#.utf8))
        expect(manifest?.platform == "linux-x86_64" && manifest?.version == "0.7.13", "the manifest the package script writes is read")
    }
}
