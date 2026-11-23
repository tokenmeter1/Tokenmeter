import Foundation

/// Intel's graphics on Linux: the names from pci.ids, the drivers' throttle reasons, and each program's share of a
/// card from the kernel's per-file accounting (written from the i915, xe and amdgpu drivers' sources).
extension Tests {
    static func intelGPU() {
        #if os(Linux)
        // Names.
        let list = """
        # comment
        1002  Advanced Micro Devices, Inc. [AMD/ATI]
        \t56a0  Not Intel's
        8086  Intel Corporation
        \t56a0  DG2 [Arc A770]
        \t\t1849 6007  A770 Phantom Gaming
        \t56b1  DG2 [Arc Pro A40/A50]
        \t64a0  Core Ultra 200V Series Processors Arc Graphics 130V/140V GPU
        \t6420  Lunar Lake [Intel Graphics]
        \te211  Battlemage G21 [Arc Pro B60]
        \t7d1d  Core Ultra 200H/200V Series Processors NPU
        10de  NVIDIA Corporation
        \te20b  Not Intel's either
        """
        equal(PCINames.name(vendor: "8086", device: "56a0", in: list), "DG2 [Arc A770]", "a device under its own vendor")
        equal(PCINames.name(vendor: "8086", device: "e20b", in: list), nil, "not one under the next vendor")
        equal(PCINames.name(vendor: "8086", device: "1849", in: list), nil, "nor a subsystem line")
        equal(PCINames.intel(listed: "DG2 [Arc A770]"), "Intel Arc A770", "the name in brackets, with Intel in front")
        equal(PCINames.intel(listed: "Battlemage G21 [Arc Pro B60]"), "Intel Arc Pro B60", "a Pro card")
        equal(PCINames.intel(listed: "Lunar Lake [Intel Graphics]"), "Intel Graphics", "Intel isn't said twice")
        equal(PCINames.intel(listed: "Core Ultra 200V Series Processors Arc Graphics 130V/140V GPU"), "Intel Arc Graphics 130V/140V", "a name without brackets")
        equal(PCINames.intel(listed: "Core Ultra 200H/200V Series Processors NPU"), nil, "a name that says nothing of graphics")
        equal(PCINames.intel(device: "0x56a0", integrated: false, root: "/nowhere"), "Intel Arc Graphics", "a card without the list")
        equal(PCINames.intel(device: nil, integrated: true, root: "/nowhere"), "Intel Graphics", "a processor's own without the list")

        // Reasons.
        equal(IntelGPU.held([]), [], "no reason holds")
        equal(IntelGPU.held(["status", "pl1", "pl4"]), ["power"], "power limits are one reason")
        equal(IntelGPU.held(["vr_tdc", "thermal", "status"]), ["heat", "power"], "heat first")
        equal(IntelGPU.held(["soc_thermal", "mem_thermal", "pwrbrk", "psys_pl2", "iccmax"]), ["heat", "power", "brake"], "the newer cards' names")
        equal(IntelGPU.held(["status"]), ["limits"], "held, with no reason given")
        equal(IntelGPU.held(["p0_freq"]), [], "running at its top clock holds nothing back")

        // One file's accounting, as each driver writes it.
        let i915 = "pos:\t0\nflags:\t02100002\nmnt_id:\t26\nino:\t262\ndrm-driver:\ti915\ndrm-pdev:\t0000:03:00.0\ndrm-client-id:\t5\n"
            + "drm-total-system0:\t512 KiB\ndrm-resident-system0:\t512 KiB\ndrm-total-local0:\t8 MiB\ndrm-shared-local0:\t0\n"
            + "drm-resident-local0:\t6291456 KiB\ndrm-engine-render:\t1000000000 ns\ndrm-engine-capacity-video:\t2\ndrm-engine-video:\t0 ns\n"
        let first = DRMClients.client(i915)
        equal(first?.driver, "i915", "the driver")
        equal(first?.device, "0000:03:00.0", "the card")
        equal(first?.id, "5", "the file's id")
        equal(first?.engines, ["render": 1_000_000_000, "video": 0], "time on each kind of engine")
        equal(first?.capacity, ["video": 2], "and how many engines of a kind there are")
        equal(first?.cardBytes, 6_291_456 * 1024, "memory resident on the card, not its total")
        equal(first?.memoryBytes, 6_291_456 * 1024, "the card's memory counts where there is some")
        let xe = "drm-driver:\txe\ndrm-client-id:\t9\ndrm-pdev:\t0000:00:02.0\ndrm-total-system:\t5 MiB\ndrm-resident-system:\t4 MiB\ndrm-resident-gtt:\t1024 KiB\n"
            + "drm-cycles-rcs:\t10\ndrm-total-cycles-rcs:\t1000\ndrm-cycles-ccs:\t600\ndrm-total-cycles-ccs:\t1000\ndrm-engine-capacity-ccs:\t1\n"
        let shared = DRMClients.client(xe)
        equal(shared?.cycles, ["rcs": 10, "ccs": 600], "xe counts the card's clock ticks")
        equal(shared?.totalCycles, ["rcs": 1000, "ccs": 1000], "against the ticks gone by")
        equal(shared?.memoryBytes, 5 * 1_048_576, "graphics that share the computer's memory count what they hold of it")
        let amd = "drm-driver:\tamdgpu\ndrm-client-id:\t41\ndrm-pdev:\t0000:0c:00.0\npasid:\t32770\ndrm-memory-vram:\t2097152 KiB\ndrm-memory-gtt: \t100 KiB\n"
            + "drm-engine-gfx:\t5 ns\ndrm-engine-compute:\t7000000000 ns\n"
        equal(DRMClients.client(amd)?.cardBytes, 2_097_152 * 1024, "amdgpu's older line for the card's memory")
        equal(DRMClients.client(amd)?.engines["compute"], 7_000_000_000, "and its engines")
        equal(DRMClients.client("pos:\t0\nflags:\t02\n"), nil, "a file that isn't a card's")

        // Load: a program computing 60% of two seconds while another draws 10% of them. The kinds run side by
        // side, so the card is 60% busy, not 70.
        func i915Client(_ id: String, render: Double, compute: Double, memory: Double) -> DRMClients.Client {
            DRMClients.Client(driver: "i915", device: "0000:03:00.0", id: id, engines: ["render": render, "compute": compute],
                              capacity: ["compute": 4], cardBytes: memory)
        }
        let before = ["0000:03:00.0#5": i915Client("5", render: 0, compute: 100, memory: 0), "0000:03:00.0#6": i915Client("6", render: 50, compute: 0, memory: 0)]
        let now = ["0000:03:00.0#5": i915Client("5", render: 0, compute: 100 + 4.8e9, memory: 6 * 1_073_741_824),
                   "0000:03:00.0#6": i915Client("6", render: 50 + 0.2e9, compute: 0, memory: 1_073_741_824)]
        let owners: [String: Int32] = ["0000:03:00.0#5": 4242, "0000:03:00.0#6": 900]
        let usage = DRMClients.usage(now: now, before: before, seconds: 2, owners: owners)
        equal(usage.devices["0000:03:00.0"]?.busy.map { ($0 * 10).rounded() / 10 }, 60, "the card's busiest kind of engine, over its four compute engines")
        equal(usage.devices["0000:03:00.0"]?.memoryGB, 7, "memory over every program")
        equal(usage.processes[4242]?.busy.map { ($0 * 10).rounded() / 10 }, 60, "the server's share")
        equal(usage.processes[900]?.busy.map { ($0 * 10).rounded() / 10 }, 10, "the desktop's share")
        equal(usage.processes[4242]?.memoryGB, 6, "and its memory")
        let cold = DRMClients.usage(now: now, before: [:], seconds: 0, owners: owners)
        equal(cold.devices["0000:03:00.0"]?.busy, nil, "no load from one reading")
        equal(cold.devices["0000:03:00.0"]?.memoryGB, 7, "but the memory at once")

        // xe: ticks on the card's clock against the ticks gone by.
        var earlier = DRMClients.Client(driver: "xe", device: "0000:03:00.0", id: "9")
        earlier.cycles = ["ccs": 1000]; earlier.totalCycles = ["ccs": 50_000]
        var later = earlier
        later.cycles = ["ccs": 13_000]; later.totalCycles = ["ccs": 70_000]
        let ticks = DRMClients.usage(now: ["k": later], before: ["k": earlier], seconds: 1, owners: ["k": 7])
        equal(ticks.devices["0000:03:00.0"]?.busy, 60, "12,000 of 20,000 ticks")
        // A counter that went backwards (the program restarted with the same id) counts as nothing, not as a spike.
        let reset = DRMClients.usage(now: ["k": earlier], before: ["k": later], seconds: 1, owners: ["k": 7])
        equal(reset.devices["0000:03:00.0"]?.busy, 0, "a counter that went back")
        #endif
    }
}
