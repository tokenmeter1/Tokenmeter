import SwiftUI

/// The part of a server card for what only some engines measure: time to first token, queue wait, average
/// reading speed, batching, draft acceptance, preemptions, how requests ended, and memory or heat pressure.
/// Shows nothing for an engine that reports none of it.
struct ServerInsights: View {
    let extras: EngineExtras
    /// How each figure is known, by name (`Confidence.figures`); empty where nothing says, as for a server on
    /// an older Tokenmeter, whose figures then show without a dot.
    var figures: [String: Provenance] = [:]

    private struct Item: Identifiable {
        let id: String
        /// Nil for a figure that isn't known, shown as a dash in the colour of why.
        let value: String?
        var unit: String?
        var help: String
        var figure: Provenance?
    }

    private var items: [Item] {
        var items: [Item] = []
        if let time = extras.firstToken {
            items.append(Item(id: "First Token", value: shortDuration(time),
                              help: "How long a typical request waits for its first token (the median).", figure: figures["firstToken"]))
        } else if let figure = figures["firstToken"], figure.availability != .notApplicable {
            // The figure people ask about most, so where it is missing its dash says why.
            items.append(Item(id: "First Token", value: nil, help: figure.method, figure: figure))
        }
        if let time = extras.firstTokenSlow {
            items.append(Item(id: "First Token, Slow", value: shortDuration(time),
                              help: "One request in twenty waits longer than this for its first token (the 95th percentile)."))
        }
        if let gap = extras.interTokenLatency {
            items.append(Item(id: "Between Tokens", value: shortDuration(gap),
                              help: "The typical gap between two tokens of a reply (the median inter-token latency)."))
        }
        if let time = extras.requestLatency {
            items.append(Item(id: "Request Time", value: shortDuration(time),
                              help: "How long a typical request takes from arrival to its last token (the median).", figure: figures["requestLatency"]))
        }
        if let wait = extras.queueWait {
            items.append(Item(id: "Queue Wait", value: shortDuration(wait),
                              help: "How long requests wait before the engine starts on them.", figure: figures["queueWait"]))
        }
        if let speed = extras.averagePromptTPS {
            items.append(Item(id: "Avg. Prompt", value: String(format: "%.0f", speed), unit: "tok/s",
                              help: "Prompt tokens read per second, over the requests finished so far."))
        }
        if let batch = extras.batchSize {
            items.append(Item(id: "Batch", value: String(format: "%.1f", batch), unit: extras.batchUnit.isEmpty ? nil : extras.batchUnit,
                              help: "How much the engine works on in one step. Close to 1 slot means extra slots sit idle."))
        }
        if let share = extras.draftAcceptance {
            items.append(Item(id: "Draft Accepted", value: String(format: "%.0f%%", share * 100),
                              help: "Share of the drafter's tokens the main model kept."))
        }
        if let count = extras.preemptions {
            items.append(Item(id: "Preemptions", value: "\(count)",
                              help: "Requests pushed aside to free KV cache. More than a few means the cache is too small for the load."))
        }
        if let tokens = extras.peakContext {
            items.append(Item(id: "Peak Context", value: shortTokens(tokens),
                              help: "The longest context the server has held at once."))
        }
        if let reaction = extras.reactionMs {
            items.append(Item(id: "Reaction", value: shortDuration(reaction / 1000), help: NetworkWords.reactionHelp,
                              figure: Provenance(grade: .calculated, availability: .reported, source: "Tokenmeter's own calls to it",
                                                 method: NetworkWords.reactionMethod)))
        }
        for figure in extras.figures {
            items.append(Item(id: figure.id, value: figure.value, unit: figure.unit, help: figure.help))
        }
        return items
    }

    /// "stop 92%  ·  length 6%  ·  abort 2%", most common first.
    private var finishes: String? {
        let total = extras.finishReasons.values.reduce(0, +)
        guard total > 0 else { return nil }
        return extras.finishReasons.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(4).map { reason, count in
            let share = Double(count) / Double(total) * 100
            return "\(reason) \(share > 0 && share < 1 ? "<1" : String(format: "%.0f", share))%"
        }.joined(separator: "  ·  ")
    }

    var body: some View {
        let items = self.items
        let finishes = self.finishes
        if !items.isEmpty || finishes != nil || extras.memoryPressure != nil || extras.thermalState != nil || extras.prefillHelper != nil {
            VStack(alignment: .leading, spacing: 12) {
                if !items.isEmpty {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                        ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { index in
                            GridRow {
                                cell(items[index])
                                if index + 1 < items.count {
                                    cell(items[index + 1])
                                } else {
                                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                }
                            }
                        }
                    }
                }
                if let helper = extras.prefillHelper {
                    PrefillHelperLine(helper: helper)
                }
                if let finishes {
                    (Text("Finished ").foregroundColor(.secondary) + Text(finishes))
                        .font(.sized(.caption).monospacedDigit()).lineLimit(2)
                        .help("How this server's requests ended. Many ending on \"length\" means replies are being cut off by the token limit.")
                }
                if extras.memoryPressure != nil || extras.thermalState != nil {
                    HStack(spacing: 6) {
                        if let pressure = extras.memoryPressure {
                            Badge(text: "Memory pressure: \(pressure)", color: pressure == "critical" ? Tone.red : Tone.amber, symbol: "memorychip")
                        }
                        if let thermal = extras.thermalState {
                            Badge(text: "Heat: \(thermal)", color: thermal == "critical" || thermal == "serious" ? Tone.red : Tone.amber, symbol: "thermometer.medium")
                        }
                    }
                }
            }
        }
    }

    private func cell(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.id).font(.sized(.caption)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let value = item.value {
                    FigureMark(name: item.id, figure: item.figure).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(value).font(.sized(.callout, design: .monospaced).weight(.semibold))
                    if let unit = item.unit { Text(unit).font(.sized(.caption2).monospaced()).foregroundStyle(.secondary) }
                } else {
                    FigureDash(name: item.id, figure: item.figure)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(item.help)
    }
}

/// A model's prefill helper on another machine: lime while a prompt is read with it, quieter while it waits,
/// amber when it can't help.
struct PrefillHelperLine: View {
    let helper: PrefillHelper
    var body: some View {
        let color = helper.isUp ? Tone.lime : Tone.amber
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: helper.reading ? "arrow.left.arrow.right.circle.fill" : "arrow.left.arrow.right.circle")
                    .foregroundStyle(color)
                Text(helper.line).font(.sized(.caption).weight(helper.reading ? .semibold : .regular))
                    .foregroundStyle(helper.reading ? color : .secondary).lineLimit(1).truncationMode(.middle)
            }
            if let last = helper.lastLine {
                Text(last).font(.sized(.caption2).monospacedDigit()).foregroundStyle(.secondary)
            }
            if helper.outOfMemory {
                Text("A long prompt didn't fit in the helper's graphics memory; this machine finished it.")
                    .font(.sized(.caption2)).foregroundStyle(Tone.amber)
            } else if !helper.isUp, let reason = helper.reason {
                Text(reason).font(.sized(.caption2)).foregroundStyle(Tone.amber).lineLimit(2)
            }
        }
        .help("oMLX's Prefill Accelerator: another machine runs this model's first layers for each long prompt and sends the result back. Prompts under 2,048 tokens, and prompts with images, are read here.")
    }
}

/// The chip's power in the summary bar, with the tokens each watt-hour buys while a model is writing.
struct PowerFigure: View {
    let power: PowerMeter.Reading
    let throughput: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Power").font(.sized(.caption)).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.1f", power.watts)).font(.system(size: TextLook.pt(22), weight: .semibold, design: .monospaced))
                    .contentTransition(.numericText())
                Text("W").font(.sized(.caption).monospaced()).foregroundStyle(.secondary)
                if throughput >= 0.5, power.watts > 0.5 {
                    Text(compactTokens(Int(throughput / power.watts * 3600)) + " tok/Wh")
                        .font(.sized(.caption).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize()
        .help(String(format: "What the chip draws now: CPU %.1f W, GPU %.1f W, neural engine %.1f W. The display, memory and drives are not counted.",
                     power.cpu, power.gpu, power.neuralEngine))
    }
}
