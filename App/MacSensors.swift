#if os(macOS)
import Foundation
import Darwin
import IOKit

/// The Mac's own controller for power and cooling (the SMC), asked the way the system's own tools ask it: no
/// administrator rights, and nothing is ever written to it. It gives what the chip's energy counters can't: what the
/// whole machine draws, and how fast each fan turns. A key the Mac doesn't have reads as nothing.
final class MacSMC: @unchecked Sendable {
    static let shared = MacSMC()

    private let lock = NSLock()
    private var connection: io_connect_t = 0
    private var tried = false
    /// How many fans the Mac says it has, asked once.
    private var fanCount: Int?

    /// The controller's one message, 80 bytes, by the place of each part in it (the layout of SMCKeyData_t in
    /// Apple's PowerManagement sources): the key, the size and type of its value, the result, the command, the value.
    private enum Place {
        static let size = 80
        static let key = 0
        static let dataSize = 28
        static let dataType = 32
        static let result = 40
        static let command = 42
        static let bytes = 48
    }
    private static let readInfo: UInt8 = 9
    private static let readBytes: UInt8 = 5
    /// The selector every key read goes through.
    private static let handleKey: UInt32 = 2

    /// A four-letter key or type as the number the controller takes.
    private static func code(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    private func open() -> Bool {
        if tried { return connection != 0 }
        tried = true
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == KERN_SUCCESS else { return false }
        connection = opened
        return true
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Place.size)
        var size = Place.size
        let status = input.withUnsafeBytes { message in
            output.withUnsafeMutableBytes { answer in
                IOConnectCallStructMethod(connection, Self.handleKey, message.baseAddress, Place.size, answer.baseAddress, &size)
            }
        }
        guard status == KERN_SUCCESS, output[Place.result] == 0 else { return nil }
        return output
    }

    private static func put(_ value: UInt32, into message: inout [UInt8], at place: Int) {
        withUnsafeBytes(of: value) { bytes in
            for (offset, byte) in bytes.enumerated() { message[place + offset] = byte }
        }
    }

    private static func number(in message: [UInt8], at place: Int) -> UInt32 {
        message[place..<place + 4].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }

    /// A key's value as a number, whatever form the controller keeps it in. Call with the lock held.
    private func value(_ key: String) -> Double? {
        guard open() else { return nil }
        var ask = [UInt8](repeating: 0, count: Place.size)
        Self.put(Self.code(key), into: &ask, at: Place.key)
        ask[Place.command] = Self.readInfo
        guard let info = call(ask) else { return nil }
        let size = Int(Self.number(in: info, at: Place.dataSize)), type = Self.number(in: info, at: Place.dataType)
        guard size > 0, size <= 32 else { return nil }
        Self.put(UInt32(size), into: &ask, at: Place.dataSize)
        ask[Place.command] = Self.readBytes
        guard let answer = call(ask) else { return nil }
        let bytes = Array(answer[Place.bytes..<Place.bytes + size])
        switch type {
        case Self.code("flt ") where size == 4:
            // Apple silicon keeps these the processor's own way round.
            return Double(Float(bitPattern: UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24))
        case Self.code("fpe2") where size == 2:
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case Self.code("sp78") where size == 2:
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case Self.code("ui8 ") where size == 1:
            return Double(bytes[0])
        case Self.code("ui16") where size == 2:
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        default:
            return nil
        }
    }

    /// What the whole Mac draws now, in watts ("PSTR", the system's total power); nil where the Mac has no such sensor.
    func systemWatts() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let watts = value("PSTR"), watts.isFinite, watts > 0.5, watts < 2000 else { return nil }
        return watts
    }

    /// Each fan's turns a minute; nil on a Mac without fans. A fan standing still is listed at 0, since Macs stop
    /// theirs when cool.
    func fans() -> [MachineStats.Thermals.Fan]? {
        lock.lock()
        defer { lock.unlock() }
        if fanCount == nil { fanCount = value("FNum").map { Int($0) } ?? 0 }
        guard let count = fanCount, count > 0, count <= 8 else { return nil }
        var fans: [MachineStats.Thermals.Fan] = []
        for index in 0..<count {
            guard let rpm = value("F\(index)Ac"), rpm.isFinite, rpm >= 0, rpm < 30_000 else { continue }
            fans.append(MachineStats.Thermals.Fan(name: count > 1 ? "Fan \(index + 1)" : "Fan", rpm: rpm.rounded()))
        }
        return fans.isEmpty ? nil : fans
    }
}

/// The clock each processor core and the graphics chip ran at since the last reading, from the time the chip says
/// each spent at each of its speed steps (IOReport's "CPU Stats" and "GPU Stats", which `powermetrics` reads with
/// administrator rights and this reads without). The speed of each step comes from the chip's own tables in the
/// device tree. Where a table doesn't line up with the steps (a chip newer than this code), no clock is given.
final class MacClocks: @unchecked Sendable {
    static let shared = MacClocks()

    struct Reading {
        /// Each core's clock in MHz, efficiency cores first, and the fastest step of any core.
        var cores: [Double] = []
        var top: Double?
        /// The graphics chip's clock in MHz.
        var gpu: Double?
    }

    private typealias CopyChannels = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UInt64, UInt64, UInt64) -> UnsafeRawPointer?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeMutablePointer<UnsafeRawPointer?>?, UInt64, UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias Three = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias One = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias Count = @convention(c) (UnsafeRawPointer?) -> Int32
    private typealias Indexed = @convention(c) (UnsafeRawPointer?, Int32) -> UnsafeRawPointer?
    private typealias Residency = @convention(c) (UnsafeRawPointer?, Int32) -> Int64

    /// One group's channels and the subscription to them, kept for the life of the app.
    private struct Group {
        let subscription: UnsafeRawPointer
        let channels: UnsafeRawPointer
        var last: CFDictionary?
    }

    private struct Source {
        let createSamples: Three
        let createDelta: Three
        let name: One
        let stateCount: Count
        let stateName: Indexed
        let residency: Residency
        var cpu: Group?
        var gpu: Group?
        /// The speed of each step in MHz, slowest first.
        var efficiency: [Double]
        var performance: [Double]
        var graphics: [Double]
    }

    private let lock = NSLock()
    private var source: Source?
    private var tried = false

    private static func pointer(_ object: AnyObject) -> UnsafeRawPointer {
        UnsafeRawPointer(Unmanaged.passUnretained(object).toOpaque())
    }

    private static func string(_ pointer: UnsafeRawPointer?) -> String {
        guard let pointer else { return "" }
        return Unmanaged<NSString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func makeSource() -> Source? {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = dlsym(library, name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let copyChannels = symbol("IOReportCopyChannelsInGroup", CopyChannels.self),
              let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
              let createSamples = symbol("IOReportCreateSamples", Three.self),
              let createDelta = symbol("IOReportCreateSamplesDelta", Three.self),
              let name = symbol("IOReportChannelGetChannelName", One.self),
              let stateCount = symbol("IOReportStateGetCount", Count.self),
              let stateName = symbol("IOReportStateGetNameForIndex", Indexed.self),
              let residency = symbol("IOReportStateGetResidency", Residency.self) else { return nil }
        func group(_ group: String, _ part: String) -> Group? {
            let groupName = group as NSString, partName = part as NSString
            let made = withExtendedLifetime((groupName, partName)) { copyChannels(pointer(groupName), pointer(partName), 0, 0, 0) }
            guard let channels = made else { return nil }
            var subscribed: UnsafeRawPointer?
            guard let subscription = subscribe(nil, channels, &subscribed, 0, nil) else { return nil }
            return Group(subscription: subscription, channels: channels, last: nil)
        }
        let tables = stepTables()
        let source = Source(createSamples: createSamples, createDelta: createDelta, name: name, stateCount: stateCount, stateName: stateName,
                            residency: residency, cpu: group("CPU Stats", "CPU Core Performance States"),
                            gpu: group("GPU Stats", "GPU Performance States"),
                            efficiency: tables.efficiency, performance: tables.performance, graphics: tables.graphics)
        return source.cpu == nil && source.gpu == nil ? nil : source
    }

    /// The chip's speed steps from the power manager's entry in the device tree: pairs of a clock and a voltage,
    /// four bytes each. The clock is in hertz on older chips and in kilohertz on newer ones, told apart by size.
    private static func stepTables() -> (efficiency: [Double], performance: [Double], graphics: [Double]) {
        var result: (efficiency: [Double], performance: [Double], graphics: [Double]) = ([], [], [])
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &iterator) == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(entry, &name) == KERN_SUCCESS, String(cString: name) == "pmgr" else { continue }
            func table(_ key: String) -> [Double] {
                guard let data = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return [] }
                let bytes = [UInt8](data)
                var steps: [Double] = []
                var place = 0
                while place + 8 <= bytes.count {
                    let raw = Double(UInt32(bytes[place]) | UInt32(bytes[place + 1]) << 8 | UInt32(bytes[place + 2]) << 16 | UInt32(bytes[place + 3]) << 24)
                    let mhz = raw >= 100_000_000 ? raw / 1_000_000 : raw >= 100_000 ? raw / 1000 : raw
                    if mhz > 0 { steps.append(mhz) }
                    place += 8
                }
                // A table that isn't a list of rising clocks within reason isn't one this code understands.
                guard steps.count >= 2, steps == steps.sorted(), steps.first! >= 100, steps.last! <= 8000 else { return [] }
                return steps
            }
            result = (table("voltage-states1-sram"), table("voltage-states5-sram"), table("voltage-states9"))
            break
        }
        return result
    }

    /// What changed in a group since the last call, as its channels; nil on the first call.
    private func delta(_ group: inout Group?, _ source: Source) -> [NSDictionary]? {
        guard let held = group, let created = source.createSamples(held.subscription, held.channels, nil) else { return nil }
        let sample = Unmanaged<CFDictionary>.fromOpaque(created).takeRetainedValue()
        defer { group?.last = sample }
        guard let last = held.last else { return nil }
        let difference = withExtendedLifetime((last, sample)) { source.createDelta(Self.pointer(last), Self.pointer(sample), nil) }
        guard let difference else { return nil }
        let delta = Unmanaged<CFDictionary>.fromOpaque(difference).takeRetainedValue() as NSDictionary
        return delta["IOReportChannels"] as? [NSDictionary]
    }

    /// A channel's clock: each step's speed weighted by the time spent at it, leaving out the time idle. A core
    /// that never ran counts at its slowest step. Nil where the steps and the table don't line up.
    private static func clock(_ channel: NSDictionary, steps listed: [Double], source: Source) -> Double? {
        let item = pointer(channel)
        let count = Int(source.stateCount(item))
        guard !listed.isEmpty, count > 1, count < 128 else { return nil }
        var steps = listed
        var times: [(name: String, time: Double)] = []
        for index in 0..<count {
            times.append((string(source.stateName(item, Int32(index))), Double(max(0, source.residency(item, Int32(index))))))
        }
        // The first states are the ones the core isn't running in.
        guard let first = times.firstIndex(where: { !["IDLE", "DOWN", "OFF"].contains($0.name) }) else { return nil }
        // Some tables open with a step the chip never reports (the graphics chip's does).
        if count - first == steps.count - 1 { steps.removeFirst() }
        guard count - first == steps.count else { return nil }
        let running = times[first...].reduce(0) { $0 + $1.time }
        guard running > 0 else { return steps[0] }
        var clock = 0.0
        for (index, step) in steps.enumerated() { clock += times[first + index].time / running * step }
        return clock
    }

    /// The clocks since the last call; nil on the first call and wherever the chip's steps can't be read.
    func read() -> Reading? {
        lock.lock()
        defer { lock.unlock() }
        if !tried {
            tried = true
            source = Self.makeSource()
        }
        guard var source else { return nil }
        defer { self.source = source }
        // The functions and tables, apart from the two groups' last samples that the reading moves on.
        let fixed = source
        var reading = Reading()
        if let channels = delta(&source.cpu, fixed) {
            var cores: [(name: String, mhz: Double)] = []
            for channel in channels {
                let name = Self.string(source.name(Self.pointer(channel)))
                let steps = name.hasPrefix("ECPU") ? source.efficiency : name.hasPrefix("PCPU") ? source.performance : []
                if let mhz = Self.clock(channel, steps: steps, source: source) { cores.append((name, mhz)) }
            }
            // "ECPU0", "ECPU1", … then "PCPU0", …: by letter, then by number.
            cores.sort { ($0.name.prefix(4), $0.name.count, $0.name) < ($1.name.prefix(4), $1.name.count, $1.name) }
            reading.cores = cores.map(\.mhz)
            if !cores.isEmpty { reading.top = max(source.efficiency.last ?? 0, source.performance.last ?? 0) }
        }
        if let channels = delta(&source.gpu, fixed) {
            for channel in channels where Self.string(source.name(Self.pointer(channel))) == "GPUPH" {
                reading.gpu = Self.clock(channel, steps: source.graphics, source: source)
            }
        }
        return reading.cores.isEmpty && reading.gpu == nil ? nil : reading
    }
}

/// What each inference server reads from disk and how often it waits for the disk to get memory back, from the
/// counts the kernel keeps for a process.
final class MacProcessIO: @unchecked Sendable {
    static let shared = MacProcessIO()

    private let lock = NSLock()
    private var counts: [Int32: (read: Double, pageIns: Double, at: Date)] = [:]

    func fill(_ pid: Int32, into row: inout MachineStats.Process, now: Date) {
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard status == 0 else { return }
        let read = Double(usage.ri_diskio_bytesread), pageIns = Double(usage.ri_pageins)
        lock.lock()
        defer { lock.unlock() }
        if let before = counts[pid], now.timeIntervalSince(before.at) > 0.2, read >= before.read, pageIns >= before.pageIns {
            let seconds = now.timeIntervalSince(before.at)
            row.readMBs = (read - before.read) / seconds / 1_000_000
            row.majorFaults = (pageIns - before.pageIns) / seconds
        }
        counts[pid] = (read, pageIns, now)
        if counts.count > 64 { counts = counts.filter { now.timeIntervalSince($0.value.at) < 60 } }
    }
}
#endif
