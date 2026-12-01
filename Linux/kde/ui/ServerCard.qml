import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// One server, whichever engine runs it: the figures every engine reports, then the ones only some do.
Card {
    id: card
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property var server
    property var history: []
    // The speed chart; off where there is no history to draw, as for a server another machine reports.
    property bool chart: true
    // The name of the machine whose Tokenmeter reports this server; "" for one this computer watches.
    property string machine: ""
    // That machine's address, so a Share asks the service for its server; "" for this computer's.
    property string address: ""
    property color tint: card.tones.blue
    // What only some engines measure, from `GET /monitor`; null when the service hasn't said.
    property var detail: null
    // Where the folded cards are kept; without one the card can't fold.
    property var backend: null
    // The name the card is folded under; another machine's server adds that machine, so it doesn't share a
    // name with a server of the same id here.
    property string foldKey: "server:" + (server ? server.id : "")
    readonly property bool folded: backend ? backend.isFolded(foldKey) : false
    // What the card's place in the order is saved under.
    readonly property string place: detail ? detail.place : (server ? server.id : "")
    accent: tint
    // How each figure is known, by name; empty for a server on a Tokenmeter from before grades, whose figures
    // then show without a dot.
    readonly property var figures: server && server.figures ? server.figures : ({})

    // The extra figures this engine reports, each with what it means; none for an engine that reports none.
    readonly property var insights: {
        var d = detail || server.extras || {}, items = []
        if (Format.has(d.firstToken)) items.push({ title: "First Token", value: Format.duration(d.firstToken), unit: "", figure: card.figures.firstToken,
            help: "How long a typical request waits for its first token (the median)." })
        if (Format.has(d.firstTokenSlow)) items.push({ title: "First Token, Slow", value: Format.duration(d.firstTokenSlow), unit: "",
            help: "One request in twenty waits longer than this for its first token (the 95th percentile)." })
        var e = server.extras || {}
        if (Format.has(e.interTokenLatency)) items.push({ title: "Between Tokens", value: Format.duration(e.interTokenLatency), unit: "",
            help: "The typical gap between two tokens of a reply (the median inter-token latency)." })
        if (Format.has(e.requestLatency)) items.push({ title: "Request Time", value: Format.duration(e.requestLatency), unit: "", figure: card.figures.requestLatency,
            help: "How long a typical request takes from arrival to its last token (the median)." })
        if (Format.has(d.queueWait)) items.push({ title: "Queue Wait", value: Format.duration(d.queueWait), unit: "", figure: card.figures.queueWait,
            help: "How long requests wait before the engine starts on them." })
        if (Format.has(d.averagePromptTPS)) items.push({ title: "Avg. Prompt", value: d.averagePromptTPS.toFixed(0), unit: "tok/s",
            help: "Prompt tokens read per second, over the requests finished so far." })
        if (Format.has(d.batchSize)) items.push({ title: "Batch", value: d.batchSize.toFixed(1), unit: d.batchUnit || "",
            help: "How much the engine works on in one step. Close to 1 slot means extra slots sit idle." })
        if (Format.has(d.draftAcceptance)) items.push({ title: "Draft Accepted", value: (d.draftAcceptance * 100).toFixed(0) + "%", unit: "",
            help: "Share of the drafter's tokens the main model kept." })
        if (Format.has(d.preemptions)) items.push({ title: "Preemptions", value: String(d.preemptions), unit: "",
            help: "Requests pushed aside to free KV cache. More than a few means the cache is too small for the load." })
        if (Format.has(d.peakContext)) items.push({ title: "Peak Context", value: Format.shortTokens(d.peakContext), unit: "",
            help: "The longest context the server has held at once." })
        if (Format.has(e.reactionMs)) items.push({ title: "Reaction", value: Format.duration(e.reactionMs / 1000), unit: "",
            figure: { grade: "calculated", availability: { state: "reported" }, source: "Tokenmeter's own calls to it",
                      method: "The typical (median) time of Tokenmeter's calls to this server in the last minute, less the fastest call to its machine. Tokenmeter sends nothing extra to measure it." },
            help: "How long the server takes to answer Tokenmeter's calls, less the network's round trip: high while the network is fine means the server is busy, as oMLX is while it reads a long prompt." })
        // First token time is the figure people ask about most, so where it is missing its dash says why.
        var ft = card.figures.firstToken
        if (!Format.has(d.firstToken) && ft && ft.availability && ft.availability.state !== "notApplicable")
            items.unshift({ title: "First Token", value: "—", unit: "", figure: ft, help: ft.method || "" })
        var figures = e.figures || []
        for (var i = 0; i < figures.length; i++)
            items.push({ title: figures[i].id, value: figures[i].value, unit: figures[i].unit || "", help: figures[i].help })
        return items
    }
    // "stop 92%  ·  length 6%  ·  abort 2%", most common first; "" when the engine doesn't say how requests ended.
    readonly property string finishes: {
        var source = detail || server.extras
        var reasons = source && source.finishReasons ? source.finishReasons : {}
        var names = Object.keys(reasons), total = 0
        for (var i = 0; i < names.length; i++) total += reasons[names[i]]
        if (total <= 0) return ""
        names.sort(function (a, b) { return reasons[b] !== reasons[a] ? reasons[b] - reasons[a] : (a < b ? 1 : -1) })
        return names.slice(0, 4).map(function (name) {
            var share = reasons[name] / total * 100
            return name + " " + (share > 0 && share < 1 ? "<1" : share.toFixed(0)) + "%"
        }).join("  ·  ")
    }

    ColumnLayout {
        width: parent.width
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            Label { text: server.model || "No model"; font.bold: true; font.pixelSize: Look.px(14); elide: Text.ElideMiddle; Layout.fillWidth: true }
            Rectangle {
                radius: height / 2; color: Format.statusColor(server.status, palette.window)
                implicitWidth: state.implicitWidth + 18; implicitHeight: state.implicitHeight + 6
                Label { id: state; anchors.centerIn: parent; text: Format.statusLabel(server.status); color: card.tones.onTone; font.pixelSize: Look.px(11); font.weight: Font.DemiBold }
            }
            // Every server while it answers: this computer's, and another machine's by that machine's address.
            ShareButton {
                visible: !!card.backend && !!card.server && card.server.status === "online" && (card.machine === "" || card.address !== "")
                onClicked: card.backend.share("server", card.address !== "" ? { server: card.server.id, machine: card.address }
                                                                             : { server: card.server.id })
            }
            FoldButton {
                visible: !!card.backend
                folded: card.folded
                onToggled: card.backend.toggleFold(card.foldKey)
            }
        }
        Row {
            spacing: 6
            Rectangle {
                visible: card.machine !== ""
                radius: 5; color: Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.18)
                width: from.implicitWidth + 12; height: fromLabel.implicitHeight + 4
                Row {
                    id: from
                    anchors.centerIn: parent
                    spacing: 4
                    RemoteMark { from: card.machine; implicitWidth: 10; implicitHeight: 10; anchors.verticalCenter: parent.verticalCenter; opacity: 0.8 }
                    Label { id: fromLabel; text: card.machine; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; opacity: 0.85 }
                }
            }
            Repeater {
                model: [":" + server.port, server.engine].concat(server.version ? ["v" + server.version] : [])
                Rectangle {
                    radius: 5; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.08)
                    width: badge.implicitWidth + 12; height: badge.implicitHeight + 4
                    Label { id: badge; anchors.centerIn: parent; text: modelData; font.pixelSize: Look.px(10); font.family: "monospace"; opacity: 0.8 }
                }
            }
        }


        // Everything under the header, which a folded card hides.
        ColumnLayout {
            Layout.fillWidth: true
            visible: !card.folded
            spacing: 14
            GridLayout {
                Layout.fillWidth: true
                columns: 2; columnSpacing: 20; rowSpacing: 12
                Stat { Layout.fillWidth: true; title: "Generation"; value: Format.fixed(server.generationTPS, 1); unit: "tok/s"; figure: card.figures.generationTPS || null }
                Stat { Layout.fillWidth: true; title: "Prompt"; value: Format.fixed(server.promptTPS, 1); unit: "tok/s"; figure: card.figures.promptTPS || null }
                Stat { Layout.fillWidth: true; title: "Active Req."; value: Format.has(server.activeRequests) ? String(server.activeRequests) : "—"; figure: card.figures.activeRequests || null }
                Stat { Layout.fillWidth: true; title: "Deferred Req."; value: Format.has(server.deferredRequests) ? String(server.deferredRequests) : "—"; figure: card.figures.deferredRequests || null }
                Stat { Layout.fillWidth: true; title: "Tokens Gen."; value: Format.compactTokens(server.tokensGenerated); figure: card.figures.tokensGenerated || null }
                Stat { Layout.fillWidth: true; title: "Prompt Tokens"; value: Format.compactTokens(server.promptTokens); figure: card.figures.promptTokens || null }
                Stat { Layout.fillWidth: true; title: "Uptime"; value: Format.uptime(server.startedAt) }
                Stat { Layout.fillWidth: true; title: "Requests"; value: Format.has(server.requestsServed) ? String(server.requestsServed) : "—"; figure: card.figures.requestsServed || null }
                Stat {
                    Layout.fillWidth: true; visible: Format.has(server.averageGenerationTPS)
                    title: "Avg. Generation"; value: Format.fixed(server.averageGenerationTPS, 1); unit: "tok/s"
                }
                Stat {
                    Layout.fillWidth: true; visible: card.detail !== null && Format.has(card.detail.draftYield)
                    title: "Draft Step"; value: card.detail ? Format.fixed(card.detail.draftYield, 2) : "—"
                    unit: card.detail && card.detail.drafter ? "tok/step" : ""
                }
            }

            // How much of this server Tokenmeter can see; clicking lists each figure.
            TelemetryMeter { objectName: "figure:monitor.telemetry"; Layout.fillWidth: true; rows: Format.telemetryRows(card.server, null) }

            ColumnLayout {
                Layout.fillWidth: true; visible: card.chart
                spacing: 4
                Label { text: "tok/s"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                LineChart {
                    about: "Tokens a second"
                    Layout.fillWidth: true
                    implicitHeight: 40
                    axes: false
                    series: [{ name: "", color: String(card.tint), points: card.history.map(function (sample) {
                        return { t: sample.time, v: sample.throughput[server.id] || 0 }
                    }) }]
                }
            }

            ColumnLayout {
                visible: Format.has(server.slots)
                spacing: 6
                Label { text: "Slots"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                Row {
                    spacing: 5
                    Repeater {
                        model: server.slots || 0
                        Rectangle { width: 9; height: 9; radius: 4.5; color: card.tones.violet; opacity: index < (server.activeRequests || 0) ? 1 : 0.25 }
                    }
                }
            }

            Meter {
                Layout.fillWidth: true
                visible: Format.has(server.memoryUsedGB)
                title: "Model Memory"; tint: card.tones.blue
                fraction: server.memoryBudgetGB ? server.memoryUsedGB / Math.max(server.memoryBudgetGB, 0.1) : 0
                value: Format.has(server.memoryBudgetGB) ? Format.fixed(server.memoryUsedGB, 1) + " / " + Format.fixed(server.memoryBudgetGB, 1) + " GB"
                                                         : Format.fixed(server.memoryUsedGB, 1) + " GB"
            }
            Meter {
                Layout.fillWidth: true
                visible: Format.has(server.contextUsedFraction)
                title: "KV Cache (context in use)"; tint: card.tones.indigo
                fraction: server.contextUsedFraction || 0
                value: ((server.contextUsedFraction || 0) * 100).toFixed(1) + "%" + (server.usableContext ? " of " + Format.shortTokens(server.usableContext) : "")
            }
            Label {
                Layout.fillWidth: true; elide: Text.ElideRight
                visible: Format.has(server.cacheHitRate) || Format.has(server.cachedTokens)
                font.pixelSize: Look.px(11); font.family: "monospace"; opacity: 0.8
                text: "Hit rate " + (Format.has(server.cacheHitRate) ? (server.cacheHitRate * 100).toFixed(1) + "%" : "—")
                      + "    Reused " + Format.compactTokens(server.cachedTokens)
                      + (server.contextTokens ? "    Context " + Format.shortTokens(server.contextTokens) : "")
            }
            GridLayout {
                Layout.fillWidth: true
                visible: card.insights.length > 0
                columns: 2; columnSpacing: 20; rowSpacing: 12
                Repeater {
                    model: card.insights
                    Stat {
                        Layout.fillWidth: true
                        title: modelData.title; value: modelData.value; unit: modelData.unit; figure: modelData.figure || null
                        HoverHandler { id: hover }
                        ToolTip.visible: hover.hovered; ToolTip.delay: 600; ToolTip.text: modelData.help
                    }
                }
            }
            // A prefill helper on another machine (oMLX's Prefill Accelerator): lime while a prompt is read with it.
            ColumnLayout {
                id: helperRow
                readonly property var helper: server.extras && server.extras.prefillHelper ? server.extras.prefillHelper : null
                readonly property bool up: helper !== null && (helper.reading || helper.state === "ready" || helper.state === "working")
                Layout.fillWidth: true; spacing: 2; visible: helper !== null
                Label {
                    Layout.fillWidth: true; elide: Text.ElideMiddle; font.pixelSize: Look.px(11)
                    font.bold: !!helperRow.helper && !!helperRow.helper.reading
                    color: helperRow.up ? (helperRow.helper.reading ? card.tones.lime : palette.text) : card.tones.amber
                    opacity: helperRow.up && !helperRow.helper.reading ? 0.75 : 1
                    text: helperRow.helper ? "⇄ " + Format.helperLine(helperRow.helper) : ""
                    HoverHandler { id: helperHover }
                    ToolTip.visible: helperHover.hovered; ToolTip.delay: 600
                    ToolTip.text: "oMLX's Prefill Accelerator: another machine runs this model's first layers for each long prompt and sends the result back. Prompts under 2,048 tokens, and prompts with images, are read here."
                }
                Label {
                    Layout.fillWidth: true; font.pixelSize: Look.px(10); font.family: "monospace"; opacity: Look.dim(0.6)
                    visible: text !== ""; text: helperRow.helper ? Format.helperLast(helperRow.helper) : ""
                }
                Label {
                    Layout.fillWidth: true; font.pixelSize: Look.px(10); color: card.tones.amber; wrapMode: Text.Wrap
                    visible: text !== ""
                    text: !helperRow.helper ? "" : helperRow.helper.outOfMemory ? "A long prompt didn't fit in the helper's graphics memory; this machine finished it."
                          : (!helperRow.up && helperRow.helper.reason ? helperRow.helper.reason : "")
                }
            }
            Label {
                Layout.fillWidth: true; visible: card.finishes !== ""
                font.pixelSize: Look.px(11); font.family: "monospace"; opacity: 0.8; elide: Text.ElideRight
                text: "Finished " + card.finishes
                HoverHandler { id: finishHover }
                ToolTip.visible: finishHover.hovered; ToolTip.delay: 600
                ToolTip.text: "How this server's requests ended. Many ending on \"length\" means replies are being cut off by the token limit."
            }
            Flow {
                Layout.fillWidth: true; spacing: 6
                visible: card.detail !== null && (!!card.detail.memoryPressure || !!card.detail.thermalState)
                Repeater {
                    model: card.detail ? [card.detail.memoryPressure ? { text: "Memory pressure: " + card.detail.memoryPressure, bad: card.detail.memoryPressure === "critical" } : null,
                                          card.detail.thermalState ? { text: "Heat: " + card.detail.thermalState, bad: card.detail.thermalState === "critical" || card.detail.thermalState === "serious" } : null]
                                         .filter(function (badge) { return badge !== null }) : []
                    Rectangle {
                        radius: 5; color: modelData.bad ? card.tones.red : card.tones.amber
                        width: pressure.implicitWidth + 12; height: pressure.implicitHeight + 4
                        Label { id: pressure; anchors.centerIn: parent; text: modelData.text; color: card.tones.onTone; font.pixelSize: Look.px(10) }
                    }
                }
            }
            Label {
                Layout.fillWidth: true; visible: !!server.warning
                text: server.warning || ""; color: card.tones.amber; font.pixelSize: Look.px(11); wrapMode: Text.Wrap
            }
            Label {
                Layout.fillWidth: true; visible: server.status === "failed" && !!server.failure
                text: server.failure || ""; color: card.tones.red; font.pixelSize: Look.px(11); wrapMode: Text.Wrap
            }
            Label {
                Layout.fillWidth: true; visible: !!server.processDetail
                text: server.processDetail || ""; font.pixelSize: Look.px(10); opacity: Look.dim(0.5); elide: Text.ElideRight
            }
        }
    }
}
