import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// The live monitor: totals across every server, GPU and throughput over time, a card per server, each server's
// latest requests, named requests, coding agents, other machines, then memory and today's tokens. The same
// layout as the Mac app's Monitor page.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    signal usageRequested()
    signal insightsRequested()

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    readonly property real columnWidth: Math.min(1100, width - 48)
    readonly property int tiles: Math.max(1, Math.floor((columnWidth + 14) / 314))

    // How far back the two charts go: "minutes" (the last five, every refresh), "hour" or "day" (one point a
    // minute, each the average of that minute, kept by the service across restarts).
    property string span: "minutes"
    property var longHistory: ({ samples: [], series: {} })
    function loadHistory() {
        if (span === "minutes") return
        var asked = span
        backend.readHistory(asked, function (answer) { if (page.span === asked) page.longHistory = answer })
    }
    onSpanChanged: { longHistory = { samples: [], series: {} }; gpuLines = []; loadHistory(); loadGPU() }
    Timer { interval: 60000; running: page.span !== "minutes"; repeat: true; onTriggered: page.loadHistory() }

    // Every card, this computer's servers then the other machines', each { key, keys, name, server }: `keys`
    // are the card's lines in the charts (its id for the last five minutes, its place for the hour and day).
    readonly property var cards: backend.servers.map(function (s) {
        return { key: s.id, keys: [s.id, backend.place(s)], name: s.model + "  ·  " + s.engine + " :" + s.port, server: s }
    }).concat(backend.remoteCards.map(function (c) {
        return { key: c.key, keys: [c.key], name: c.server.model + "  ·  " + c.machineName + " :" + c.server.port, server: c.server }
    }))
    // The card the summary and throughput chart follow, or "" for every card together. A card that has gone
    // reads as all of them.
    property string picked: ""
    readonly property string shown: cards.some(function (c) { return c.key === picked }) ? picked : ""
    readonly property var chosen: shown === "" ? cards : cards.filter(function (c) { return c.key === shown })
    readonly property var chartKeys: shown === "" ? null : chosen[0].keys
    // The name a connected machine reports, for an address calls went to ("studio" for "192.168.1.242").
    function machineName(host) {
        for (var i = 0; i < backend.machines.length; i++) {
            var m = backend.machines[i], address = String(m.address || "")
            var bare = address.charAt(0) === "[" ? address.slice(1, address.indexOf("]")) : (address.split(":").length === 2 ? address.split(":")[0] : address)
            if (bare.toLowerCase() === String(host).toLowerCase() && m.report && m.report.host) return m.report.host
        }
        return host
    }
    function charted(key) { return chartKeys === null || chartKeys.indexOf(key) >= 0 }
    function total(field) {
        var sum = 0
        for (var i = 0; i < chosen.length; i++) sum += chosen[i].server[field] || 0
        return sum
    }
    readonly property var chosenOnline: chosen.filter(function (c) { return Format.serving(c.server) })
    readonly property real throughput: total("generationTPS")
    // A total with how it is known: null unless every online server reported it (Format.total).
    function known(field) { return Format.total(chosen.map(function (c) { return c.server }), field) }
    readonly property var slots: {
        var busy = 0, all = 0
        for (var i = 0; i < chosenOnline.length; i++) {
            var s = chosenOnline[i].server
            if (s.slots === undefined || s.slots === null) continue
            busy += Math.min(s.slots, s.activeRequests || 0)
            all += s.slots
        }
        return { busy: busy, total: all }
    }

    // The colour of a card's line in the hour and day charts: the card's own when its server is running.
    function placeColor(key, index) {
        for (var i = 0; i < backend.servers.length; i++)
            if (backend.place(backend.servers[i]) === key) return Format.serverColor(backend.servers[i].id, backend.seenIds, palette.window)
        return Format.series(palette.window)[(index + 4) % 8]
    }
    // The GPU Load chart's lines: every machine's GPU, this one first, then this machine's memory, each of which
    // can be switched off in the legend (kept by the backend); see `GET /gpu`.
    property var gpuLines: []
    function loadGPU() {
        var asked = span
        backend.get("/gpu?span=" + asked, function (answer) { if (page.span === asked) page.gpuLines = answer.lines || [] })
    }
    Timer {
        interval: page.span === "minutes" ? page.backend.interval : 30000
        running: page.backend.running; repeat: true; triggeredOnStart: true
        onTriggered: page.loadGPU()
    }
    // This machine violet, as the Machine Room draws a model answering, and memory pink; the others in turn.
    readonly property var machineColors: [page.tones.blue, page.tones.sky, page.tones.rose, page.tones.lilac, page.tones.slate, page.tones.indigo]
    readonly property var gpuSeries: {
        var others = 0
        return gpuLines.map(function (line) {
            var color = line.memory ? page.tones.pink : line.local ? page.tones.violet : page.machineColors[others++ % page.machineColors.length]
            var note = line.memory || line.local ? "" : !line.online ? "not answering" : line.points.length === 0 ? "no GPU reading" : ""
            return {
                id: line.id, name: line.name, note: note, color: color, shown: page.backend.gpuLineShown(line.id),
                points: line.points.map(function (p) { return { t: p.t, v: p.v } })
            }
        })
    }
    readonly property var speedSeries: {
        if (span === "minutes") return backend.seenIds.filter(page.charted).map(function (id) {
            var card = page.cards.find(function (c) { return c.key === id })
            return {
                name: card ? card.server.model : id,
                color: Format.serverColor(id, backend.seenIds, palette.window),
                points: backend.history.filter(function (s) { return id in s.throughput })
                    .map(function (s) { return { t: s.time, v: s.throughput[id] } })
            }
        })
        var samples = longHistory.samples || [], names = longHistory.series || {}, keys = {}
        for (var i = 0; i < samples.length; i++) for (var key in samples[i].throughput) keys[key] = true
        return Object.keys(keys).filter(page.charted).sort().map(function (key, index) {
            return {
                name: names[key] ? names[key].model : key,
                color: page.placeColor(key, index),
                points: samples.filter(function (s) { return key in s.throughput }).map(function (s) { return { t: s.time, v: s.throughput[key] } })
            }
        })
    }

    // The card being dragged to a new place, by its place key; "" when none is.
    property string dragging: ""
    // Whether a server reports anything for an Engine Details card.
    // The cards' keys, which change only when a card comes or goes, so the cards are kept across refreshes.
    property StableKeys localKeys: StableKeys { values: page.backend.orderedServers.map(function (s) { return s.id }) }
    property StableKeys remoteKeys: StableKeys { values: page.backend.remoteCards.map(function (c) { return c.key }) }
    property StableKeys localDetailKeys: StableKeys {
        values: page.backend.orderedServers.filter(page.hasDetails).map(function (s) { return s.id })
    }
    property StableKeys remoteDetailKeys: StableKeys {
        values: page.backend.remoteCards.filter(function (c) { return page.hasDetails(c.server) }).map(function (c) { return c.key })
    }
    property StableKeys machineKeys: StableKeys { values: page.backend.machines.map(function (m) { return m.address }) }

    function hasDetails(s) {
        var e = s.extras || {}
        return !!e.speculation || !!e.cache || !!e.toolParsing || (e.decodeBreakdown || []).length > 0 || (s.requests || []).length > 0
    }
    function wait(ms) { return Format.has(ms) ? (ms >= 1000 ? (ms / 1000).toFixed(1) + "s" : ms.toFixed(0) + "ms") : "—" }
    function cache(prompt, cached) { return prompt > 0 ? (cached / prompt * 100).toFixed(0) + "%" : "—" }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            spacing: 2
            Label { text: "Tokenmeter"; font.pixelSize: 26; font.bold: true }
            Label {
                opacity: 0.6
                text: (backend.hostName ? backend.hostName + "  ·  " : "")
                      + (page.cards.length === 1 ? "1 server" : page.cards.length + " servers")
                      + "  ·  auto-refresh " + Math.round(backend.interval / 1000) + "s"
            }
        }

        Card {
            Layout.fillWidth: true
            visible: !backend.connected
            accent: page.tones.amber
            Label {
                width: parent.width; wrapMode: Text.Wrap
                text: (backend.error || "Connecting to the Tokenmeter service…") + " Start it with `tokenmeter serve`, or enable it at login with `systemctl --user enable --now tokenmeter`."
            }
        }

        // What Insights noticed, in one line, while anything needs attention.
        Card {
            Layout.fillWidth: true
            visible: backend.connected && !!(backend.insights || {}).headline
            accent: page.tones.amber
            padding: 14
            RowLayout {
                width: parent.width
                spacing: 12
                Label { text: (backend.insights || {}).headline || ""; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideRight }
                Button { text: "Open Insights"; flat: true; onClicked: page.insightsRequested() }
            }
        }

        Card {
            Layout.fillWidth: true
            padding: 22
            Flow {
                width: parent.width
                spacing: 28
                Stat { title: "Servers Online"; valueSize: 22; value: page.chosenOnline.length + "/" + page.chosen.length; tint: page.chosenOnline.length > 0 ? page.tones.green : palette.text }
                // Each total is a dash, never a zero, unless every online server reported its part.
                Stat {
                    readonly property var sum: page.known("generationTPS")
                    title: "Total Throughput"; valueSize: 22; value: Format.fixed(sum.value, 1); unit: "tok/s"; figure: sum.figure
                }
                Stat {
                    readonly property var sum: page.known("tokensGenerated")
                    title: "Tokens Generated"; valueSize: 22; value: Format.compactTokens(sum.value); figure: sum.figure
                }
                Stat {
                    readonly property var sum: page.known("promptTokens")
                    title: "Prompt Tokens"; valueSize: 22; value: Format.compactTokens(sum.value); figure: sum.figure
                }
                Stat {
                    readonly property var sum: page.known("activeRequests")
                    title: "Active Requests"; valueSize: 22; value: Format.has(sum.value) ? String(sum.value) : "—"; figure: sum.figure
                }
                Stat {
                    readonly property var sum: page.known("deferredRequests")
                    title: "Deferred Requests"; valueSize: 22; value: Format.has(sum.value) ? String(sum.value) : "—"; figure: sum.figure
                }
                Meter {
                    width: 150
                    property var slots: page.slots
                    title: slots.total > 0 ? "Slots (" + slots.busy + "/" + slots.total + ")" : "Slots (automatic)"
                    fraction: slots.total > 0 ? slots.busy / slots.total : 0
                    tint: page.tones.violet
                }
                Meter {
                    width: 210
                    title: "GPU"; fraction: (backend.system.gpuPercent || 0) / 100; tint: page.tones.violet
                    value: (Format.has(backend.system.gpuPercent) ? backend.system.gpuPercent.toFixed(0) + "%" : "—")
                           + (Format.has(backend.system.gpuMemoryGB) ? " / " + backend.system.gpuMemoryGB.toFixed(1) + " GB" : "")
                }
                Stat {
                    id: power
                    // Only where the machine says what it draws (see the README's power section).
                    visible: Format.has(backend.system.powerWatts)
                    readonly property real watts: backend.system.powerWatts || 0
                    title: "Power"; valueSize: 22
                    value: watts.toFixed(1)
                    unit: "W" + (backend.totalThroughput >= 0.5 && watts > 0.5 ? "  " + Format.compactTokens(backend.totalThroughput / watts * 3600) + " tok/Wh" : "")
                    HoverHandler { id: powerHover }
                    ToolTip.visible: powerHover.hovered
                    ToolTip.text: "What the processor and graphics cards draw now: CPU " + (backend.system.cpuWatts || 0).toFixed(1)
                                  + " W, GPU " + (backend.system.gpuWatts || 0).toFixed(1) + " W. The display, memory and drives are not counted."
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 0
            Repeater {
                model: [{ id: "minutes", title: "5 Minutes" }, { id: "hour", title: "1 Hour" }, { id: "day", title: "24 Hours" }]
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.span === modelData.id
                    onClicked: page.span = modelData.id
                }
            }
            Item { Layout.fillWidth: true }
            ComboBox {
                // Every card together, or one server: the summary and the throughput chart follow it.
                readonly property var choices: [{ key: "", name: "All Servers" }].concat(page.cards.map(function (c) { return { key: c.key, name: c.name } }))
                visible: page.cards.length > 0
                model: choices
                textRole: "name"
                implicitWidth: 300
                currentIndex: Math.max(0, choices.findIndex(function (choice) { return choice.key === page.shown }))
                onActivated: function (index) { page.picked = choices[index].key }
                ToolTip.visible: hovered && !popup.visible
                ToolTip.delay: 600
                ToolTip.text: "All Servers adds up every card, this computer's and the other machines'; pick one to follow only that server."
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: page.columnWidth > 700 ? 2 : 1
            columnSpacing: 14; rowSpacing: 14
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                Column {
                    width: parent.width; spacing: 12
                    Label { text: "GPU Load Over Time"; font.bold: true }
                    LineChart {
                        width: parent.width
                        maximum: 100; suffix: "%"
                        placeholder: page.gpuSeries.length > 0 && page.gpuSeries.every(function (s) { return !s.shown }) ? "Every line is switched off"
                                     : page.span === "minutes" ? "Collecting…" : "One point a minute: collecting…"
                        series: page.gpuSeries
                        coarse: page.span !== "minutes"
                        checkable: true
                        onToggled: function (id, shown) { page.backend.setGPULineShown(id, shown) }
                    }
                }
            }
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                Column {
                    width: parent.width; spacing: 12
                    Label { text: "Throughput Over Time (tok/s)"; font.bold: true }
                    LineChart {
                        width: parent.width
                        placeholder: page.span === "minutes" ? "No server online" : "One point a minute: collecting…"
                        series: page.speedSeries
                        coarse: page.span !== "minutes"
                    }
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: backend.connected && backend.servers.length + backend.remoteCards.length === 0
            Column {
                width: parent.width; spacing: 6; topPadding: 20; bottomPadding: 20
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: "No Server Running"; font.pixelSize: 18; font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: 0.6
                    text: "Start one with `llama-server`, `vllm serve`, `sglang serve`, `trtllm-serve`, `ollama serve`, `lemonade-server serve`, `ninfer-serve`, `basalt serve`, `strata serve` or LM Studio. Servers on this computer show here on their usual ports, however they were started; add servers on other ports or machines under Engines."
                }
            }
        }

        Item {
            Layout.fillWidth: true
            implicitHeight: grid.implicitHeight
            visible: backend.servers.length + backend.remoteCards.length > 0
            GridLayout {
                id: grid
                width: parent.width
                columns: page.tiles
                columnSpacing: 14; rowSpacing: 14
                Repeater {
                    model: page.localKeys.keys
                    ServerCard {
                        Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                        server: backend.serverWithId(modelData)
                        backend: page.backend
                        detail: backend.detail(modelData)
                        history: backend.history
                        tint: Format.serverColor(modelData, backend.seenIds, palette.window)
                        opacity: page.dragging !== "" && page.dragging === place ? 0.55 : 1
                    }
                }
                // The servers of the other machines added in Settings, after this computer's, each with the
                // name of the machine that reports it. They keep that machine's order.
                Repeater {
                    model: page.remoteKeys.keys
                    ServerCard {
                        readonly property var entry: backend.remoteCard(modelData)
                        Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                        server: entry.server
                        machine: entry.machineName
                        backend: page.backend
                        foldKey: "server:" + modelData
                        chart: false
                        tint: page.tones.blue
                    }
                }
            }
            // Dragging a card over another puts it there, and the order is saved. One area over the whole grid,
            // since the cards themselves are made again each time the order changes.
            MouseArea {
                anchors.fill: grid
                enabled: backend.servers.length > 1
                preventStealing: true
                cursorShape: page.dragging !== "" ? Qt.ClosedHandCursor : Qt.ArrowCursor
                function cardAt(x, y) {
                    var item = grid.childAt(x, y)
                    return item && item.place ? item.place : ""
                }
                // Whether the point is on something in a card that is clicked rather than dragged (the fold
                // button, the Telemetry meter): those items say so with `clickInCard`, and get the press.
                function onClickable(x, y) {
                    var item = grid, px = x, py = y
                    while (item) {
                        var child = item.childAt(px, py)
                        if (!child) return false
                        if (child.clickInCard === true) return true
                        var p = child.mapFromItem(item, px, py)
                        item = child; px = p.x; py = p.y
                    }
                    return false
                }
                onPressed: function (mouse) {
                    if (onClickable(mouse.x, mouse.y)) { mouse.accepted = false; return }
                    page.dragging = cardAt(mouse.x, mouse.y)
                }
                onPositionChanged: function (mouse) {
                    if (page.dragging === "") return
                    var over = cardAt(mouse.x, mouse.y)
                    if (over !== "" && over !== page.dragging) backend.moveCard(page.dragging, over)
                }
                onReleased: page.dragging = ""
                onCanceled: page.dragging = ""
            }
        }
        Label {
            visible: backend.servers.length > 1
            text: "Drag a card to reorder the servers."; font.pixelSize: 11; opacity: 0.5
        }

        Repeater {
            // What an engine says beyond its card: speculative decoding, the latest requests and their trends,
            // the context window, where decoding time went, the cache, tool calls. In the cards' order.
            model: page.localDetailKeys.keys
            EngineDetails { Layout.fillWidth: true; server: backend.serverWithId(modelData); backend: page.backend }
        }

        Repeater {
            // The same for the other machines' servers, after this computer's.
            model: page.remoteDetailKeys.keys
            EngineDetails {
                readonly property var entry: backend.remoteCard(modelData)
                Layout.fillWidth: true
                server: entry.server
                machine: entry.machineName
                backend: page.backend
                foldKey: "details:" + modelData
            }
        }

        Card {
            id: named
            Layout.fillWidth: true
            readonly property var rows: backend.details.named || []
            visible: rows.length > 0
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    Label { text: "Named Requests"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Label { text: "Requests that came through the proxy or were reported by an agent"; font.pixelSize: 11; opacity: 0.6 }
                }
                Table {
                    width: parent.width
                    columns: [
                        { title: "Time", weight: 1.1 }, { title: "Client", weight: 1.6 }, { title: "Model", weight: 3 },
                        { title: "Prompt", weight: 1, right: true }, { title: "Cache", weight: 0.8, right: true }, { title: "First", weight: 0.9, right: true },
                        { title: "Out", weight: 0.9, right: true }, { title: "Tok/s", weight: 0.9, right: true, bold: true }
                    ]
                    rows: named.rows.map(function (r) {
                        return [Format.clock(r.time), r.client, r.model || "—", r.prompt > 0 ? Format.grouped(r.prompt) : "—", page.cache(r.prompt, r.cached),
                                page.wait(r.firstMs), r.output > 0 ? Format.grouped(r.output) : "—", Format.has(r.speed) ? r.speed.toFixed(1) : "—"]
                    })
                }
            }
        }

        Card {
            id: agents
            Layout.fillWidth: true
            // What coding agents reported about the servers watched here (Settings has how to set one up).
            readonly property var waiting: backend.agents.waiting || []
            readonly property var replies: backend.agents.replies || []
            visible: waiting.length > 0 || replies.length > 0
            function caller(report) { return report.project ? report.agent + " in " + report.project : report.agent }
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    Label { text: "Coding Agents"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Label { text: "Requests as the agents that sent them saw them"; font.pixelSize: 11; opacity: 0.6 }
                }
                Repeater {
                    model: agents.waiting
                    Row {
                        spacing: 8
                        BusyIndicator { running: true; width: 16; height: 16; padding: 0; anchors.verticalCenter: parent.verticalCenter }
                        Label { text: agents.caller(modelData) + " is waiting on " + modelData.model + " at " + modelData.place }
                    }
                }
                Table {
                    width: parent.width
                    visible: agents.replies.length > 0
                    columns: [
                        { title: "Time", weight: 1.1 }, { title: "Agent", weight: 1.4 }, { title: "Project", weight: 1.4 },
                        { title: "Model", weight: 2.6 }, { title: "Server", weight: 1 }, { title: "First", weight: 1, right: true },
                        { title: "Tok/s", weight: 1, right: true, bold: true }, { title: "Finish", weight: 1 }
                    ]
                    rows: agents.replies.map(function (r) {
                        return [Format.clock(r.time), r.agent, r.project || "—", r.model, r.place,
                                Format.has(r.firstTokenMs) ? (r.firstTokenMs >= 1000 ? (r.firstTokenMs / 1000).toFixed(1) + "s" : r.firstTokenMs.toFixed(0) + "ms") : "—",
                                Format.has(r.tokensPerSecond) ? r.tokensPerSecond.toFixed(1) : "—",
                                r.error ? { text: "error", color: page.tones.red } : (r.finish || "—")]
                    })
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true; Layout.topMargin: 10
            visible: backend.machines.length > 0
            Label { text: "Other Machines"; font.pixelSize: 16; font.bold: true }
            Item { Layout.fillWidth: true }
            Label { text: "Read from each machine's Tokenmeter status endpoint"; font.pixelSize: 11; opacity: 0.6 }
        }
        GridLayout {
            Layout.fillWidth: true
            visible: backend.machines.length > 0
            columns: page.tiles
            columnSpacing: 14; rowSpacing: 14
            Repeater {
                model: page.machineKeys.keys
                MachineCard { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; machine: backend.machineAt(modelData) }
            }
        }

        Label { text: "System"; font.pixelSize: 16; font.bold: true; Layout.topMargin: 10 }
        GridLayout {
            Layout.fillWidth: true
            columns: page.columnWidth > 1000 ? 3 : page.columnWidth > 700 ? 2 : 1
            columnSpacing: 14; rowSpacing: 14
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    id: memory
                    width: parent.width; spacing: 8
                    property real total: backend.system.memoryTotalGB || 0
                    property real free: backend.system.memoryAvailableGB || 0
                    property int pressure: backend.system.memoryPressure || 0
                    property color tone: pressure >= 4 ? page.tones.red : pressure >= 2 ? page.tones.amber : page.tones.green
                    RowLayout {
                        width: parent.width
                        Label { text: "Memory"; font.bold: true; Layout.fillWidth: true }
                        Label { text: memory.pressure >= 4 ? "Critical" : memory.pressure >= 2 ? "Elevated" : "Normal"; color: memory.tone; font.pixelSize: 11; font.weight: Font.Medium }
                    }
                    Meter { width: parent.width; title: ""; fraction: memory.total > 0 ? (memory.total - memory.free) / memory.total : 0; tint: memory.pressure >= 2 ? memory.tone : page.tones.pink }
                    Row {
                        spacing: 6
                        Label { id: freeLabel; text: memory.free.toFixed(0) + " GB"; font.pixelSize: 26; font.weight: Font.DemiBold }
                        Label { text: "available of " + memory.total.toFixed(0) + " GB"; opacity: 0.6; anchors.baseline: freeLabel.baseline }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                        text: (backend.system.swapUsedGB || 0) > 0.05 ? backend.system.swapUsedGB.toFixed(1) + " GB of swap in use. Swapping slows inference sharply." : "No swap in use."
                    }
                }
            }
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 10
                    Label { text: "Today"; font.bold: true }
                    Row {
                        spacing: 6
                        Label { id: todayTokens; text: Format.compactTokens(backend.todayTokens); font.pixelSize: 28; font.bold: true }
                        Label { text: "tokens"; opacity: 0.6; anchors.baseline: todayTokens.baseline }
                    }
                    Label { text: (backend.today.requests || 0) + " requests" + (Format.has(backend.today.streak) ? "  ·  " + backend.today.streak + "-day streak" : ""); font.pixelSize: 11; opacity: 0.6 }
                    Label {
                        text: "<a href='usage'>View Usage</a>"; linkColor: palette.highlight
                        onLinkActivated: page.usageRequested()
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                    }
                }
            }
            // This machine's network cards and the round trip to each machine called lately, all from traffic
            // already flowing: Tokenmeter sends nothing only to measure the network.
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    id: network
                    width: parent.width; spacing: 6
                    readonly property var cards: (backend.system.network || []).slice(0, 3)
                    readonly property var links: (backend.system.links || []).slice(0, 4)
                    readonly property var helper: (backend.system.helperTraffic || []).slice(0, 3)
                    Label { text: "Network"; font.bold: true }
                    Label { visible: network.cards.length === 0; text: "Reading the network cards…"; font.pixelSize: 11; opacity: 0.6 }
                    Repeater {
                        model: network.cards
                        RowLayout {
                            width: network.width; spacing: 6
                            Label { text: modelData.name; font.pixelSize: 11; font.weight: Font.Medium }
                            Label { text: Format.cardLink(modelData); font.pixelSize: 10; opacity: 0.6 }
                            Item { Layout.fillWidth: true }
                            Label { text: "↓ " + Format.rate(modelData.receivedPerSecond) + "  ↑ " + Format.rate(modelData.sentPerSecond); font.pixelSize: 11; font.family: "monospace" }
                        }
                    }
                    Rectangle { visible: network.links.length > 0; width: network.width; height: 1; color: palette.mid; opacity: 0.5 }
                    Repeater {
                        model: network.links
                        RowLayout {
                            width: network.width; spacing: 6
                            Rectangle { width: 6; height: 6; radius: 3; color: page.tones.blue }
                            Label { text: page.machineName(modelData.host); font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
                            Label { text: Format.millis(modelData.roundTripMs) + "  ·  jitter " + Format.millis(modelData.jitterMs); font.pixelSize: 11; font.family: "monospace"; opacity: 0.7 }
                            HoverHandler { id: linkHover }
                            ToolTip.visible: linkHover.hovered; ToolTip.delay: 600
                            ToolTip.text: "The fastest of the calls Tokenmeter already made to that machine in the last minute; jitter is how much slower the slower ones ran. Nothing is sent only to measure."
                        }
                    }
                    Rectangle { visible: network.helper.length > 0; width: network.width; height: 1; color: palette.mid; opacity: 0.5 }
                    Repeater {
                        model: network.helper
                        RowLayout {
                            width: network.width; spacing: 6
                            Rectangle { width: 6; height: 6; radius: 3; color: page.tones.lime }
                            Label { text: "Prefill helper → " + page.machineName(modelData.peer); font.pixelSize: 11; elide: Text.ElideRight; Layout.fillWidth: true }
                            Label { text: "↑ " + Format.rate(modelData.sentPerSecond); font.pixelSize: 11; font.family: "monospace" }
                            HoverHandler { id: helperHover }
                            ToolTip.visible: helperHover.hovered; ToolTip.delay: 600
                            ToolTip.text: "What the oMLX prefill helper on this machine sends to the Mac it helps, from the byte counts the kernel keeps for its open connections (ports 8851 and 8852). Nothing is sent only to measure."
                        }
                    }
                }
            }
        }
    }
}
