import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The live monitor: totals across every server, GPU and throughput over time, a card per server, each server's
// latest requests, named requests, what agents are running now, then the machines, this one first. The same
// layout as the Mac app's Monitor page.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    // Whether this is the page showing; its charts aren't read for while it isn't.
    property bool active: true
    signal usageRequested()
    signal insightsRequested()
    // A row of Agents Live: its task's trace on the Sessions page.
    signal taskRequested(var link)

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    readonly property real columnWidth: Math.min(1100, width - 48)
    readonly property int tiles: Math.max(1, Math.floor((columnWidth + 14) / 314))

    // How far back the two charts go: "minutes" (the last five, every refresh), "hour" or "day" (one point a
    // minute, each the average of that minute, kept by the service across restarts).
    // The one picked last is kept across launches (Backend.ranges; not shared with the history pages).
    property string span: backend ? backend.rangeFor("monitor", ["minutes", "hour", "day"], "minutes", true) : "minutes"
    property var longHistory: ({ samples: [], series: {} })
    function loadHistory() {
        if (span === "minutes") return
        var asked = span
        backend.readHistory(asked, function (answer) { if (page.span === asked) page.longHistory = answer })
    }
    // Back on the page with the hour or the day showing: read anew rather than wait for the minute's turn.
    onActiveChanged: if (active && span !== "minutes") loadHistory()
    onSpanChanged: { longHistory = { samples: [], series: {} }; gpuLines = []; loadHistory(); loadGPU() }
    Timer { interval: 60000; running: page.span !== "minutes" && page.active && page.backend.running; repeat: true; onTriggered: page.loadHistory() }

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
    // A total with how it is known: the sum over the online servers that reported it (Format.total).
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
    // The GPU Load chart's lines: every machine's GPU, this one first, each of which
    // can be switched off in the legend (kept by the backend); see `GET /gpu`.
    property var gpuLines: []
    function loadGPU() {
        var asked = span
        backend.get("/gpu?span=" + asked, function (answer) { if (page.span === asked) page.gpuLines = answer.lines || [] })
    }
    // The last minutes come with the feed while the page shows; the longer spans, and a service without the feed,
    // are read on a timer.
    readonly property bool gpuFed: page.active && page.backend.feeding && page.span === "minutes"
    onGpuFedChanged: {
        if (gpuFed) page.backend.watch("gpu", "/gpu?span=minutes", function (answer) { if (page.span === "minutes") page.gpuLines = answer.lines || [] })
        else page.backend.unwatch("gpu")
    }
    Component.onCompleted: {
        if (gpuFed) gpuFedChanged()
        riverWatch()
        if (riverShown && !riverFed) loadRiver()
    }
    Timer {
        interval: page.span === "minutes" ? page.backend.interval : 30000
        running: page.active && page.backend.running && !page.gpuFed; repeat: true; triggeredOnStart: true
        onTriggered: page.loadGPU()
    }
    // The Token river: the throughput card as stacked bands (written above, read below) rather than lines, by
    // server, machine, model or agent; kept across launches. Lines stay the default.
    property var riverKept: backend.keptSettings("Monitor", "river")
    readonly property bool riverShown: String(riverKept.river).split(":")[0] === "river"
    readonly property string riverBy: {
        var by = String(riverKept.river).split(":")[1] || "server"
        return ["server", "machine", "model", "agent"].indexOf(by) >= 0 ? by : "server"
    }
    function keepRiver(shown, by) { riverKept.river = (shown ? "river" : "lines") + ":" + by }
    property var river: null
    readonly property string riverPath: "/river?span=" + span + "&by=" + riverBy + (chartKeys === null ? "" : "&only=" + encodeURIComponent(chartKeys.join(",")))
    function loadRiver() {
        var asked = riverPath
        backend.get(asked, function (answer) { if (page.riverPath === asked) page.river = answer })
    }
    // The last minutes come with the feed, which only hands over an answer that changed; the hour and day are read
    // once a minute.
    readonly property bool riverFed: page.active && page.riverShown && page.backend.feeding && page.span === "minutes"
    onRiverFedChanged: riverWatch()
    onRiverPathChanged: { river = null; riverWatch(); if (riverShown && !riverFed) loadRiver() }
    onRiverShownChanged: if (riverShown && !riverFed) loadRiver()
    function riverWatch() {
        if (riverFed) page.backend.watch("river", riverPath, function (answer) { page.river = answer })
        else page.backend.unwatch("river")
    }
    Timer {
        interval: page.span === "minutes" ? page.backend.interval : 60000
        running: page.active && page.riverShown && page.backend.running && !page.riverFed; repeat: true
        onTriggered: page.loadRiver()
    }
    function riverColor(band, index) {
        if (band.key === "Not named" || band.key === "Other") return page.tones.slate
        if (page.riverBy === "server") return page.placeColor(band.place || band.key, index)
        return Format.series(palette.window)[index % 7]
    }

    // This machine violet, as the Machine Room draws a model answering; the others in turn.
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
            Label { text: "Tokenmeter"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                opacity: Look.dim(0.6)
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
            objectName: "figure:monitor.headline"
            accent: page.tones.amber
            padding: 14
            RowLayout {
                width: parent.width
                spacing: 12
                Label { text: (backend.insights || {}).headline || ""; font.pixelSize: Look.px(12); Layout.fillWidth: true; elide: Text.ElideRight }
                Button { text: "Open Insights"; flat: true; onClicked: page.insightsRequested() }
            }
        }

        Card {
            Layout.fillWidth: true
            padding: 22
            Flow {
                width: parent.width
                spacing: 28
                Stat { objectName: "figure:monitor.serversOnline"; title: "Servers Online"; valueSize: 22; value: page.chosenOnline.length + "/" + page.chosen.length; tint: page.chosenOnline.length > 0 ? page.tones.green : palette.text }
                // Each total adds up the online servers that reported their part, naming any left out; a dash, never a zero, when none did.
                Stat {
                    readonly property var sum: page.known("generationTPS")
                    title: "Total Throughput"; valueSize: 22; value: Format.fixed(sum.value, 1); unit: "tok/s"; figure: sum.figure
                    objectName: "figure:monitor.throughput"
                }
                Stat {
                    readonly property var sum: page.known("tokensGenerated")
                    title: "Tokens Generated"; valueSize: 22; value: Format.compactTokens(sum.value); figure: sum.figure
                    objectName: "figure:monitor.generated"
                }
                Stat {
                    readonly property var sum: page.known("promptTokens")
                    title: "Prompt Tokens"; valueSize: 22; value: Format.compactTokens(sum.value); figure: sum.figure
                    objectName: "figure:monitor.prompt"
                }
                Stat {
                    readonly property var sum: page.known("activeRequests")
                    title: "Active Requests"; valueSize: 22; value: Format.has(sum.value) ? String(sum.value) : "—"; figure: sum.figure
                    objectName: "figure:monitor.active"
                }
                Stat {
                    readonly property var sum: page.known("deferredRequests")
                    title: "Deferred Requests"; valueSize: 22; value: Format.has(sum.value) ? String(sum.value) : "—"; figure: sum.figure
                    objectName: "figure:monitor.deferred"
                }
                Meter {
                    width: 150
                    property var slots: page.slots
                    title: slots.total > 0 ? "Slots (" + slots.busy + "/" + slots.total + ")" : "Slots (automatic)"
                    objectName: "figure:monitor.slots"
                    fraction: slots.total > 0 ? slots.busy / slots.total : 0
                    tint: page.tones.violet
                }
                Meter {
                    width: 210
                    title: "GPU"; fraction: (backend.system.gpuPercent || 0) / 100; tint: page.tones.violet
                    objectName: "figure:monitor.gpu"
                    value: (Format.has(backend.system.gpuPercent) ? backend.system.gpuPercent.toFixed(0) + "%" : "—")
                           + (Format.has(backend.system.gpuMemoryGB) ? " / " + backend.system.gpuMemoryGB.toFixed(1) + " GB" : "")
                }
                Stat {
                    id: power
                    // Only where the machine says what it draws (see the README's power section).
                    visible: Format.has(backend.system.powerWatts)
                    readonly property real watts: backend.system.powerWatts || 0
                    title: "Power"; valueSize: 22
                    objectName: "figure:monitor.power"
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
                    onClicked: { page.span = modelData.id; page.backend.setRange("monitor", modelData.id, true) }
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
                objectName: "figure:monitor.gpuChart"
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 12
                    Label { text: "GPU Load Over Time"; font.bold: true }
                    LineChart {
                        about: "GPU load over time"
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
                objectName: "figure:monitor.speedChart"
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 12
                    Flow {
                        width: parent.width; spacing: 8
                        Label { text: "Throughput Over Time (tok/s)"; font.bold: true; topPadding: 7 }
                        Item { width: 4; height: 1 }
                        Row {
                            Repeater {
                                model: [{ id: false, title: "Lines" }, { id: true, title: "River" }]
                                Button {
                                    text: modelData.title; flat: false; checkable: true; autoExclusive: true
                                    checked: page.riverShown === modelData.id
                                    onClicked: page.keepRiver(modelData.id, page.riverBy)
                                    ToolTip.visible: hovered; ToolTip.delay: 600
                                    ToolTip.text: modelData.id ? "Stacked bands: tokens written a second above the line, read below it (cached hatched), with surges marked"
                                                               : "A line per server for the tokens it writes a second"
                                }
                            }
                        }
                        Row {
                            visible: page.riverShown
                            Repeater {
                                model: [{ id: "server", title: "Server" }, { id: "machine", title: "Machine" }, { id: "model", title: "Model" }, { id: "agent", title: "Agent" }]
                                Button {
                                    text: modelData.title; checkable: true; autoExclusive: true
                                    checked: page.riverBy === modelData.id
                                    onClicked: page.keepRiver(true, modelData.id)
                                    ToolTip.visible: hovered && modelData.id === "agent"; ToolTip.delay: 600
                                    ToolTip.text: "Agents are named from requests that came through the Engine Proxy or an agent report; the rest is Not named."
                                }
                            }
                        }
                    }
                    LineChart {
                        about: "Throughput over time, in tokens a second"
                        visible: !page.riverShown
                        width: parent.width
                        placeholder: page.span === "minutes" ? "No server online" : "One point a minute: collecting…"
                        series: page.riverShown ? [] : page.speedSeries
                        coarse: page.span !== "minutes"
                    }
                    RiverChart {
                        visible: page.riverShown
                        width: parent.width
                        height: implicitHeight
                        river: page.riverShown ? page.river : null
                        colorOf: page.riverColor
                        coarse: page.span !== "minutes"
                        placeholder: page.river === null ? "Collecting…" : page.span === "minutes" ? "Nothing flowing in the last five minutes" : "Nothing flowed in this span"
                    }
                    Label {
                        visible: page.riverShown && page.river !== null && page.river.surges && page.river.surges.length > 0
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: "Surge: the flow rose to 3× or more its usual level (the median of the 10 minutes before, at least 20 tok/s)."
                    }
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: backend.connected && backend.servers.length + backend.remoteCards.length === 0
            EmptyState {
                width: parent.width
                backend: page.backend; name: "monitor"
                fallbackTitle: "No Server Running"
                fallbackText: "Start one with `llama-server`, `vllm serve`, `sglang serve`, `trtllm-serve`, `ollama serve`, `lemonade-server serve`, `litellm`, `ninfer-serve`, `basalt serve`, `strata serve` or LM Studio. Servers on this computer show here on their usual ports, however they were started; add servers on other ports or machines under Engines."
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
                        objectName: "figure:monitor.servers:" + (server ? server.model : "")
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
                        address: entry.address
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
            text: "Drag a card to reorder the servers."; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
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
            objectName: "figure:monitor.requests"
            Layout.fillWidth: true
            readonly property var rows: backend.details.named || []
            visible: rows.length > 0
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    Label { text: "Named Requests"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Label { text: "Requests that came through the Engine Proxy or were reported by an agent, on every machine"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                }
                Table {
                    width: parent.width
                    columns: [
                        { title: "Time", weight: 1.1 }, { title: "Client", weight: 1.6 }, { title: "Machine", weight: 1.4 }, { title: "Model", weight: 2.6 },
                        { title: "Prompt", weight: 1, right: true }, { title: "Cache", weight: 0.8, right: true }, { title: "First", weight: 0.9, right: true },
                        { title: "Out", weight: 0.9, right: true }, { title: "Tok/s", weight: 0.9, right: true, bold: true }
                    ]
                    rows: named.rows.map(function (r) {
                        return [Format.clock(r.time), r.client, r.machine || "—", r.model || "—", r.prompt > 0 ? Format.grouped(r.prompt) : "—", page.cache(r.prompt, r.cached),
                                page.wait(r.firstMs), r.output > 0 ? Format.grouped(r.output) : "—", Format.has(r.speed) ? r.speed.toFixed(1) : "—"]
                    })
                }
            }
        }

        AgentsLive {
            objectName: "figure:monitor.live"
            Layout.fillWidth: true
            backend: page.backend
            onTaskRequested: function (link) { page.taskRequested(link) }
        }

        RowLayout {
            Layout.fillWidth: true; Layout.topMargin: 10
            Label { text: "Machines"; font.pixelSize: Look.px(16); font.bold: true }
            Item { Layout.fillWidth: true }
            Label {
                visible: backend.machines.length > 0
                text: "Others read from each machine's Tokenmeter status endpoint"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
            }
        }
        // This machine first, then every machine added under Other Machines, each with its network inside it.
        GridLayout {
            Layout.fillWidth: true
            columns: page.tiles
            columnSpacing: 14; rowSpacing: 14
            MachineCard {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                here: true
                objectName: "figure:monitor.machines"
                machine: ({ address: "this machine", online: backend.connected || backend.snapshot !== null, report: backend.snapshot })
                nameOf: page.machineName
                onUsageRequested: page.usageRequested()
                onShareRequested: backend.share("machine", {})
            }
            Repeater {
                model: page.machineKeys.keys
                MachineCard {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; machine: backend.machineAt(modelData); nameOf: page.machineName
                    onShareRequested: backend.share("machine", { machine: machine.address })
                }
            }
            Repeater {
                // With only this machine, an empty place beside it so its card isn't the page's whole width.
                model: backend.machines.length === 0 ? Math.max(0, Math.min(2, page.tiles) - 1) : 0
                Item { Layout.fillWidth: true; Layout.preferredWidth: 1 }
            }
        }
    }
}
