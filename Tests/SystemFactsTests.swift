import Foundation

/// The machine's quieter figures (paging, the clock policy, each disk, fans, error counts): how they read on the
/// Servers page, what the Doctor makes of them, and how Linux's files are read.
extension Tests {
    static func systemFacts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var stats = MachineStats(time: now)
        stats.info.cores = 8
        stats.cpu.percent = 30
        stats.memory = MachineStats.Memory(totalGB: 64, usedGB: 30, swapUsedGB: 0, pressure: 1)
        stats.thermals = MachineStats.Thermals(cpu: 60, gpu: 55, state: "nominal", throttling: false)
        equal(stats.detailFacts, [], "a machine that reports none of it has no groups")

        var server = StatusReport.Server(id: "llama:8080", engine: "llama.cpp", model: "qwen3", host: "127.0.0.1", port: 8080, status: "online")
        server.activeRequests = 1
        func found(_ stats: MachineStats, serving: Bool = true) -> [DoctorFinding] {
            Doctor.diagnose(Doctor.Input(stats: stats, servers: serving ? [server] : [], now: now))
        }

        // The clock.
        var clock = stats
        clock.cpu.coreMHz = [4800, 1200, 3000, 800]
        clock.cpu.mhz = 2450
        clock.cpu.maxMHz = 5200
        clock.cpu.driver = "amd-pstate-epp"; clock.cpu.governor = "powersave"; clock.cpu.preference = "balance_performance"
        let clockFacts = clock.detailFacts.first { $0.id == "cpu" }?.figures ?? []
        equal(clockFacts.map(\.title), ["Fastest Core", "Slowest Core", "Top Clock", "Clock Policy", "Preference"], "the clock's figures in order")
        equal(clockFacts.map(\.value), ["4.80 GHz", "0.80 GHz", "5.20 GHz", "powersave", "balance performance"], "and in words")
        equal(clock.cpu.savesPower, false, "powersave on a processor that picks its own clock still follows the load")
        equal(found(clock).map(\.kind), [], "so the Doctor leaves it alone")
        clock.cpu.preference = "power"
        equal(clock.cpu.savesPower, true, "a power-saving preference holds it down")
        equal(clock.detailFacts.first?.figures.last?.tone, "warn", "and reads as a warning")
        let saving = found(clock)
        equal(saving.map(\.kind), ["clock"], "the Doctor says so on a machine that serves")
        expect(saving.first?.evidence.contains("2.5 GHz of 5.2 GHz") == true, "with the clocks: \(saving.first?.evidence ?? "")")
        equal(found(clock, serving: false).map(\.kind), [], "and not on one that serves nothing")
        clock.cpu.driver = "acpi-cpufreq"; clock.cpu.preference = nil
        equal(clock.cpu.savesPower, true, "powersave under the plain driver pins the lowest clock")
        clock.cpu.governor = "schedutil"
        equal(clock.cpu.savesPower, false, "schedutil follows the load")

        // Paging.
        var paging = stats
        paging.memory.swapInMBs = 12; paging.memory.swapOutMBs = 0; paging.memory.majorFaults = 1240
        paging.memory.stallMemory = 3.2; paging.memory.stallCPU = 0; paging.memory.stallDisk = 31
        let pagingFacts = paging.detailFacts.first { $0.id == "paging" }?.figures ?? []
        equal(pagingFacts.map(\.value), ["12 MB/s", "0 KB/s", "1,240/s", "3.2%", "0.0%", "31%"], "paging in words")
        equal(pagingFacts.map(\.tone), ["warn", "", "", "", "", "bad"], "swap coming in and a long wait stand out")
        equal(found(paging).map(\.kind), [], "swap traffic that isn't a server's says nothing")
        paging.processes = [MachineStats.Process(pid: 1, name: "llama-server", port: 8080, server: "llama:8080", cpu: 50, memoryGB: 20, swapGB: 3.4)]
        let back = found(paging)
        equal(back.map(\.kind), ["paging"], "a server with memory in swap that is coming back is found")
        equal(back.first?.evidence, "llama-server has 3.4 GB of its memory in swap, 12 MB/s is being read back from swap, "
            + "programs stood still waiting for memory 3% of the last ten seconds.", "with its figures")
        paging.memory.swapInMBs = 0
        equal(found(paging).map(\.kind), [], "memory that sits in swap untouched costs nothing")
        paging.memory.stallMemory = 22
        equal(found(paging).first?.title, "Programs are waiting for memory", "programs standing still for memory are found")
        paging.memory.pressure = 4
        equal(found(paging).map(\.kind), ["memory"], "and said once when the machine is out of memory")

        // Disks.
        var disks = stats
        disks.disk = MachineStats.Disk(path: "/home/j", freeGB: 100, totalGB: 1000)
        disks.disk?.drives = [
            .init(name: "nvme0n1", model: "Samsung SSD 990 PRO 2TB", sizeGB: 2000.4, readMBs: 1840, writeMBs: 0.01, busyPercent: 96, temperature: 61, hotAt: 82, home: true),
            .init(name: "sda", sizeGB: 480, readMBs: 0, writeMBs: 0, busyPercent: 0)
        ]
        let driveFacts = disks.detailFacts.first { $0.id == "disks" }?.figures ?? []
        equal(driveFacts.map(\.title), ["nvme0n1 (home)", "sda"], "a line for each disk")
        equal(driveFacts.first?.value, "61 °C · 96% busy · 1.8 GB/s read", "a disk loading a model")
        equal(driveFacts.first?.help, "Samsung SSD 990 PRO 2TB, 2.0 TB, holds your home folder, too hot at 82 °C.", "what it is, on hover")
        equal(driveFacts.last?.value, "0% busy", "an idle one")
        equal(found(disks).map(\.kind), [], "a warm disk is fine")
        disks.disk?.drives?[0].temperature = 78
        equal(disks.detailFacts.first?.figures.first?.tone, "warn", "close to its limit reads as a warning")
        disks.disk?.drives?[0].temperature = 84
        let hot = found(disks)
        equal(hot.map(\.kind), ["disk"], "past its limit the Doctor says so")
        equal(hot.first?.evidence, "Samsung SSD 990 PRO 2TB is at 84 °C (its maker calls 82 °C too hot).", "with both temperatures")

        // A Mac's whole draw.
        var drawn = stats
        drawn.power = MachineStats.Power(watts: 38, cpu: 20, gpu: 18)
        equal(drawn.detailFacts, [], "no group without the machine's own sensor")
        drawn.power?.system = 61.42
        equal(drawn.detailFacts.first?.figures.first?.value, "61.4 W", "the whole machine's draw")

        // Fans.
        var fans = stats
        fans.thermals.fans = [.init(name: "nct6798 fan 2", rpm: 1180), .init(name: "CPU Fan", rpm: 640)]
        equal(fans.detailFacts.first?.figures.map(\.value), ["1,180 rpm", "640 rpm"], "fans in turns a minute")

        // Error counts.
        var health = stats
        health.health = MachineStats.Health(memoryCorrected: 0, memoryUncorrected: 0, busCorrected: 3, busUncorrected: 0, networkErrors: 0,
                                            networkDropped: 15230, retransmitPercent: 0.4)
        let healthFacts = health.detailFacts.first { $0.id == "health" }?.figures ?? []
        equal(healthFacts.map(\.title), ["Memory Errors", "Graphics Slot Errors", "Network Errors", "Packets Dropped", "Sent Again"], "what the machine counts")
        equal(healthFacts.map(\.value), ["None", "3 corrected", "None", "15,230", "0.4%"], "in words")
        equal(found(health).map(\.kind), [], "a few corrected errors and dropped packets say nothing")
        health.health?.memoryCorrected = 250
        equal(found(health).map(\.severity), [1], "memory that keeps correcting errors is worth knowing")
        health.health?.memoryUncorrected = 1
        let broken = found(health)
        equal(broken.map(\.kind), ["memoryErrors"], "errors it could not correct are found once")
        equal(broken.first?.evidence, "1 memory error could not be corrected since the machine started, and 250 were corrected.", "with the counts")
        health.health = MachineStats.Health(busUncorrected: 2, retransmitPercent: 7.6)
        equal(found(health).map(\.id), ["gpuBus", "network"], "errors on a card's link, and a network that resends")
        equal(MachineStats.Health().isEmpty, true, "no counts is nothing to show")
        equal(MachineFact.count(999), "999", "counts in words")
        equal(MachineFact.count(1_234_567), "1,234,567", "with separators")
        equal(MachineFact.count(0.44), "0.4", "small rates keep a digit")

        #if os(Linux)
        // Linux's own files.
        equal(LinuxExtras.stall("some avg10=1.23 avg60=0.50 avg300=0.10 total=12345\nfull avg10=0.40 avg60=0.10 avg300=0.00 total=99\n"), 1.23, "the ten second share of the some line")
        equal(LinuxExtras.stall(nil), nil, "no file, no figure")
        equal(LinuxExtras.total("RxErr 2\nBadTLP 1\nTOTAL_ERR_COR 3\n"), 3, "a PCIe error file's total")
        equal(LinuxExtras.total("garbage"), nil, "and none without the total line")
        let snmp = "Ip: Forwarding DefaultTTL\nIp: 1 64\nTcp: RtoAlgorithm RtoMin ActiveOpens InSegs OutSegs RetransSegs InErrs\nTcp: 1 200 15 9000 8000 40 0\nUdp: InDatagrams\nUdp: 5\n"
        equal(LinuxExtras.tcp(snmp)?.sent, 8000, "segments sent")
        equal(LinuxExtras.tcp(snmp)?.again, 40, "and sent again")
        expect(LinuxExtras.tcp("Tcp: OutSegs\n") == nil, "half a table is none")

        // A made-up machine: an NVMe disk with a home partition under an encrypted volume, fans, and counters.
        let root = NSTemporaryDirectory() + "tokenmeter-extras-\(ProcessInfo.processInfo.processIdentifier)"
        let files = FileManager.default
        try? files.removeItem(atPath: root)
        defer { try? files.removeItem(atPath: root) }
        func put(_ path: String, _ text: String) {
            try? files.createDirectory(atPath: (root + path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? text.write(toFile: root + path, atomically: true, encoding: .utf8)
        }
        put("/sys/block/nvme0n1/size", "3907029168\n")
        put("/sys/block/nvme0n1/device/model", "Samsung SSD 990 PRO 2TB   \n")
        put("/sys/block/nvme0n1/device/hwmon3/temp1_input", "41850\n")
        put("/sys/block/nvme0n1/device/hwmon3/temp1_max", "81850\n")
        put("/sys/block/nvme0n1/nvme0n1p2/partition", "2\n")
        put("/sys/block/loop0/size", "8\n")
        put("/sys/block/dm-0/slaves/nvme0n1p2/dev", "259:2\n")
        try? files.createDirectory(atPath: root + "/sys/class/block", withIntermediateDirectories: true)
        try? files.createSymbolicLink(atPath: root + "/sys/class/block/nvme0n1p2", withDestinationPath: root + "/sys/block/nvme0n1/nvme0n1p2")
        try? files.createDirectory(atPath: root + "/dev/mapper", withIntermediateDirectories: true)
        try? files.createSymbolicLink(atPath: root + "/dev/mapper/luks-home", withDestinationPath: "../dm-0")
        let mounts = "22 1 259:1 / / rw,relatime shared:1 - ext4 /dev/nvme0n1p1 rw\n36 22 253:0 / /home rw,relatime shared:2 - btrfs /dev/mapper/luks-home rw\n"
        equal(LinuxExtras.drive(holding: "/home/j", mounts: mounts, root: root), "nvme0n1", "the home folder's disk, through the encrypted volume and the partition")
        equal(LinuxExtras.drive(holding: "/srv", mounts: "22 1 0:25 / / rw - tmpfs tmpfs rw\n", root: root), nil, "a mount that is no disk has none")
        put("/proc/self/mountinfo", mounts)
        func diskstats(_ read: Int, _ busy: Int) -> String {
            " 259       0 nvme0n1 100 0 \(read) 50 10 0 2048 5 0 \(busy) 55 0 0 0 0\n 259       2 nvme0n1p2 1 0 8 0 0 0 0 0 0 0 0\n   7       0 loop0 1 0 8 0 0 0 0 0 0 0 0\n"
        }
        put("/proc/diskstats", diskstats(1000, 100))
        put("/proc/vmstat", "nr_free_pages 1\npswpin 100\npswpout 200\npgmajfault 50\n")
        put("/proc/pressure/memory", "some avg10=4.50 avg60=1.00 avg300=0.20 total=1\nfull avg10=1.00 avg60=0.10 avg300=0.00 total=1\n")
        put("/proc/pressure/io", "some avg10=12.00 avg60=1.00 avg300=0.20 total=1\n")
        for core in 0..<2 {
            put("/sys/devices/system/cpu/cpu\(core)/cpufreq/scaling_cur_freq", core == 0 ? "4800000\n" : "1200000\n")
            put("/sys/devices/system/cpu/cpu\(core)/cpufreq/cpuinfo_max_freq", core == 0 ? "5200000\n" : "3900000\n")
        }
        put("/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver", "intel_pstate\n")
        put("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor", "powersave\n")
        put("/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference", "balance_power\n")
        put("/sys/class/hwmon/hwmon0/name", "nct6798\n")
        put("/sys/class/hwmon/hwmon0/fan1_input", "0\n")
        put("/sys/class/hwmon/hwmon0/fan2_input", "1180\n")
        put("/sys/class/hwmon/hwmon0/fan2_label", "CPU Fan\n")
        put("/sys/class/hwmon/hwmon1/name", "amdgpu\n")
        put("/sys/class/hwmon/hwmon1/fan1_input", "900\n")
        put("/sys/devices/system/edac/mc/mc0/ce_count", "4\n")
        put("/sys/devices/system/edac/mc/mc0/ue_count", "0\n")
        put("/sys/class/drm/card0/device/aer_dev_correctable", "RxErr 1\nTOTAL_ERR_COR 1\n")
        put("/sys/class/drm/card0/device/aer_dev_fatal", "TOTAL_ERR_FATAL 0\n")
        put("/sys/class/drm/card0-DP-1/status", "connected\n")
        put("/sys/class/net/enp5s0/statistics/rx_errors", "2\n")
        put("/sys/class/net/enp5s0/statistics/tx_dropped", "7\n")
        put("/sys/class/net/lo/statistics/rx_errors", "99\n")
        put("/sys/class/net/docker0/statistics/rx_dropped", "99\n")
        put("/sys/class/infiniband/mlx5_0/ports/1/counters/symbol_error", "0\n")
        put("/sys/class/infiniband/mlx5_0/ports/1/counters/link_downed", "2\n")
        put("/proc/net/snmp", "Tcp: OutSegs RetransSegs\nTcp: 1000 10\n")
        put("/proc/4242/status", "Name:\tllama-server\nVmRSS:\t  100 kB\nVmSwap:\t 2097152 kB\n")
        put("/proc/4242/io", "rchar: 5\nread_bytes: 1000000\nwrite_bytes: 0\n")
        put("/proc/4242/stat", "4242 (llama server) S 1 4242 4242 0 -1 4194560 500 0 30 0 100 20 0 0 20 0 8 0 100 1000 100\n")

        let extras = LinuxExtras(root: root)
        var memory = MachineStats.Memory()
        extras.paging(into: &memory, now: now)
        equal(memory.swapInMBs, nil, "no rate on the first read")
        equal(memory.stallMemory, 4.5, "stalls at once")
        equal(memory.stallCPU, nil, "and none where the kernel has no file")
        var cpu = MachineStats.CPU()
        extras.clocks(into: &cpu, count: 2, now: now)
        equal(cpu.coreMHz, [4800, 1200], "each core's clock")
        equal(cpu.mhz, 3000, "their average")
        equal(cpu.maxMHz, 5200, "the fastest any may run")
        equal([cpu.driver, cpu.governor, cpu.preference], ["intel_pstate", "powersave", "balance_power"], "what picks the clock")
        equal(extras.fans(now: now), [.init(name: "CPU Fan", rpm: 1180)], "the fan that turns, by its label, without the graphics card's own")
        let first = extras.drives(home: "/home/j", now: now)
        equal(first?.map(\.name), ["nvme0n1"], "whole disks only, without loop devices")
        equal(first?.first?.model, "Samsung SSD 990 PRO 2TB", "its model")
        equal(first?.first.map { ($0.sizeGB ?? 0).rounded() }, 2000, "its size")
        equal(first?.first?.temperature, 41.85, "its temperature")
        equal(first?.first?.hotAt, 81.85, "and its limit")
        equal(first?.first?.home, true, "it holds the home folder")
        equal(first?.first?.busyPercent, nil, "no rate on the first read")
        var row = MachineStats.Process(pid: 4242, name: "llama-server", port: 8080, server: "llama:8080", cpu: 0, memoryGB: 1)
        extras.process(4242, into: &row, now: now)
        equal(row.swapGB, 2, "a process's memory in swap")
        equal(row.readMBs, nil, "no rate on the first read")
        let counts = extras.health(now: now)
        equal(counts?.memoryCorrected, 4, "memory errors corrected")
        equal(counts?.memoryUncorrected, 0, "and not")
        equal(counts?.busCorrected, 1, "a card's link errors, the card counted once")
        equal(counts?.busUncorrected, 0, "none of them fatal")
        equal(counts?.networkErrors, 2, "network errors without loopback")
        equal(counts?.networkDropped, 7, "drops without the container bridge")
        equal(counts?.linkErrors, 2, "fast link counters")
        equal(counts?.retransmitPercent, nil, "no share on the first read")

        // Ten seconds on.
        let later = now.addingTimeInterval(10)
        put("/proc/vmstat", "pswpin 2660\npswpout 200\npgmajfault 1050\n")
        put("/proc/diskstats", diskstats(1000 + 4_000_000, 100 + 2500))
        put("/proc/net/snmp", "Tcp: OutSegs RetransSegs\nTcp: 3000 70\n")
        put("/proc/4242/io", "read_bytes: 501000000\n")
        put("/proc/4242/stat", "4242 (llama server) S 1 4242 4242 0 -1 4194560 500 0 230 0 100 20 0 0 20 0 8 0 100 1000 100\n")
        extras.paging(into: &memory, now: later)
        let page = Double(sysconf(Int32(_SC_PAGESIZE)))
        equal(memory.swapInMBs.map { ($0 * 1000).rounded() }, (2560 * page / 10 / 1_000_000 * 1000).rounded(), "pages swapped in, as megabytes a second")
        equal(memory.swapOutMBs, 0, "none swapped out")
        equal(memory.majorFaults, 100, "hard page faults a second")
        let second = extras.drives(home: "/home/j", now: later)
        equal(second?.first?.readMBs.map { $0.rounded() }, 205, "sectors read, as megabytes a second")
        equal(second?.first?.busyPercent, 25, "the share of the time it was working")
        extras.process(4242, into: &row, now: later)
        equal(row.readMBs, 50, "what the process read from disk")
        equal(row.majorFaults, 20, "and its hard page faults a second")
        equal(extras.health(now: later)?.retransmitPercent, 3, "the share sent again between the two reads")
        #endif
    }
}
