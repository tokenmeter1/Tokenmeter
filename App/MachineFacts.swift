import Foundation

/// A figure as the Servers page shows it: a caption, the value in words and how it reads. Worked out here, once,
/// so the Mac app and the KDE app (which gets them from `GET /server`) say the same thing.
struct MachineFact: Codable, Equatable, Identifiable {
    var title: String
    var value: String
    /// "" for a plain figure, "good", "warn" or "bad".
    var tone: String = ""
    /// A sentence for the figure's tooltip, where it needs one.
    var help: String?

    var id: String { title }
}

/// One graphics card's own figures beyond its load and memory: whether anything holds it back, and its power
/// limit, slot, memory activity, fan and memory errors.
struct GPUCardFacts: Codable, Equatable, Identifiable {
    /// The card's place among the machine's cards.
    var id: Int
    var name: String
    /// "Slowed for heat", "At its power limit", "Nothing holds it back"; left out where the driver doesn't say.
    var status: MachineFact?
    var figures: [MachineFact]
}

extension MachineStats {
    /// Each card that says more than its load and memory, in the machine's order.
    var cardFacts: [GPUCardFacts] {
        let cards = gpus ?? []
        return cards.enumerated().compactMap { index, card in
            let figures = card.figures(alone: cards.count == 1)
            let status = card.status
            guard !figures.isEmpty || status != nil else { return nil }
            return GPUCardFacts(id: index, name: card.name ?? "Graphics card \(index + 1)", status: status, figures: figures)
        }
    }
}

extension MachineStats.GPUCard {
    /// What the driver says holds the card back, the most pressing reason first.
    var status: MachineFact? {
        guard let held else { return nil }
        if held.contains("heat") {
            return MachineFact(title: "State", value: "Slowed for heat", tone: "bad",
                               help: "The card says it lowered its clock to cool down.")
        }
        if held.contains("hardware") {
            return MachineFact(title: "State", value: "Slowed by its own protection", tone: "bad",
                               help: "The card says its hardware protection lowered its clock (heat or power).")
        }
        if held.contains("brake") {
            return MachineFact(title: "State", value: "Held by the power supply", tone: "bad",
                               help: "The card says the power supply signalled it to draw less.")
        }
        if held.contains("power") {
            let lowered = powerLimitWatts.flatMap { limit in powerDefaultWatts.map { limit < $0 * 0.95 } } ?? false
            return MachineFact(title: "State", value: lowered ? "At a lowered power limit" : "At its power limit", tone: lowered ? "warn" : "",
                               help: lowered ? "The card draws all its power limit allows, and the limit was set below the one it shipped with."
                                             : "The card draws all its power limit allows, which is how it runs at full load.")
        }
        if held.contains("setting") {
            return MachineFact(title: "State", value: "Clock set by an application", tone: "",
                               help: "An application asked the driver for a fixed clock.")
        }
        if held.contains("limits") {
            return MachineFact(title: "State", value: "Held by its limits", tone: "warn", help: "The driver says the card is held back, not why.")
        }
        return MachineFact(title: "State", value: "Nothing holds it back", tone: "good",
                           help: "The driver gives no reason for the card to run under its full clock.")
    }

    /// The card's figures. `alone` leaves out what the page already shows for a machine's only card (its clock).
    func figures(alone: Bool) -> [MachineFact] {
        var facts: [MachineFact] = []
        func watts(_ value: Double) -> String { String(format: value >= 100 ? "%.0f W" : "%.1f W", value) }
        if let drawn = self.watts { facts.append(MachineFact(title: "Draw", value: watts(drawn))) }
        if let limit = powerLimitWatts {
            let lowered = powerDefaultWatts.map { limit < $0 * 0.95 } ?? false
            facts.append(MachineFact(title: "Power Limit", value: lowered ? "\(watts(limit)) of \(watts(powerDefaultWatts!))" : watts(limit),
                                     tone: lowered ? "warn" : "",
                                     help: lowered ? "The most the card may draw, set below the limit it shipped with." : "The most the card may draw."))
        }
        if !alone, let mhz { facts.append(MachineFact(title: "Clock", value: String(format: "%.0f MHz", mhz))) }
        if let busy = memoryBusyPercent {
            facts.append(MachineFact(title: "Memory Activity", value: String(format: "%.0f%%", busy),
                                     help: "The share of the time the card's memory was being read or written."))
        }
        if let limit = slowdownTemperature {
            let close = temperature.map { $0 >= limit - 5 } ?? false
            facts.append(MachineFact(title: "Slows Down At", value: String(format: "%.0f °C", limit), tone: close ? "warn" : "",
                                     help: "The temperature at which the card lowers its clock to protect itself."))
        }
        if let rpm = fanRPM { facts.append(MachineFact(title: "Fan", value: String(format: "%.0f rpm", rpm))) }
        if let link {
            let narrow = link.maxWidth.map { link.width < $0 } ?? false
            var value = link.words
            // "PCIe 4.0 x8 of x16", or "PCIe 1.0 x16 of 4.0 x16" where the generation is the lower one.
            if link.isReduced {
                let most = link.maxGeneration ?? link.generation
                value += " of " + (most > link.generation ? "\(most).0 " : "") + "x\(link.maxWidth ?? link.width)"
            }
            facts.append(MachineFact(title: "Slot", value: value, tone: narrow ? "warn" : "",
                                     help: narrow ? "The card uses fewer lanes than it and the slot could. That slows loading models and sharing one between cards."
                                         : link.isReduced ? "Cards drop to an older PCIe generation while idle and come back up under load."
                                         : "The PCIe generation and lanes the card is connected with."))
        }
        if let into = busSentToCard { facts.append(MachineFact(title: "Into the Card", value: MachineFact.rate(into), help: "What crosses the slot to the card, as when a model loads.")) }
        if let out = busFromCard { facts.append(MachineFact(title: "Out of the Card", value: MachineFact.rate(out), help: "What crosses the slot from the card.")) }
        if memoryErrorsCorrected != nil || memoryErrorsUncorrected != nil {
            let bad = memoryErrorsUncorrected ?? 0, fixed = memoryErrorsCorrected ?? 0
            let value = bad > 0 ? "\(bad) not corrected" + (fixed > 0 ? ", \(fixed) corrected" : "") : fixed > 0 ? "\(fixed) corrected" : "None"
            facts.append(MachineFact(title: "Memory Errors", value: value, tone: bad > 0 ? "bad" : fixed > 0 ? "warn" : "",
                                     help: "Errors in the card's memory counted since its driver loaded."))
        }
        return facts
    }

    /// What the card receives over its slot, and what it sends, in megabytes a second.
    var busSentToCard: Double? { busReceivedMBs }
    var busFromCard: Double? { busSentMBs }
}

extension MachineFact {
    /// "1.5 GB/s", "240 MB/s", "12 KB/s" from megabytes a second.
    static func rate(_ megabytes: Double) -> String {
        if megabytes >= 1000 { return String(format: "%.1f GB/s", megabytes / 1000) }
        if megabytes >= 10 { return String(format: "%.0f MB/s", megabytes) }
        if megabytes >= 1 { return String(format: "%.1f MB/s", megabytes) }
        return String(format: "%.0f KB/s", megabytes * 1000)
    }
}

/// A handful of figures under one heading on a machine's page: "Processor", "Paging", "Disks", "Fans", "Health".
struct MachineFactGroup: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var figures: [MachineFact]
}

extension MachineStats {
    /// What the machine says beyond its load and memory, in words, a group at a time. Groups with nothing to say
    /// are left out, so a machine that reports none of it has no groups.
    var detailFacts: [MachineFactGroup] {
        var groups: [MachineFactGroup] = []
        func add(_ id: String, _ title: String, _ figures: [MachineFact]) {
            if !figures.isEmpty { groups.append(MachineFactGroup(id: id, title: title, figures: figures)) }
        }
        if let system = power?.system {
            add("power", "Power", [MachineFact(title: "Whole Machine", value: String(format: system >= 100 ? "%.0f W" : "%.1f W", system),
                                               help: "What the whole machine draws, from its own power sensor: the chip, memory, disks, fans and a built-in screen. The Power card counts the chip alone.")])
        }
        add("cpu", "Processor Clock", cpu.clockFacts)
        add("paging", "Paging and Waiting", memory.pagingFacts)
        add("disks", "Disks", (disk?.drives ?? []).map(\.fact))
        add("fans", "Fans", (thermals.fans ?? []).map { MachineFact(title: $0.name, value: MachineFact.count($0.rpm) + " rpm") })
        add("health", "Error Counts", health?.facts ?? [])
        return groups
    }
}

extension MachineStats.CPU {
    /// The cores' clocks and what picks them.
    var clockFacts: [MachineFact] {
        var facts: [MachineFact] = []
        func ghz(_ mhz: Double) -> String { String(format: "%.2f GHz", mhz / 1000) }
        if let speeds = coreMHz, let fastest = speeds.max(), let slowest = speeds.min() {
            facts.append(MachineFact(title: "Fastest Core", value: ghz(fastest), help: "The clock of the core running fastest now."))
            facts.append(MachineFact(title: "Slowest Core", value: ghz(slowest), help: "The clock of the core running slowest now. Idle cores slow down by themselves."))
        }
        if let maxMHz { facts.append(MachineFact(title: "Top Clock", value: ghz(maxMHz), help: "The fastest clock the processor lets a core reach.")) }
        if let governor {
            facts.append(MachineFact(title: "Clock Policy", value: governor, tone: savesPower ? "warn" : "",
                                     help: (savesPower ? "The system holds the clock down to save power, which slows a model that runs on the processor. "
                                                       : "The governor that picks the cores' clock. ")
                                         + (driver.map { "Driver: \($0)." } ?? "")))
        }
        if let preference {
            facts.append(MachineFact(title: "Preference", value: preference.replacingOccurrences(of: "_", with: " "), tone: preference == "power" ? "warn" : "",
                                     help: "The hint the processor gets for trading speed against power when it picks its own clock."))
        }
        return facts
    }
}

extension MachineStats.Memory {
    /// Swap traffic, pages read back from disk, and how long programs stood still.
    var pagingFacts: [MachineFact] {
        var facts: [MachineFact] = []
        if let rate = swapInMBs {
            facts.append(MachineFact(title: "Swap In", value: MachineFact.rate(rate), tone: rate >= 1 ? "warn" : "",
                                     help: "Memory being read back from swap now. A model that comes back from swap runs many times slower while it does."))
        }
        if let rate = swapOutMBs {
            facts.append(MachineFact(title: "Swap Out", value: MachineFact.rate(rate), tone: rate >= 1 ? "warn" : "",
                                     help: "Memory being written out to swap now, to make room."))
        }
        if let faults = majorFaults {
            facts.append(MachineFact(title: "Read Back from Disk", value: MachineFact.count(faults) + "/s",
                                     help: "How often a second a program waited for the disk to get a piece of its memory back. High while a model loads; a problem when it stays high while one writes."))
        }
        func waited(_ title: String, _ share: Double?, _ help: String) {
            guard let share else { return }
            facts.append(MachineFact(title: title, value: String(format: share < 10 ? "%.1f%%" : "%.0f%%", share),
                                     tone: share >= 25 ? "bad" : share >= 10 ? "warn" : "", help: help))
        }
        waited("Waiting for Memory", stallMemory, "Share of the last ten seconds in which some program stood still until memory was freed for it.")
        waited("Waiting for a Core", stallCPU, "Share of the last ten seconds in which some program was ready to run and had no free core.")
        waited("Waiting for Disk", stallDisk, "Share of the last ten seconds in which some program stood still until the disk answered.")
        return facts
    }
}

extension MachineStats.Disk.Drive {
    /// Whether the disk is at or past the temperature its maker calls too hot (80 °C where it names none).
    var isHot: Bool { temperature.map { $0 >= (hotAt ?? 80) } ?? false }

    /// The disk on one line: "41 °C · 3% busy · 120 MB/s read".
    var fact: MachineFact {
        var parts: [String] = []
        if let temperature { parts.append(String(format: "%.0f °C", temperature)) }
        if let busyPercent { parts.append(String(format: "%.0f%% busy", busyPercent)) }
        if let readMBs, readMBs >= 0.05 { parts.append(MachineFact.rate(readMBs) + " read") }
        if let writeMBs, writeMBs >= 0.05 { parts.append(MachineFact.rate(writeMBs) + " written") }
        var about: [String] = []
        if let model { about.append(model) }
        if let sizeGB { about.append(sizeGB >= 1000 ? String(format: "%.1f TB", sizeGB / 1000) : String(format: "%.0f GB", sizeGB)) }
        if home { about.append("holds your home folder") }
        if let hotAt { about.append(String(format: "too hot at %.0f °C", hotAt)) }
        let close = temperature.map { $0 >= (hotAt ?? 80) - 5 } ?? false
        return MachineFact(title: name + (home ? " (home)" : ""), value: parts.isEmpty ? "Idle" : parts.joined(separator: " · "),
                           tone: isHot ? "bad" : close ? "warn" : "", help: about.isEmpty ? nil : about.joined(separator: ", ") + ".")
    }
}

extension MachineStats.Health {
    /// The counts the machine keeps, each since it started.
    var facts: [MachineFact] {
        var facts: [MachineFact] = []
        func pair(_ title: String, fixed: Int?, bad: Int?, help: String) {
            guard fixed != nil || bad != nil else { return }
            let fixed = fixed ?? 0, bad = bad ?? 0
            let value = bad > 0 ? "\(bad) not corrected" + (fixed > 0 ? ", \(fixed) corrected" : "") : fixed > 0 ? "\(fixed) corrected" : "None"
            facts.append(MachineFact(title: title, value: value, tone: bad > 0 ? "bad" : fixed > 0 ? "warn" : "", help: help))
        }
        pair("Memory Errors", fixed: memoryCorrected, bad: memoryUncorrected,
             help: "Errors in the computer's memory that its error correction (ECC) put right, or could not, since it started.")
        pair("Graphics Slot Errors", fixed: busCorrected, bad: busUncorrected,
             help: "Errors on the graphics cards' PCIe links since the machine started. A few corrected ones are normal; many point at a riser cable or a card not seated well.")
        if let networkErrors {
            facts.append(MachineFact(title: "Network Errors", value: networkErrors == 0 ? "None" : MachineFact.count(Double(networkErrors)),
                                     help: "Packets that arrived or left damaged on this machine's network cards since it started."))
        }
        if let networkDropped {
            facts.append(MachineFact(title: "Packets Dropped", value: networkDropped == 0 ? "None" : MachineFact.count(Double(networkDropped)),
                                     help: "Packets the network cards dropped since the machine started. Some are normal on a busy network."))
        }
        if let share = retransmitPercent {
            facts.append(MachineFact(title: "Sent Again", value: String(format: share < 10 ? "%.1f%%" : "%.0f%%", share),
                                     tone: share >= 5 ? "bad" : share >= 2 ? "warn" : "",
                                     help: "Share of what this machine sent over TCP in the last half minute that it had to send again. Counted from traffic that already flows; nothing is sent to measure it."))
        }
        if let linkErrors {
            facts.append(MachineFact(title: "Fast Link Errors", value: linkErrors == 0 ? "None" : MachineFact.count(Double(linkErrors)),
                                     tone: linkErrors > 0 ? "warn" : "",
                                     help: "Symbol errors, receive errors and link drops on InfiniBand and RoCE ports since the machine started."))
        }
        return facts
    }
}

extension MachineFact {
    /// "1,240", "12", "0.4": a count or a rate without needless digits.
    static func count(_ value: Double) -> String {
        if value > 0, value < 10, value != value.rounded() { return String(format: "%.1f", value) }
        let whole = String(format: "%.0f", value)
        guard whole.count > 3 else { return whole }
        var out = "", digits = 0
        for character in whole.reversed() {
            if digits > 0, digits % 3 == 0 { out.append(",") }
            out.append(character); digits += 1
        }
        return String(out.reversed())
    }
}
