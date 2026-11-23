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
