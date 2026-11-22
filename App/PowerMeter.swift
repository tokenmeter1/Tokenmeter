import Foundation

/// The power the Mac's chip draws (CPU, GPU and neural engine), read from the same energy counters
/// `powermetrics` and Activity Monitor's Energy tab use, through the system's IOReport library. Unlike
/// `powermetrics` it needs no administrator rights. The library has no public header, so its functions are
/// looked up by name when first used; where any is missing (an Intel Mac, a future macOS that drops one) the
/// meter reads nothing and the app shows no power figures.
final class PowerMeter: @unchecked Sendable {
    static let shared = PowerMeter()

    struct Reading: Equatable, Sendable, Codable {
        /// Watts over the stretch since the last reading.
        var cpu = 0.0
        var gpu = 0.0
        var neuralEngine = 0.0
        /// Joules the chip used in that stretch.
        var joules = 0.0
        var watts: Double { cpu + gpu + neuralEngine }
    }

    #if os(macOS)
    private typealias CopyChannels = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UInt64, UInt64, UInt64) -> UnsafeRawPointer?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeMutablePointer<UnsafeRawPointer?>?, UInt64, UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias Three = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias One = @convention(c) (UnsafeRawPointer?) -> UnsafeRawPointer?
    private typealias Integer = @convention(c) (UnsafeRawPointer?, Int32) -> Int64

    /// The library's functions and the subscription to the energy channels; nil when they can't be had.
    private struct Source {
        let createSamples: Three
        let createDelta: Three
        let group: One
        let name: One
        let unit: One
        let value: Integer
        /// Kept for the life of the app.
        let subscription: UnsafeRawPointer
        let channels: UnsafeRawPointer
    }

    private let lock = NSLock()
    private var source: Source?
    private var triedSource = false
    private var last: (sample: CFDictionary, at: Date)?

    private static func pointer(_ object: AnyObject) -> UnsafeRawPointer {
        UnsafeRawPointer(Unmanaged.passUnretained(object).toOpaque())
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
              let group = symbol("IOReportChannelGetGroup", One.self),
              let name = symbol("IOReportChannelGetChannelName", One.self),
              let unit = symbol("IOReportChannelGetUnitLabel", One.self),
              let value = symbol("IOReportSimpleGetIntegerValue", Integer.self) else { return nil }
        let energy = "Energy Model" as NSString
        // Both are created for us and kept: the meter lives as long as the app.
        guard let channels = withExtendedLifetime(energy, { copyChannels(pointer(energy), nil, 0, 0, 0) }) else { return nil }
        var subscribed: UnsafeRawPointer?
        guard let subscription = subscribe(nil, channels, &subscribed, 0, nil) else { return nil }
        return Source(createSamples: createSamples, createDelta: createDelta, group: group, name: name, unit: unit,
                      value: value, subscription: subscription, channels: channels)
    }

    private static func string(_ pointer: UnsafeRawPointer?) -> String {
        guard let pointer else { return "" }
        return Unmanaged<NSString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    /// The chip's power since the last call; nil on the first call and wherever the counters can't be read.
    func read() -> Reading? {
        lock.lock()
        defer { lock.unlock() }
        if !triedSource {
            triedSource = true
            source = Self.makeSource()
        }
        guard let source, let created = source.createSamples(source.subscription, source.channels, nil) else { return nil }
        let sample = Unmanaged<CFDictionary>.fromOpaque(created).takeRetainedValue()
        let now = Date()
        defer { last = (sample, now) }
        guard let last else { return nil }
        let seconds = now.timeIntervalSince(last.at)
        guard seconds > 0.2 else { return nil }
        let difference = withExtendedLifetime((last.sample, sample)) {
            source.createDelta(Self.pointer(last.sample), Self.pointer(sample), nil)
        }
        guard let difference else { return nil }
        let delta = Unmanaged<CFDictionary>.fromOpaque(difference).takeRetainedValue() as NSDictionary
        guard let channels = delta["IOReportChannels"] as? [NSDictionary] else { return nil }

        var cpu = 0.0, gpu = 0.0, neuralEngine = 0.0
        for channel in channels {
            let item = Self.pointer(channel)
            guard Self.string(source.group(item)) == "Energy Model" else { continue }
            let divisor: Double
            switch Self.string(source.unit(item)).trimmingCharacters(in: .whitespaces) {
            case "mJ": divisor = 1e3
            case "uJ", "µJ": divisor = 1e6
            case "nJ": divisor = 1e9
            default: continue
            }
            let joules = Double(source.value(item, 0)) / divisor
            guard joules >= 0 else { continue }
            let name = Self.string(source.name(item))
            if name.hasSuffix("CPU Energy") {
                cpu += joules
            } else if name.hasSuffix("GPU Energy") {
                gpu += joules
            } else if name.hasPrefix("ANE") {
                neuralEngine += joules
            }
        }
        let joules = cpu + gpu + neuralEngine
        // A chip draws tens of watts at most; a figure far past that is a counter that wrapped or a long sleep.
        guard joules / seconds < 1000 else { return nil }
        return Reading(cpu: cpu / seconds, gpu: gpu / seconds, neuralEngine: neuralEngine / seconds, joules: joules)
    }
    #else
    private let lock = NSLock()
    private var last: (energy: [String: (joules: Double, wrap: Double)], at: Date)?

    /// On Linux: the processor packages from the kernel's RAPL energy counters, and the graphics cards from
    /// what their drivers say they draw (`LinuxSystem`). Nil where neither can be read, and on the first call.
    func read() -> Reading? {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        let energy = LinuxSystem.cpuEnergy()
        let before = last
        last = (energy, now)
        guard let before else { return nil }
        let seconds = now.timeIntervalSince(before.at)
        guard seconds > 0.2, seconds < 60 else { return nil }
        var cpu: Double?
        for (zone, counter) in energy {
            guard let earlier = before.energy[zone] else { continue }
            var joules = counter.joules - earlier.joules
            // The counter starts again from zero when it reaches its range.
            if joules < 0 { joules += counter.wrap }
            if joules >= 0 { cpu = (cpu ?? 0) + joules }
        }
        let gpu = LinuxSystem.gpuWatts
        guard cpu != nil || gpu != nil else { return nil }
        let reading = Reading(cpu: (cpu ?? 0) / seconds, gpu: gpu ?? 0, neuralEngine: 0, joules: (cpu ?? 0) + (gpu ?? 0) * seconds)
        // A desktop with several cards draws a kilowatt or two at most; far past that is a counter gone wrong.
        return reading.watts < 5000 ? reading : nil
    }
    #endif
}
