#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

enum AppPaths {
    static let support: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Tokenmeter")
        // This app was called Kapitsa Monitor before. The first time it runs as Tokenmeter it copies that
        // folder whole (usage history, per-server usage), so nothing is lost. Copied, not moved, so an old build
        // still opens.
        let previous = base.appendingPathComponent("Kapitsa Monitor")
        if !fm.fileExists(atPath: url.path), fm.fileExists(atPath: previous.path) {
            try? fm.copyItem(at: previous, to: url)
        }
        // Before that it began as a fork of Nearloop (formerly Kapitsa Library). The first time it runs, it copies
        // that app's usage history. Copied, not moved, so an installed Nearloop keeps working.
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            if let legacy = ["Nearloop", "Kapitsa Library"].map(base.appendingPathComponent).first(where: { fm.fileExists(atPath: $0.path) }) {
                for name in ["usage.json"] {
                    let source = legacy.appendingPathComponent(name)
                    if fm.fileExists(atPath: source.path) { try? fm.copyItem(at: source, to: url.appendingPathComponent(name)) }
                }
            }
        }
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static func folder(_ name: String) -> URL {
        let url = support.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// UserDefaults keys shared with the Settings view's @AppStorage.
enum Prefs {
    static let defaults: UserDefaults = {
        #if os(macOS) && TOKENMETER_SERVICE
        // The background service keeps the app's settings, whichever way it was started (see MacService).
        let defaults = Bundle.main.bundleIdentifier == nil ? UserDefaults(suiteName: MacService.appDomain) ?? .standard : .standard
        #else
        let defaults = UserDefaults.standard
        #endif
        // Settings from when this app was Kapitsa Monitor (saved engines, server card order, preferences) carry
        // over once. They come first, so its own Nearloop migration flag comes with them and isn't repeated.
        if !defaults.bool(forKey: "migratedFromKapitsaMonitor") {
            defaults.set(true, forKey: "migratedFromKapitsaMonitor")
            for (key, value) in defaults.persistentDomain(forName: "io.github.tokenmeter1.kapitsamonitor") ?? [:]
            where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        // Settings from Nearloop (and before it Kapitsa Library), kept under their bundle IDs, carry over once.
        if !defaults.bool(forKey: "migratedFromNearloop") {
            defaults.set(true, forKey: "migratedFromNearloop")
            for domain in ["com.adityak2128.nearloop", "com.adityak2128.kapitsa-library"] {
                for (key, value) in defaults.persistentDomain(forName: domain) ?? [:] where defaults.object(forKey: key) == nil {
                    defaults.set(value, forKey: key)
                }
            }
        }
        return defaults
    }()
    /// Kapitsa engines added in the sidebar, read straight from the saved list so code off the main actor can use it.
    static var kapitsaEngines: [EngineConfig] {
        guard let data = defaults.data(forKey: EngineConfigStore.key),
              let saved = try? JSONDecoder().decode([EngineConfig].self, from: data) else { return [] }
        return saved.filter { $0.kind == .kapitsa }
    }
    /// The first Kapitsa engine added for this Mac.
    private static var localKapitsa: EngineConfig? { kapitsaEngines.first { OMLX.isLoopback($0.server) } }

    /// The port watched for a server that has no control socket (an older Kapitsa): the local Kapitsa engine's port.
    /// Before engines were added in the sidebar it was a setting, which still applies when no engine is added.
    static var port: Int {
        if let engine = localKapitsa { return engine.port }
        let v = defaults.integer(forKey: "port"); return (1024...65535).contains(v) ? v : 8000
    }
    /// Kapitsa data folders other than the default (KAPITSA_HOME): where their run/ and logs/ folders are. Set per
    /// Kapitsa engine; the old single setting still counts.
    static var runtimeFolders: [String] {
        (kapitsaEngines.compactMap(\.dataFolder) + [defaults.string(forKey: "runtimeFolder") ?? ""]).filter { !$0.isEmpty }
    }
    /// The key the server on the watched port expects, for asking it which model it serves.
    static var apiKey: String { localKapitsa.map { $0.apiKey ?? "" } ?? defaults.string(forKey: "apiKey") ?? "" }
}

enum Kapitsa {
    struct Failure: LocalizedError { let errorDescription: String? }

    /// Kapitsa's data folder: `KAPITSA_HOME`, by default ~/.cache/kapitsa.
    static var home: URL {
        if let custom = Prefs.runtimeFolders.first { return URL(fileURLWithPath: custom) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/kapitsa")
    }

    /// Every data folder a server might use: those set on Kapitsa engines, KAPITSA_HOME, and the default.
    static var homes: [URL] {
        let candidates = (Prefs.runtimeFolders + [ProcessInfo.processInfo.environment["KAPITSA_HOME"]].compactMap { $0 })
            .map { URL(fileURLWithPath: $0) } + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/kapitsa")]
        return candidates.reduce(into: [URL]()) { list, url in
            if !list.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) { list.append(url) }
        }
    }

    /// The log `kapitsa serve` writes for a port: the first data folder that has one.
    static func serveLog(port: Int) -> String {
        let paths = homes.map { $0.appendingPathComponent("logs/serve-\(port).log").path }
        return paths.first { FileManager.default.fileExists(atPath: $0) } ?? paths.last!
    }

    struct Output { let code: Int32; let output: String }

    @discardableResult
    static func runSync(_ executable: String, _ arguments: [String], env: [String: String]? = nil,
                        directory: URL? = nil, timeout: TimeInterval) throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let env { process.environment = env }
        if let directory { process.currentDirectoryURL = directory }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        // The deadline covers the process itself, not only its output: a child can close its pipes and keep running.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        let deadline = DispatchTime.now() + timeout
        let reader = DispatchQueue.global()
        let data = SendableBox(Data())
        let done = DispatchSemaphore(value: 0)
        reader.async {
            data.value = pipe.fileHandleForReading.readDataToEndOfFile()
            // Closed here, by the reader, once it is done: on Linux the pipe is otherwise never closed, and a
            // service that runs nvidia-smi every few seconds ran out of open files within the hour.
            try? pipe.fileHandleForReading.close()
            done.signal()
        }
        if done.wait(timeout: deadline) == .timedOut || exited.wait(timeout: deadline) == .timedOut {
            process.terminate()
            throw Failure(errorDescription: "\(URL(fileURLWithPath: executable).lastPathComponent) \(arguments.first ?? "") timed out")
        }
        return Output(code: process.terminationStatus, output: String(decoding: data.value, as: UTF8.self))
    }
}
