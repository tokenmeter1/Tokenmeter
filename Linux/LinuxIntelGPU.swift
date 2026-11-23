#if os(Linux)
import Foundation
import Glibc

/// Intel's graphics on Linux: the Arc cards (A-series on the i915 driver, B-series on xe), Intel's data centre
/// cards and the graphics built into Core Ultra processors, which share the computer's memory. Everything here
/// is read without root, and nothing was tried on a real card: it follows the kernel's i915 and xe drivers.
///
/// - Clock: `gt_act_freq_mhz` (i915) or `tile0/gt0/freq0/act_freq` (xe).
/// - Why it is held back: the drivers' throttle reason files, one per reason.
/// - Power: the card's energy counter in its `hwmon` folder, as watts between two readings, with its power limit
///   (`power1_max`) against the one it shipped with (`power1_rated_max`).
/// - Temperature and fan: the same `hwmon` folder, on kernels that have them.
/// - Memory size: asked of the driver once through the card's render node.
/// - Load and memory in use: neither driver gives a card's total without root, so they are the sum over the
///   programs that use the card (`DRMClients`), which covers every program of the user the service runs as.
enum IntelGPU {
    private static let lock = NSLock()
    /// Each card's energy counter at the last reading, in microjoules.
    private static var drawn: [String: (microjoules: Double, at: Date)] = [:]

    /// `node` is the card's folder under /sys/class/drm, `device` its PCI device. Nil when no Intel driver runs it.
    static func reading(node: String, device: String, integrated: Bool, root: String, now: Date = Date()) -> CardReading? {
        let driver = (try? FileManager.default.destinationOfSymbolicLink(atPath: "\(device)/driver")).map { ($0 as NSString).lastPathComponent }
        guard driver == "i915" || driver == "xe" else { return nil }
        var card = CardReading(vendor: "Intel")
        card.name = PCINames.intel(device: value("\(device)/device"), integrated: integrated, root: root)

        // The clock the card runs at now; 0 while it sleeps.
        let clock = number("\(node)/gt_act_freq_mhz") ?? number("\(node)/gt/gt0/rps_act_freq_mhz") ?? number("\(device)/tile0/gt0/freq0/act_freq")
        if let clock, clock > 0 { card.mhz = clock }
        card.held = held(node: node, device: device)

        for sensor in folder("\(device)/hwmon") {
            let hwmon = "\(device)/hwmon/\(sensor)"
            if let energy = number("\(hwmon)/energy1_input") {
                lock.lock()
                if let before = drawn[device], energy >= before.microjoules, now.timeIntervalSince(before.at) >= 0.5, now.timeIntervalSince(before.at) < 120 {
                    let watts = (energy - before.microjoules) / 1_000_000 / now.timeIntervalSince(before.at)
                    if watts < 2000 { card.watts = watts }
                }
                drawn[device] = (energy, now)
                lock.unlock()
            }
            if card.powerLimit == nil { card.powerLimit = number("\(hwmon)/power1_max").flatMap { $0 > 0 ? $0 / 1_000_000 : nil } }
            if card.powerDefault == nil { card.powerDefault = number("\(hwmon)/power1_rated_max").flatMap { $0 > 0 ? $0 / 1_000_000 : nil } }
            // The sensor closest to its own limit is the one that counts (package, memory, controller).
            for index in 1...12 {
                guard let reading = number("\(hwmon)/temp\(index)_input").map({ $0 / 1000 }), reading > 0, reading < 150 else { continue }
                if card.temperature == nil || reading > card.temperature! { card.temperature = reading }
                guard let most = number("\(hwmon)/temp\(index)_crit").map({ $0 / 1000 }), most > 0, most < 150 else { continue }
                if card.slowdown == nil || most < card.slowdown! { card.slowdown = most }
            }
            for index in 1...3 {
                if let rpm = number("\(hwmon)/fan\(index)_input"), rpm > (card.fanRPM ?? -1) { card.fanRPM = rpm }
            }
        }
        if !integrated { card.link = PCISlot.link(of: device) }

        // Load and memory in use, from the programs that use the card. A card asleep is doing nothing.
        let address = realpath(device, nil).map { pointer -> String in defer { free(pointer) }; return (String(cString: pointer) as NSString).lastPathComponent }
        let usage = address.flatMap { DRMClients.shared.device($0) }
        card.utilization = usage?.busy ?? (clock == 0 ? 0 : nil)
        card.usedGB = usage?.memoryGB
        if !integrated { card.totalGB = memoryGB(device: device, driver: driver ?? "", root: root) }
        return card
    }

    /// Why the card runs under its full clock, from the drivers' reason files: `throttle_reason_<name>` in the
    /// card's `gt/gt0` folder or the card's own (i915), `reason_<name>` in each `tile/gt/freq0/throttle` (xe).
    /// Nil where the driver has no such files.
    private static func held(node: String, device: String) -> [String]? {
        var names: [String] = [], found = false
        for place in ["\(node)/gt/gt0", node] {
            let files = folder(place).filter { $0.hasPrefix("throttle_reason_") }
            guard !files.isEmpty else { continue }
            found = true
            names += files.filter { number("\(place)/\($0)") == 1 }.map { String($0.dropFirst("throttle_reason_".count)) }
            break
        }
        for tile in folder(device) where tile.hasPrefix("tile") {
            for gt in folder("\(device)/\(tile)") where gt.hasPrefix("gt") {
                let place = "\(device)/\(tile)/\(gt)/freq0/throttle"
                let files = folder(place).filter { $0.hasPrefix("reason_") }
                guard !files.isEmpty else { continue }
                found = true
                names += files.filter { number("\(place)/\($0)") == 1 }.map { String($0.dropFirst("reason_".count)) }
            }
        }
        return found ? held(names) : nil
    }

    /// The drivers' reason names as the page's reasons: the thermal ones are heat, the power and current limits
    /// are power, the power brake is the power supply. "status" only says that some reason holds.
    static func held(_ names: [String]) -> [String] {
        var reasons: [String] = []
        func add(_ reason: String) { if !reasons.contains(reason) { reasons.append(reason) } }
        for name in names.sorted() where name != "status" && name != "p0_freq" {
            if name.contains("thermal") || name == "prochot" || name == "ratl" {
                add("heat")
            } else if name == "pwrbrk" {
                add("brake")
            } else if name.hasPrefix("pl") || name.hasPrefix("psys") || ["iccmax", "vr_tdc", "fastvmode"].contains(name) {
                add("power")
            } else {
                add("limits")
            }
        }
        if reasons.isEmpty, names.contains("status") { reasons = ["limits"] }
        // Most pressing first, as NVIDIA's are listed.
        let order = ["heat", "power", "brake", "hardware", "setting", "limits"]
        return reasons.sorted { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) }
    }

    // MARK: The card's memory

    private static var sizes: [String: (gb: Double?, at: Date)] = [:]

    /// The card's own memory in GB, asked of its driver through its render node: the device's memory regions.
    /// It never changes, so it is asked once (again after ten minutes if the node couldn't be opened). Not asked
    /// on a made-up computer (tests), which has no driver to ask.
    private static func memoryGB(device: String, driver: String, root: String) -> Double? {
        guard root.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let known = sizes[device], known.gb != nil || Date().timeIntervalSince(known.at) < 600 { return known.gb }
        var gb: Double?
        if let render = folder("\(device)/drm").first(where: { $0.hasPrefix("renderD") }) {
            let fd = open("/dev/dri/\(render)", O_RDWR | O_CLOEXEC)
            if fd >= 0 {
                let bytes = driver == "xe" ? xeMemory(fd) : i915Memory(fd)
                close(fd)
                gb = bytes.flatMap { $0 > 0 ? Double($0) / 1_073_741_824 : nil }
            }
        }
        sizes[device] = (gb, Date())
        return gb
    }

    /// DRM_IOCTL_I915_QUERY with DRM_I915_QUERY_MEMORY_REGIONS (4): asked once for the answer's length, then for
    /// the answer. A region is 88 bytes: its class (1 is the card's own memory) at 0, its size at 8.
    private static func i915Memory(_ fd: Int32) -> UInt64? {
        let request: UInt = 0xc010_6479
        let item = UnsafeMutableRawPointer.allocate(byteCount: 24, alignment: 8)
        let query = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 8)
        defer { item.deallocate(); query.deallocate() }
        item.initializeMemory(as: UInt8.self, repeating: 0, count: 24)
        query.initializeMemory(as: UInt8.self, repeating: 0, count: 16)
        item.storeBytes(of: 4, as: UInt64.self)
        query.storeBytes(of: 1, as: UInt32.self)
        query.storeBytes(of: UInt64(UInt(bitPattern: item)), toByteOffset: 8, as: UInt64.self)
        guard ioctl(fd, request, query) == 0 else { return nil }
        let length = Int(item.load(fromByteOffset: 8, as: Int32.self))
        guard length >= 16, length < 1 << 20 else { return nil }
        let data = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 8)
        defer { data.deallocate() }
        data.initializeMemory(as: UInt8.self, repeating: 0, count: length)
        item.storeBytes(of: UInt64(UInt(bitPattern: data)), toByteOffset: 16, as: UInt64.self)
        guard ioctl(fd, request, query) == 0, item.load(fromByteOffset: 8, as: Int32.self) > 0 else { return nil }
        return regions(data, length: length, count: Int(data.load(as: UInt32.self)), first: 16, wanted: 1)
    }

    /// DRM_IOCTL_XE_DEVICE_QUERY with DRM_XE_DEVICE_QUERY_MEM_REGIONS (1), asked the same two times. A region is
    /// 88 bytes: its class (1 is the card's own memory) at 0, its size at 8.
    private static func xeMemory(_ fd: Int32) -> UInt64? {
        let request: UInt = 0xc028_6440
        let query = UnsafeMutableRawPointer.allocate(byteCount: 40, alignment: 8)
        defer { query.deallocate() }
        query.initializeMemory(as: UInt8.self, repeating: 0, count: 40)
        query.storeBytes(of: 1, toByteOffset: 8, as: UInt32.self)
        guard ioctl(fd, request, query) == 0 else { return nil }
        let length = Int(query.load(fromByteOffset: 12, as: UInt32.self))
        guard length >= 8, length < 1 << 20 else { return nil }
        let data = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 8)
        defer { data.deallocate() }
        data.initializeMemory(as: UInt8.self, repeating: 0, count: length)
        query.storeBytes(of: UInt64(UInt(bitPattern: data)), toByteOffset: 16, as: UInt64.self)
        guard ioctl(fd, request, query) == 0 else { return nil }
        return regions(data, length: length, count: Int(data.load(as: UInt32.self)), first: 8, wanted: 1)
    }

    /// The sizes of the regions of one class added up.
    private static func regions(_ data: UnsafeMutableRawPointer, length: Int, count: Int, first: Int, wanted: UInt16) -> UInt64? {
        var total: UInt64 = 0
        for index in 0..<max(0, count) {
            let at = first + index * 88
            guard at + 88 <= length else { break }
            if data.load(fromByteOffset: at, as: UInt16.self) == wanted { total += data.load(fromByteOffset: at + 8, as: UInt64.self) }
        }
        return total > 0 ? total : nil
    }

    private static func value(_ path: String) -> String? {
        guard let text = SystemFile.text(path)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
    private static func number(_ path: String) -> Double? { value(path).flatMap(Double.init) }
    private static func folder(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
}

/// What a PCI device is called, from the list of names most systems carry (pci.ids, in the hwdata package).
enum PCINames {
    private static let lock = NSLock()
    private static var known: [String: String?] = [:]

    /// "Intel Arc A770" for device "0x56a0". Without the list, or a name in it: "Intel Arc Graphics" for a
    /// card and "Intel Graphics" for a processor's own.
    static func intel(device: String?, integrated: Bool, root: String) -> String {
        let fallback = integrated ? "Intel Graphics" : "Intel Arc Graphics"
        guard let device, let listed = name(vendor: "8086", device: String(device.lowercased().dropFirst(device.hasPrefix("0x") ? 2 : 0)), root: root) else { return fallback }
        return intel(listed: listed) ?? fallback
    }

    /// The list's name as the page shows it: what stands in brackets ("DG2 [Arc A770]"), with Intel in front.
    static func intel(listed: String) -> String? {
        var name: String
        if let open = listed.lastIndex(of: "["), let close = listed.lastIndex(of: "]"), open < close {
            name = String(listed[listed.index(after: open)..<close])
        } else if let arc = listed.range(of: "Arc ") {
            // "Core Ultra 200V Series Processors Arc Graphics 130V/140V GPU".
            name = String(listed[arc.lowerBound...])
            if name.hasSuffix(" GPU") { name = String(name.dropLast(4)) }
        } else {
            return nil
        }
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return name.hasPrefix("Intel") ? name : "Intel " + name
    }

    /// A device's line under its vendor's in pci.ids: "8086  Intel Corporation", then "\t56a0  DG2 [Arc A770]".
    static func name(vendor: String, device: String, root: String) -> String? {
        let key = "\(vendor):\(device)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = known[key] { return cached }
        var found: String?
        for path in ["/usr/share/hwdata/pci.ids", "/usr/share/misc/pci.ids", "/usr/share/pci.ids"] {
            guard let text = SystemFile.text(root + path) else { continue }
            found = name(vendor: vendor, device: device, in: text)
            break
        }
        known[key] = found
        return found
    }

    static func name(vendor: String, device: String, in list: String) -> String? {
        var inside = false
        for line in list.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("#") { continue }
            if !line.hasPrefix("\t") {
                if inside { return nil }
                inside = line.hasPrefix(vendor + "  ")
            } else if inside, !line.hasPrefix("\t\t"), line.dropFirst().hasPrefix(device + "  ") {
                return line.dropFirst(1 + device.count + 2).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

/// What each program does on the graphics cards, from the kernel's per-file accounting (/proc/<pid>/fdinfo, the
/// "drm-" lines every modern driver writes): time on the card's engines and memory held. Only the programs of the
/// user the service runs as can be read without root. Intel's drivers give a card's load and memory in use no
/// other way, and for AMD's it tells the inference servers' share apart.
final class DRMClients: @unchecked Sendable {
    static let shared = DRMClients()

    struct Usage: Equatable {
        /// Share of the time on the card's busiest kind of engine, 0 to 100.
        var busy: Double?
        var memoryGB: Double?
    }

    /// One open file on a card, as its fdinfo says.
    struct Client: Equatable {
        var driver = ""
        /// The card's PCI address, "0000:03:00.0".
        var device = ""
        var id = ""
        /// Nanoseconds on each kind of engine (i915, amdgpu), and how many engines of the kind the card has.
        var engines: [String: Double] = [:]
        var capacity: [String: Double] = [:]
        /// The card's clock ticks spent on each kind, and the ticks gone by (xe).
        var cycles: [String: Double] = [:]
        var totalCycles: [String: Double] = [:]
        /// Bytes resident in the card's own memory, and in the computer's memory on its behalf.
        var cardBytes = 0.0
        var systemBytes = 0.0

        var memoryBytes: Double { cardBytes > 0 ? cardBytes : systemBytes }
    }

    private let lock = NSLock()
    private let root = ProcessInfo.processInfo.environment["TOKENMETER_HW_ROOT"] ?? ""
    /// The open files on a card, found again every `scanEvery` seconds (it means looking at every program's files).
    private var files: [(pid: Int32, fd: String)] = []
    private var scanned = Date.distantPast
    static let scanEvery: TimeInterval = 20
    private var before: [String: Client] = [:]
    private var beforeAt = Date.distantPast
    private var sampledAt = Date.distantPast
    private var devices: [String: Usage] = [:]
    private var processes: [Int32: Usage] = [:]
    /// Each program with a file on a card, and the programs that started it, nearest first.
    private var parents: [Int32: [Int32]] = [:]

    /// A card's load and memory in use over the programs that could be read; nil when none uses it.
    func device(_ address: String) -> Usage? {
        lock.lock()
        defer { lock.unlock() }
        return devices[address]
    }

    /// What a program and the programs it started do on the cards (an Ollama server's runner is its child).
    func process(_ pid: Int32) -> Usage? {
        lock.lock()
        defer { lock.unlock() }
        var busy: Double?, memory: Double?
        for (other, usage) in processes where other == pid || parents[other]?.contains(pid) == true {
            if let value = usage.busy { busy = min(100, (busy ?? 0) + value) }
            if let value = usage.memoryGB { memory = (memory ?? 0) + value }
        }
        return busy == nil && memory == nil ? nil : Usage(busy: busy, memoryGB: memory)
    }

    /// Reads every program's files on the cards; at most once a second, so several cards share one reading.
    func sample(now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard now.timeIntervalSince(sampledAt) >= 1 else { return }
        sampledAt = now
        if now.timeIntervalSince(scanned) >= Self.scanEvery {
            scanned = now
            scan()
        }
        var clients: [String: Client] = [:], owners: [String: Int32] = [:]
        for file in files {
            guard let text = SystemFile.text("\(root)/proc/\(file.pid)/fdinfo/\(file.fd)"), let client = Self.client(text) else { continue }
            // A file handed to another program shows in both with the same id: counted once.
            let key = "\(client.device)#\(client.id)"
            if clients[key] == nil { clients[key] = client; owners[key] = file.pid }
        }
        let seconds = now.timeIntervalSince(beforeAt)
        let result = Self.usage(now: clients, before: seconds > 0.3 && seconds < 120 ? before : [:], seconds: seconds, owners: owners)
        devices = result.devices
        processes = result.processes
        before = clients
        beforeAt = now
    }

    /// Finds the open files on a card: links into /dev/dri among each program's files.
    private func scan() {
        var found: [(pid: Int32, fd: String)] = []
        var chains: [Int32: [Int32]] = [:]
        let own = getpid()
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: "\(root)/proc")) ?? [] {
            guard let pid = Int32(entry), pid != own || !root.isEmpty,
                  let fds = try? FileManager.default.contentsOfDirectory(atPath: "\(root)/proc/\(pid)/fd") else { continue }
            var any = false
            var buffer = [CChar](repeating: 0, count: 64)
            for fd in fds {
                let length = readlink("\(root)/proc/\(pid)/fd/\(fd)", &buffer, buffer.count - 1)
                guard length > 9 else { continue }
                buffer[length] = 0
                if String(cString: buffer).hasPrefix("/dev/dri/") { found.append((pid, fd)); any = true }
            }
            if any { chains[pid] = ancestors(of: pid) }
        }
        files = found
        parents = chains
    }

    /// The programs that started `pid`, nearest first, from the fourth field of each one's /proc/<pid>/stat.
    private func ancestors(of pid: Int32) -> [Int32] {
        var chain: [Int32] = [], current = pid
        while chain.count < 6 {
            guard let line = SystemFile.text("\(root)/proc/\(current)/stat"), let close = line.lastIndex(of: ")") else { break }
            let fields = line[line.index(after: close)...].split(separator: " ")
            guard fields.count > 1, let parent = Int32(fields[1]), parent > 1 else { break }
            chain.append(parent)
            current = parent
        }
        return chain
    }

    /// One fdinfo file's "drm-" lines; nil for a file that isn't a graphics card's.
    static func client(_ text: String) -> Client? {
        var client = Client()
        for line in text.split(separator: "\n") where line.hasPrefix("drm-") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.index(line.startIndex, offsetBy: 4)..<colon].trimmingCharacters(in: .whitespaces)
            let fields = line[line.index(after: colon)...].split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = fields.first else { continue }
            switch key {
            case "driver": client.driver = String(first)
            case "pdev": client.device = String(first)
            case "client-id": client.id = String(first)
            default:
                guard let number = Double(first) else { continue }
                // Sizes come in bytes, KiB or MiB.
                let bytes = number * (fields.count > 1 ? (fields[1] == "KiB" ? 1024 : fields[1] == "MiB" ? 1_048_576 : 1) : 1)
                if key.hasPrefix("engine-capacity-") {
                    client.capacity[String(key.dropFirst(16))] = number
                } else if key.hasPrefix("engine-") {
                    client.engines[String(key.dropFirst(7))] = number
                } else if key.hasPrefix("total-cycles-") {
                    client.totalCycles[String(key.dropFirst(13))] = number
                } else if key.hasPrefix("cycles-") {
                    client.cycles[String(key.dropFirst(7))] = number
                } else if key.hasPrefix("resident-local") || key.hasPrefix("resident-vram") || key == "memory-vram" {
                    // i915 calls a card's own memory local0, xe vram0; amdgpu writes the older "drm-memory-vram".
                    client.cardBytes = key == "memory-vram" ? max(client.cardBytes, bytes) : client.cardBytes + bytes
                } else if key.hasPrefix("resident-system") || key == "resident-gtt" || key == "resident-memory" {
                    client.systemBytes += bytes
                }
            }
        }
        return client.device.isEmpty || client.id.isEmpty ? nil : client
    }

    /// Each card's and each program's load and memory, from the files now and at the reading before.
    ///
    /// A kind of engine's load is the time the files spent on it over the time gone by, divided by how many
    /// engines of that kind the card has. A card's (and a program's) load is its busiest kind's, since the kinds
    /// run side by side: a model computing while the desktop draws is not two loads added up.
    static func usage(now: [String: Client], before: [String: Client], seconds: Double,
                      owners: [String: Int32]) -> (devices: [String: Usage], processes: [Int32: Usage]) {
        var deviceBusy: [String: [String: Double]] = [:], processBusy: [Int32: [String: Double]] = [:]
        var deviceBytes: [String: Double] = [:], processBytes: [Int32: Double] = [:]
        var measured = Set<String>()
        for (key, client) in now.sorted(by: { $0.key < $1.key }) {
            let owner = owners[key]
            deviceBytes[client.device, default: 0] += client.memoryBytes
            if let owner { processBytes[owner, default: 0] += client.memoryBytes }
            guard let earlier = before[key], seconds > 0 else { continue }
            measured.insert(client.device)
            var shares: [String: Double] = [:]
            for (kind, spent) in client.engines {
                guard let then = earlier.engines[kind], spent >= then else { continue }
                shares[kind] = (spent - then) / (seconds * 1_000_000_000) / max(1, client.capacity[kind] ?? 1) * 100
            }
            for (kind, ticks) in client.cycles {
                guard let then = earlier.cycles[kind], ticks >= then, let total = client.totalCycles[kind], let totalThen = earlier.totalCycles[kind],
                      total > totalThen else { continue }
                shares[kind] = (ticks - then) / (total - totalThen) / max(1, client.capacity[kind] ?? 1) * 100
            }
            for (kind, share) in shares {
                deviceBusy[client.device, default: [:]][kind, default: 0] += share
                if let owner { processBusy[owner, default: [:]][kind, default: 0] += share }
            }
        }
        func busiest(_ kinds: [String: Double]?) -> Double { min(100, max(0, kinds?.values.max() ?? 0)) }
        var devices: [String: Usage] = [:], processes: [Int32: Usage] = [:]
        for device in Set(now.values.map(\.device)) {
            devices[device] = Usage(busy: measured.contains(device) ? busiest(deviceBusy[device]) : nil,
                                    memoryGB: (deviceBytes[device] ?? 0) / 1_073_741_824)
        }
        for pid in Set(owners.values) {
            processes[pid] = Usage(busy: processBusy[pid] != nil || !before.isEmpty ? busiest(processBusy[pid]) : nil,
                                   memoryGB: (processBytes[pid] ?? 0) / 1_073_741_824)
        }
        return (devices, processes)
    }
}
#endif
