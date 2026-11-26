import Foundation

/// The service package: Tokenmeter's service for one kind of machine, built once (scripts/package-service.sh)
/// and the same file everywhere it is needed. It is what a machine without a desktop installs, what the app
/// packages carry inside, and what one machine hands another when it installs or updates it. A package is
/// `tokenmeter-service-<version>-<os>-<arch>.tar.gz`, holding the `tokenmeter` program, `install.sh`, a
/// `version` file and `manifest.json` (`Manifest`).
enum ServicePackage {
    /// "linux", "macos" or "windows": the kind of system this service was built for.
    static var os: String {
        #if os(Linux)
        return "linux"
        #elseif os(Windows)
        return "windows"
        #else
        return "macos"
        #endif
    }

    /// The processor this service was built for, as `uname -m` names it there: "x86_64" or "aarch64" on Linux,
    /// "arm64" or "x86_64" on a Mac.
    static var arch: String {
        #if arch(x86_64)
        return "x86_64"
        #elseif os(Linux)
        return "aarch64"
        #else
        return "arm64"
        #endif
    }

    /// "linux-x86_64", "linux-aarch64", "macos-arm64": what a package must say to run on this machine.
    static var platform: String { os + "-" + arch }

    static func name(version: String, platform: String) -> String { "tokenmeter-service-\(version)-\(platform)" }

    struct Manifest: Codable, Equatable {
        var name: String
        var version: String
        var os: String
        var arch: String
        /// The SHA-256 of the `tokenmeter` program, in hex.
        var sha256: String
        /// On a Mac, the SHA-256 of the program of the Tokenmeter.app the package carries beside the service
        /// (`MacAppUpdate`); nil when it carries none.
        var app: String? = nil

        var platform: String { os + "-" + arch }
    }

    /// The version and platform a package's file name says ("tokenmeter-service-0.7.13-linux-aarch64.tar.gz"),
    /// or nil when it isn't a service package's name.
    static func parse(fileName: String) -> (version: String, platform: String)? {
        var name = fileName
        for ending in [".tar.gz", ".tgz"] where name.hasSuffix(ending) { name.removeLast(ending.count) }
        let prefix = "tokenmeter-service-"
        guard name.hasPrefix(prefix) else { return nil }
        let parts = name.dropFirst(prefix.count).split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].first?.isNumber == true, parts[1].contains("-") else { return nil }
        return (parts[0], parts[1])
    }

    /// What `tokenmeter version` prints.
    static var line: String { "Tokenmeter \(StatusReport.appVersion) (\(platform))" }
}
