#if os(Windows)
import Foundation
#if canImport(WinSDK)
import WinSDK
#endif

/// The few calls into Windows itself that the service needs, each behind a plain Swift function so nothing
/// else has to know the Windows SDK: memory, the processors' time and a volume's free space.
enum WindowsCalls {
    struct Memory {
        var totalGB: Double
        var availableGB: Double
        /// The share of physical memory in use, 0 to 100, as Windows counts it.
        var loadPercent: Double
        var pageFileUsedGB: Double
    }

    /// The time all processors together have spent idle and at work since the machine started, in seconds.
    struct ProcessorTime {
        var idle: Double
        var busy: Double
    }

    #if canImport(WinSDK)
    static func memory() -> Memory? {
        var status = MEMORYSTATUSEX()
        status.dwLength = DWORD(MemoryLayout<MEMORYSTATUSEX>.size)
        guard GlobalMemoryStatusEx(&status).boolValue else { return nil }
        let gib = 1_073_741_824.0
        // The page file figures count physical memory too: what is beyond it is the page file's own.
        let pageTotal = max(0, Double(status.ullTotalPageFile) - Double(status.ullTotalPhys))
        let pageFree = max(0, Double(status.ullAvailPageFile) - Double(status.ullAvailPhys))
        return Memory(totalGB: Double(status.ullTotalPhys) / gib, availableGB: Double(status.ullAvailPhys) / gib,
                      loadPercent: Double(status.dwMemoryLoad), pageFileUsedGB: max(0, pageTotal - pageFree) / gib)
    }

    private static func seconds(_ time: FILETIME) -> Double {
        // A FILETIME counts 100-nanosecond steps in two halves.
        (Double(time.dwHighDateTime) * 4_294_967_296 + Double(time.dwLowDateTime)) / 10_000_000
    }

    static func processorTime() -> ProcessorTime? {
        var idle = FILETIME()
        var kernel = FILETIME()
        var user = FILETIME()
        guard GetSystemTimes(&idle, &kernel, &user).boolValue else { return nil }
        // Kernel time includes the idle time.
        let idleSeconds = seconds(idle)
        return ProcessorTime(idle: idleSeconds, busy: max(0, seconds(kernel) - idleSeconds) + seconds(user))
    }

    /// The processor seconds this process has used, in the kernel and outside it.
    static func ownProcessorSeconds() -> Double {
        var created = FILETIME()
        var exited = FILETIME()
        var kernel = FILETIME()
        var user = FILETIME()
        guard GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user).boolValue else { return 0 }
        return seconds(kernel) + seconds(user)
    }

    /// The bytes free to this user and the size of the volume `path` is on.
    static func diskSpace(_ path: String) -> (free: Double, total: Double)? {
        var free = ULARGE_INTEGER()
        var total = ULARGE_INTEGER()
        let found = path.withCString(encodedAs: UTF16.self) { GetDiskFreeSpaceExW($0, &free, &total, nil).boolValue }
        guard found else { return nil }
        return (Double(free.QuadPart), Double(total.QuadPart))
    }

    nonisolated(unsafe) private static var stopWork: (() -> Void)?

    /// Runs `work` when the console is asked to stop the service: Ctrl+C, Ctrl+Break, or its window closing.
    static func onStop(_ work: @escaping () -> Void) {
        stopWork = work
        SetConsoleCtrlHandler({ _ in
            WindowsCalls.stopWork?()
            return true
        }, true)
    }
    #else
    // Where the Windows SDK isn't there (the stand-in build that checks this file's callers on Linux).
    static func memory() -> Memory? { nil }
    static func processorTime() -> ProcessorTime? { nil }
    static func ownProcessorSeconds() -> Double { 0 }
    static func diskSpace(_ path: String) -> (free: Double, total: Double)? { nil }
    static func onStop(_ work: @escaping () -> Void) {}
    #endif
}
#endif
