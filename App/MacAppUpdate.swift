import Foundation

/// Tokenmeter.app, updated along with the service. A Mac service package can carry the app
/// (`Tokenmeter.app` beside the program, its main executable's SHA-256 in the manifest's `app`). When it does,
/// the service that installs the package also puts the app in the place of the one on this Mac, quits the
/// running window and opens the new one once the new service runs. Without it, only the service is updated
/// and the sidebar shows both versions (see `AppVersions`).
///
/// The app says where it is: each time it opens it writes its own path to `recordFile`, since the service
/// itself has no way to know which copy is the one in use.
enum MacAppUpdate {
    static let bundleName = "Tokenmeter.app"
    /// The app's own program inside the bundle, whose checksum the manifest names.
    static let executable = "Contents/MacOS/Tokenmeter"
    /// The process name of the running window, as `pgrep -x` sees it (the service is `tokenmeter`).
    static let processName = "Tokenmeter"

    /// The bundle id and version an Info.plist names, or nil when it names none.
    static func info(plist: Data) -> (id: String, version: String)? {
        guard let object = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any],
              let id = object["CFBundleIdentifier"] as? String, let version = object["CFBundleShortVersionString"] as? String else { return nil }
        return (id, version)
    }

    /// What is wrong with the app a package carries, or nil when it is the Tokenmeter.app of `version` its
    /// manifest names.
    static func problem(info: (id: String, version: String)?, executableSum: String, expectedSum: String?, version: String) -> String? {
        guard let info, info.id == MacService.appDomain else { return "The Tokenmeter.app it carries isn't Tokenmeter." }
        if info.version != version { return "The Tokenmeter.app it carries is version \(info.version), not \(version)." }
        guard let expectedSum, !expectedSum.isEmpty else { return "Its manifest doesn't name the Tokenmeter.app it carries." }
        if executableSum.isEmpty || executableSum.lowercased() != expectedSum.lowercased() {
            return "The Tokenmeter.app it carries isn't the one its manifest names: the package is damaged or was changed."
        }
        return nil
    }

    /// Where to look for the app in use, the place it last said first.
    static func candidates(recorded: String?, home: String) -> [String] {
        var places: [String] = []
        if let recorded = recorded?.trimmingCharacters(in: .whitespacesAndNewlines), recorded.hasSuffix(".app"), !recorded.isEmpty {
            places.append(recorded)
        }
        for place in ["/Applications/" + bundleName, home + "/Applications/" + bundleName] where !places.contains(place) {
            places.append(place)
        }
        return places
    }

    /// Whether the app at a path should be replaced by `version`: only an earlier one is, and only an app that
    /// isn't run from a disk image or a build folder somebody is working in (one inside a `.build` or a
    /// mounted volume is left alone).
    static func replaces(installed: String, path: String, with version: String) -> Bool {
        guard MacService.newer(version, than: installed) else { return false }
        return !path.hasPrefix("/Volumes/") && !path.contains("/.build/")
    }

    #if os(macOS)
    /// Where the app writes its path, beside the service.
    static var recordFile: URL { MacService.folder.appendingPathComponent("app-path") }
    /// The app that ran before the last update, kept for Go Back.
    static var previous: URL { MacService.folder.appendingPathComponent(bundleName + ".previous") }

    /// Written by the app each time it opens.
    static func record(bundlePath: String) {
        guard bundlePath.hasSuffix(".app") else { return }
        if (try? String(contentsOf: recordFile, encoding: .utf8)) == bundlePath { return }
        try? FileManager.default.createDirectory(at: MacService.folder, withIntermediateDirectories: true)
        try? bundlePath.write(to: recordFile, atomically: true, encoding: .utf8)
    }

    /// The app in use on this Mac and its version, or nil when there is none (a Mac with the service alone).
    static func installed() -> (path: String, version: String)? {
        let recorded = try? String(contentsOf: recordFile, encoding: .utf8)
        for path in candidates(recorded: recorded, home: FileManager.default.homeDirectoryForCurrentUser.path) {
            guard let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"), let found = info(plist: data),
                  found.id == MacService.appDomain else { continue }
            return (path, found.version)
        }
        return nil
    }
    #endif
}
