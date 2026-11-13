#if canImport(Darwin)
import Darwin
#endif
import Foundation

/// This machine's memory: on the Mac read the way Activity Monitor does, on Linux from /proc (`LinuxSystem`).
enum SystemMemory {
    static var totalGB: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 }

    #if os(macOS)
    /// Memory macOS can hand out without swapping, as Activity Monitor computes it: everything except wired
    /// memory, compressed memory and app memory (anonymous pages that are not purgeable). Cached files and
    /// inactive pages count as available, because macOS reclaims them on demand.
    static func availableGB() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return totalGB / 2 }
        let appPages = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        let used = Double(UInt64(stats.wire_count) + UInt64(stats.compressor_page_count) + appPages) * Double(vm_kernel_page_size) / 1_073_741_824
        return max(0, totalGB - used)
    }

    /// 1 normal, 2 warning, 4 critical.
    static func pressure() -> Int {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 0
    }

    static func swapUsedGB() -> Double {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? Double(usage.xsu_used) / 1_073_741_824 : 0
    }
    #else
    /// Memory the kernel can hand out without swapping: its own MemAvailable estimate.
    static func availableGB() -> Double { LinuxSystem.availableGB() ?? totalGB / 2 }
    /// 1 normal, 2 warning, 4 critical, from the kernel's pressure stall information.
    static func pressure() -> Int { LinuxSystem.pressure() }
    static func swapUsedGB() -> Double { LinuxSystem.swapUsedGB() }
    #endif
}
