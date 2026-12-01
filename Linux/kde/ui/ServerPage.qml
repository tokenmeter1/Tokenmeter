import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// One machine of the Machines section: this computer, or another one added under Other Machines, from the
// figures its Tokenmeter reports (`GET /server`). Power, processor, graphics, memory, thermals, disk and network,
// with charts over the Monitor's spans, what the machine is, and the inference servers running on it.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    // "here" or the address the machine was added by.
    property string serverId: "here"
    // Asks the window for this machine's Dig Deeper page.
    signal digRequested()
    // A Doctor finding to test in the Tuning Lab.
    signal labRequested(var finding)
    // A Doctor finding's agent task, to open on the Sessions page.
    signal taskRequested(var link)
    // A Doctor finding's stretch, to send again in the Tuning Lab (seconds since 1970).
    signal workloadRequested(real from, real to)
    property bool active: false
    // How far back the charts go, as on the Monitor: "minutes", "hour" or "day".
    property string span: "minutes"
    // The service's answer; null until it comes.
    property var report: null

    function load() {
        var asked = serverId, spanAsked = span
        backend.get("/server?id=" + encodeURIComponent(asked) + "&span=" + spanAsked, function (answer) {
            if (page.serverId === asked && page.span === spanAsked) page.report = answer
        })
    }
    // While the page shows, its answer comes with the feed: in the one request that brings everything read again
    // and again, when the service has taken a new sample. (Before 0.9.4 the page asked by itself every two
    // seconds.) A service from before the feed is asked on the timer, as it was.
    readonly property string path: "/server?id=" + encodeURIComponent(serverId) + "&span=" + span
    readonly property bool fed: active && backend.feeding
    function follow() {
        if (!fed) { backend.unwatch("server"); return }
        var asked = serverId, spanAsked = span
        backend.watch("server", path, function (answer) {
            if (page.serverId === asked && page.span === spanAsked) page.report = answer
        })
    }
    onFedChanged: follow()
    onPathChanged: follow()
    onServerIdChanged: { report = null; load() }
    onSpanChanged: load()
    onActiveChanged: if (active) load()
    Component.onCompleted: { load(); follow() }
    Component.onDestruction: backend.unwatch("server")
    Timer { interval: 2000; running: page.active && !page.backend.feeding; repeat: true; onTriggered: page.load() }

    readonly property var stats: report && report.stats ? report.stats : null
    readonly property bool live: report !== null && report.online === true && stats !== null
    readonly property var info: stats ? stats.info : ({})
    readonly property var cpu: stats ? stats.cpu : ({ cores: [] })
    // GPU cores, and the bars drawn for them: at most 80, so a big card (an RTX 5090 has 170) still shows
    // separate lines, each then standing for a few cores.
    readonly property int gpuCores: info.gpuCores || 0
    readonly property int gpuBars: Math.min(80, gpuCores)
    readonly property var gpu: stats && stats.gpu ? stats.gpu : null
    // Each graphics card's own figures in words (power limit, slot, what holds it back), as the service worded them.
    readonly property var cardFacts: report && report.cards ? report.cards : []
    // The rest of what the machine says, by group: clock policy, paging, each disk, fans, error counts.
    readonly property var detailFacts: report && report.details ? report.details : []
    function toneColor(tone) { return tone === "bad" ? tones.red : tone === "warn" ? tones.amber : tone === "good" ? tones.green : palette.text }
    readonly property var memory: stats ? stats.memory : ({})
    readonly property var thermals: stats ? stats.thermals : ({})
    readonly property var power: stats && stats.power ? stats.power : null
    readonly property var disk: stats && stats.disk ? stats.disk : null
    readonly property var network: stats && stats.network ? stats.network : null
    readonly property var points: report ? report.points || [] : []
    // The machine's network from its status report: its cards, the round trip to machines it called, and oMLX's
    // prefill helper at work. All of it read from traffic already flowing; Tokenmeter sends nothing to measure it.
    readonly property var statusReport: serverId === "here" ? backend.snapshot : (backend.machineAt(serverId).report || null)
    readonly property var system: statusReport && statusReport.system ? statusReport.system : ({})
    readonly property var cards: system.network || []
    readonly property var links: system.links || []
    readonly property var sending: system.helperTraffic || []
    readonly property var helped: {
        var found = [], list = statusReport ? statusReport.servers || [] : []
        for (var i = 0; i < list.length; i++) {
            var helper = list[i].extras ? list[i].extras.prefillHelper : null
            if (helper && helper.name) found.push({ model: list[i].model || list[i].engine, helper: helper })
        }
        return found.sort(function (a, b) { return (b.helper.reading ? 1 : 0) - (a.helper.reading ? 1 : 0) })
    }
    // The name a connected machine reports, for an address calls went to ("studio" for "192.168.1.242").
    function machineName(host) {
        for (var i = 0; i < backend.machines.length; i++) {
            var m = backend.machines[i], address = String(m.address || "")
            var bare = address.charAt(0) === "[" ? address.slice(1, address.indexOf("]")) : (address.split(":").length === 2 ? address.split(":")[0] : address)
            if (bare.toLowerCase() === String(host).toLowerCase() && m.report && m.report.host) return m.report.host
        }
        return host
    }
    readonly property bool coarse: span !== "minutes"

    function series(name, color, field) {
        return { name: name, color: color, points: points.filter(function (p) { return Format.has(p[field]) }).map(function (p) { return { t: p.t, v: p[field] } }) }
    }
    function gb(value) { return Format.has(value) ? (value >= 100 ? value.toFixed(0) : value.toFixed(1)) + " GB" : "—" }
    function percent(value) { return Format.has(value) ? Math.round(value) + "%" : "—" }
    function degrees(value) { return Format.has(value) ? Math.round(value) + " °C" : "—" }
    function watts(value) { return Format.has(value) ? (value >= 100 ? value.toFixed(0) : value.toFixed(1)) + " W" : "—" }
    function rate(value) {
        if (!Format.has(value)) return "—"
        return value >= 1 ? value.toFixed(value >= 100 ? 0 : 1) + " MB/s" : (value * 1000).toFixed(0) + " KB/s"
    }
    function energy(wh) { return wh >= 1000 ? (wh / 1000).toFixed(2) + " kWh" : wh.toFixed(wh >= 100 ? 0 : 1) + " Wh" }
    function cost(wh) { return report && report.rate > 0 ? report.currency + (wh / 1000 * report.rate).toFixed(2) : "" }
    function since(iso) {
        if (!iso) return "—"
        var seconds = Math.max(0, Date.now() / 1000 - Date.parse(iso) / 1000)
        var days = Math.floor(seconds / 86400), hours = Math.floor(seconds % 86400 / 3600), minutes = Math.floor(seconds % 3600 / 60)
        return days > 0 ? days + "d " + hours + "h" : hours + "h " + minutes + "m"
    }
    function today() {
        var d = new Date()
        function two(n) { return (n < 10 ? "0" : "") + n }
        return d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate())
    }
    readonly property real todayWh: power && power.days ? power.days[today()] || 0 : 0
    // The last seven days of energy, oldest first.
    readonly property var weekBars: {
        var bars = [], days = power && power.days ? power.days : {}
        for (var i = 6; i >= 0; i--) {
            var d = new Date(Date.now() - i * 86400000)
            function two(n) { return (n < 10 ? "0" : "") + n }
            var key = d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate())
            bars.push({ label: key, value: days[key] || 0, tick: i === 0 ? "Today" : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][d.getDay()] })
        }
        return bars
    }
    // Tokens per watt-hour: now, from the speed and the draw, and over today, from today's output and energy.
    readonly property real tps: report ? (report.engines || []).reduce(function (sum, e) { return sum + (e.server.status === "online" ? e.server.generationTPS || 0 : 0) }, 0) : 0
    readonly property var perWhNow: power && power.watts > 0 && tps > 0.5 ? tps * 3600 / power.watts : null
    readonly property var perWhToday: report && todayWh > 0.5 && report.todayOutput > 0 ? report.todayOutput / todayWh : null
    function perMillion(perWh) { return perWh && report && report.rate > 0 ? 1000000 / perWh / 1000 * report.rate : null }
    function money(value) { return value === null || value === undefined ? "—" : (report ? report.currency : "$") + (value >= 10 ? value.toFixed(0) : value >= 0.1 ? value.toFixed(2) : value.toFixed(3)) }
    readonly property var headroom: stats && stats.headroom ? stats.headroom : null
    // What the Doctor found; null when that machine's Tokenmeter doesn't say.
    readonly property var findings: report && report.doctor !== undefined && report.doctor !== null ? report.doctor : null
    // A model's explanation of the findings, asked for with the Explain button.
    readonly property var narrators: report && report.narrators ? report.narrators : []
    readonly property var explanation: report && report.explanation ? report.explanation : null
    readonly property bool explaining: explanation !== null && explanation.status === "working"
    property string explainError: ""
    function explain(server) {
        explainError = ""
        backend.send("POST", "/doctor/explain", { id: serverId, server: server }, function (error, answer) {
            if (error) explainError = error; else if (answer) report = answer
        })
    }
    // The card folds to its header, with the count of findings still showing; remembered per machine.
    readonly property string doctorFoldKey: "doctor:" + serverId
    readonly property bool doctorFolded: backend ? backend.isFolded(doctorFoldKey) : false
    readonly property int worst: (findings || []).reduce(function (most, f) { return Math.max(most, f.severity) }, 0)
    readonly property var processes: stats && stats.processes ? stats.processes : []

    readonly property string pressureText: memory.pressure >= 4 ? "Critical" : memory.pressure >= 2 ? "Elevated" : memory.pressure >= 1 ? "Normal" : "Unknown"
    readonly property color pressureColor: memory.pressure >= 4 ? page.tones.red : memory.pressure >= 2 ? page.tones.amber : page.tones.green

    // The inference servers, kept from one refresh to the next.
    property StableKeys engineKeys: StableKeys { values: page.report ? (page.report.engines || []).map(function (e) { return e.server.id }) : [] }
    function engine(id) {
        var list = report ? report.engines || [] : []
        for (var i = 0; i < list.length; i++) if (list[i].server.id === id) return list[i]
        return { server: { id: id, model: "", status: "offline", port: 0, engine: "" } }
    }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)
    readonly property int columns: columnWidth >= 760 ? 2 : 1
    readonly property real half: (columnWidth - 14 * (columns - 1)) / columns

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight
                    text: page.serverId === "here" ? "This PC" : (page.report ? page.report.name : page.serverId)
                    font.pixelSize: Look.px(26); font.bold: true
                }
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight; opacity: Look.dim(0.6)
                    text: [page.serverId === "here" && page.report ? page.report.name : "", page.info.chip || "", page.info.os || "",
                           page.serverId !== "here" ? page.serverId : ""].filter(function (s) { return s !== "" }).join("  ·  ")
                }
            }
            Rectangle {
                radius: height / 2; color: page.live ? page.tones.green : page.tones.grey
                implicitWidth: pill.implicitWidth + 18; implicitHeight: pill.implicitHeight + 6
                Label { id: pill; anchors.centerIn: parent; color: page.tones.onTone; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                        text: page.report === null ? "Waiting" : page.report.online ? "Online" : "No Answer" }
            }
        }

        // Nothing to show: the service hasn't answered, the machine doesn't answer, or its Tokenmeter is too old.
        Card {
            Layout.fillWidth: true
            visible: !page.live
            Column {
                width: parent.width; spacing: 6; topPadding: 22; bottomPadding: 22
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter; font.pixelSize: Look.px(18); font.bold: true
                    text: page.report === null ? "Waiting for the Service" : !page.report.online ? "No Answer" : "No Machine Figures"
                }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: page.report === null ? "The Tokenmeter service hasn't answered yet."
                        : !page.report.online ? (page.report.seen ? "No answer from " + page.serverId + " since " + Format.clock(Date.parse(page.report.seen) / 1000) + "."
                                                                   : "Nothing from " + page.serverId + " yet. On that machine, switch off \"Keep This Machine to Itself\" in Tokenmeter's settings.")
                                              + (page.report.problem ? "\n" + page.report.problem + "." : "")
                        : page.serverId === "here" ? "The first reading comes a couple of seconds after the service starts."
                        : page.report.name + "'s Tokenmeter doesn't report its machine figures yet. Update it there to see them here."
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: page.live
            spacing: 0
            Repeater {
                model: [{ id: "minutes", title: "5 Minutes" }, { id: "hour", title: "1 Hour" }, { id: "day", title: "24 Hours" }]
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.span === modelData.id
                    onClicked: page.span = modelData.id
                    flat: !checked
                }
            }
            Item { Layout.fillWidth: true }
            Label {
                visible: page.info.bootedAt !== undefined
                text: "Up " + page.since(page.info.bootedAt); font.pixelSize: Look.px(11); opacity: Look.dim(0.6); rightPadding: 6
            }
        }

        // The figures at a glance.
        GridLayout {
            Layout.fillWidth: true
            visible: page.live
            // Six across, or three, or two, so no tile is left alone on a row.
            readonly property int fit: Math.floor((page.columnWidth + 14) / 164)
            columns: fit >= 6 ? 6 : fit >= 3 ? 3 : 2
            columnSpacing: 14; rowSpacing: 14
            Repeater {
                model: [
                    { title: "Power", value: page.power ? page.watts(page.power.watts) : "—", detail: page.power ? page.energy(page.todayWh) + " today" : "not measured here" },
                    { title: "CPU", value: page.percent(page.cpu.percent), detail: page.cpu.load ? "load " + page.cpu.load[0].toFixed(2) : (page.cpu.cores || []).length + " cores" },
                    { title: "GPU", value: page.gpu ? page.percent(page.gpu.percent) : "—", detail: page.gpu && Format.has(page.gpu.memoryUsedGB) ? page.gb(page.gpu.memoryUsedGB) + " in use" : "no GPU figures" },
                    { title: "Memory", value: page.gb(page.memory.usedGB), detail: "of " + page.gb(page.memory.totalGB) + " · " + page.pressureText.toLowerCase() },
                    { title: "Temperature", value: page.degrees(page.thermals.cpu), detail: page.thermals.throttling ? "throttling" : page.thermals.state ? page.thermals.state : Format.has(page.thermals.gpu) ? "GPU " + page.degrees(page.thermals.gpu) : "processor" },
                    { title: "Disk Free", value: page.disk ? page.gb(page.disk.freeGB) : "—", detail: page.disk ? "of " + page.gb(page.disk.totalGB) : "" }
                ]
                Card {
                    Layout.fillWidth: true
                    padding: 14
                    Column {
                        width: parent.width; spacing: 3
                        Label { text: modelData.title; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Label { text: modelData.value; font.pixelSize: Look.px(20); font.weight: Font.DemiBold; font.family: "monospace" }
                        Label { width: parent.width; text: modelData.detail; font.pixelSize: Look.px(10); opacity: Look.dim(0.55); elide: Text.ElideRight }
                    }
                }
            }
        }

        // The Doctor: what is slowing this machine's servers down, with the figures that show it and what to try.
        Card {
            Layout.fillWidth: true
            visible: page.live && page.findings !== null
            accent: page.worst >= 3 ? page.tones.red : page.worst >= 2 ? page.tones.amber : "transparent"
            ColumnLayout {
                width: parent.width; spacing: 12
                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    Label { text: "Why Is It Slow?"; font.bold: true; font.pixelSize: Look.px(14) }
                    Item { Layout.fillWidth: true }
                    Button {
                        text: "Dig Deeper"; font.pixelSize: Look.px(12)
                        ToolTip.text: "Pick a slow request and see where its time went"
                        ToolTip.visible: hovered
                        onClicked: page.digRequested()
                    }
                    ShareButton { visible: page.findings !== null && page.findings.length > 0; onClicked: backend.share("doctor", { machine: page.serverId }) }
                    Label {
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: page.findings === null || page.findings.length === 0 ? "Nothing found"
                            : page.findings.length === 1 ? "1 finding" : page.findings.length + " findings"
                    }
                    FoldButton {
                        folded: page.doctorFolded
                        onToggled: page.backend.toggleFold(page.doctorFoldKey)
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                    visible: !page.doctorFolded && page.findings !== null && page.findings.length === 0
                    text: "Nothing here is slowing inference down right now. Checked: " + (page.report ? page.report.doctorChecks || "" : "") + "."
                }
                Repeater {
                    model: page.doctorFolded ? [] : page.findings || []
                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        Rectangle {
                            Layout.alignment: Qt.AlignTop; Layout.topMargin: 5
                            implicitWidth: 8; implicitHeight: 8; radius: 4
                            color: modelData.severity >= 3 ? page.tones.red : modelData.severity >= 2 ? page.tones.amber : page.tones.grey
                        }
                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 2
                            Label {
                                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(13); font.weight: Font.DemiBold
                                text: modelData.title + (modelData.subject && modelData.title.indexOf(modelData.subject) < 0 ? " · " + modelData.subject : "")
                            }
                            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: modelData.evidence }
                            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.65); text: modelData.advice }
                        }
                        Button {
                            Layout.alignment: Qt.AlignTop
                            visible: !!modelData.task
                            text: "Open the Task"; font.pixelSize: Look.px(11)
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: "The task on the Sessions page: where its wait went, part by part, and each call it made."
                            onClicked: page.taskRequested(modelData.task)
                        }
                        Button {
                            Layout.alignment: Qt.AlignTop
                            visible: !!modelData.stretch
                            text: "Test a Workload Like This"; font.pixelSize: Look.px(11)
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: "Send the stretch again in the Tuning Lab with synthetic text, as it is and with the batch capped, and see whether the chats get faster."
                            onClicked: page.workloadRequested(new Date(modelData.stretch.from).getTime() / 1000, new Date(modelData.stretch.to).getTime() / 1000)
                        }
                        Button {
                            Layout.alignment: Qt.AlignTop
                            visible: !!modelData.lab && !modelData.stretch
                            text: "Test in Tuning Lab"; font.pixelSize: Look.px(11)
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: "Measure the server as it is, change the setting, and measure again."
                            onClicked: page.labRequested(modelData)
                        }
                    }
                }
                // A model you already run can put the findings into plain words. Nothing is asked until Explain is pressed.
                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    visible: !page.doctorFolded && (page.findings || []).length > 0 && page.narrators.length > 0
                    Label { text: "In plain words, by"; font.pixelSize: Look.px(12); opacity: Look.dim(0.7) }
                    ComboBox {
                        id: narratorBox
                        Layout.preferredWidth: 280; font.pixelSize: Look.px(12)
                        model: page.narrators; textRole: "title"; valueRole: "id"
                        // Keeps the pick while the page refreshes.
                        property string picked: ""
                        onActivated: picked = currentValue
                        currentIndex: Math.max(0, indexOfValue(picked !== "" ? picked : (page.report ? page.report.narrator : "")))
                    }
                    Button {
                        text: page.explaining ? "Asking…" : "Explain"; font.pixelSize: Look.px(12)
                        enabled: !page.explaining
                        onClicked: page.explain(narratorBox.currentValue)
                    }
                    Item { Layout.fillWidth: true }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: page.tones.red
                    visible: !page.doctorFolded && text !== ""; text: page.explainError
                }
                Rectangle {
                    Layout.fillWidth: true
                    visible: !page.doctorFolded && page.explanation !== null && page.explanation.status !== "working"
                    implicitHeight: said.implicitHeight + 24; radius: 8
                    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05)
                    ColumnLayout {
                        id: said
                        x: 12; y: 12; width: parent.width - 24; spacing: 6
                        Label {
                            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); textFormat: Text.PlainText
                            text: page.explanation ? page.explanation.text : ""
                            color: page.explanation && page.explanation.status === "failed" ? page.tones.red : palette.text
                        }
                        Label {
                            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(10); opacity: Look.dim(0.55)
                            visible: page.explanation !== null && page.explanation.status === "done"
                            text: page.explanation ? "Written by " + page.explanation.model + " on " + page.explanation.engine
                                + ". The findings above are what was measured; this is the model's reading of them and can be wrong."
                                + (page.report && page.report.explanationStale ? " The findings have changed since." : "") : ""
                        }
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.live
            columns: page.columns
            columnSpacing: 14; rowSpacing: 14

            // Power
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    Label { text: "Power"; font.bold: true; font.pixelSize: Look.px(14) }
                    Label {
                        Layout.fillWidth: true; visible: !page.power; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: "This machine doesn't say what it draws. On Linux the processor's energy counters are usually readable by root only; Linux/README.md says how to open them."
                    }
                    RowLayout {
                        visible: page.power !== null
                        spacing: 18
                        Stat { title: "Now"; value: page.power ? page.power.watts.toFixed(1) : "—"; unit: "W"; valueSize: 20 }
                        Stat { title: "Today"; value: page.energy(page.todayWh); valueSize: 14 }
                        Stat { title: "Cost Today"; value: page.cost(page.todayWh) || "—"; visible: page.report && page.report.rate > 0; valueSize: 14 }
                    }
                    StackedBar {
                        Layout.fillWidth: true; visible: page.power !== null
                        parts: page.power ? [{ value: page.power.cpu || 0, color: page.tones.blue }, { value: page.power.gpu || 0, color: page.tones.violet },
                                             { value: page.power.neuralEngine || 0, color: page.tones.lilac }] : []
                    }
                    Flow {
                        Layout.fillWidth: true; spacing: 14; visible: page.power !== null
                        Repeater {
                            model: page.power ? [{ name: "CPU", value: page.power.cpu, color: page.tones.blue }, { name: "GPU", value: page.power.gpu, color: page.tones.violet },
                                                 { name: "Neural Engine", value: page.power.neuralEngine, color: page.tones.lilac }].filter(function (p) { return Format.has(p.value) }) : []
                            Row {
                                spacing: 5
                                Rectangle { width: 8; height: 8; radius: 4; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                                Label { text: modelData.name + " " + page.watts(modelData.value); font.pixelSize: Look.px(11); opacity: Look.dim(0.75) }
                            }
                        }
                    }
                    LineChart {
                        about: "Power over time"
                        Layout.fillWidth: true; implicitHeight: 150; visible: page.power !== null; coarse: page.coarse; suffix: " W"
                        series: [page.series("Total", page.tones.slate, "watts"), page.series("CPU", page.tones.blue, "cpuWatts"), page.series("GPU", page.tones.violet, "gpuWatts")]
                        placeholder: "Collecting…"
                    }
                    Label { text: "Energy by Day"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); visible: page.power !== null }
                    BarChart {
                        about: "Energy by day"
                        Layout.fillWidth: true; implicitHeight: 110; visible: page.power !== null
                        bars: page.weekBars; plain: true; unit: " Wh"; tint: page.tones.indigo
                    }
                    RowLayout {
                        Layout.fillWidth: true; spacing: 6
                        Label { text: "Electricity price"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        TextField {
                            id: currencyField; implicitWidth: 44; font.pixelSize: Look.px(11)
                            text: page.report ? page.report.currency : "$"
                        }
                        TextField {
                            id: rateField; implicitWidth: 80; font.pixelSize: Look.px(11); placeholderText: "0.30"
                            text: page.report && page.report.rate > 0 ? String(page.report.rate) : ""
                            validator: DoubleValidator { bottom: 0 }
                            onEditingFinished: page.backend.send("POST", "/servers", { rate: Number(text) || 0, currency: currencyField.text }, function () { page.load() })
                        }
                        Label { text: "per kWh"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Item { Layout.fillWidth: true }
                    }
                }
            }

            // Processor
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    Label { text: "CPU"; font.bold: true; font.pixelSize: Look.px(14) }
                    RowLayout {
                        spacing: 18
                        Stat { title: "Usage"; value: page.cpu.percent !== undefined ? page.cpu.percent.toFixed(0) : "—"; unit: "%"; valueSize: 20 }
                        Stat { title: "Load (1, 5, 15 min)"; value: page.cpu.load ? page.cpu.load.map(function (l) { return l.toFixed(2) }).join("  ") : "—" }
                        Stat { title: "Clock"; value: Format.has(page.cpu.mhz) ? (page.cpu.mhz / 1000).toFixed(2) : "—"; unit: "GHz"; visible: Format.has(page.cpu.mhz) }
                    }
                    LineChart {
                        about: "Processor use over time"
                        Layout.fillWidth: true; implicitHeight: 140; coarse: page.coarse; maximum: 100; suffix: "%"
                        series: [page.series("CPU", page.tones.blue, "cpu")]
                        placeholder: "Collecting…"
                    }
                    Label {
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: (page.cpu.cores || []).length + " cores"
                              + (page.info.performanceCores ? " · " + page.info.performanceCores + " performance, " + page.info.efficiencyCores + " efficiency" : "")
                    }
                    // A bar per core, efficiency cores lighter.
                    Item {
                        id: coreRow
                        Layout.fillWidth: true; implicitHeight: 56
                        readonly property int count: (page.cpu.cores || []).length
                        readonly property real slot: count > 0 ? width / count : 0
                        Repeater {
                            model: coreRow.count
                            Item {
                                x: index * coreRow.slot; width: coreRow.slot; height: coreRow.height
                                readonly property real load: (page.cpu.cores || [])[index] || 0
                                readonly property bool efficiency: page.cpu.kinds ? page.cpu.kinds[index] === "E" : false
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.max(2, parent.width - 3); height: parent.height; radius: 2
                                    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.08)
                                    Rectangle {
                                        anchors.bottom: parent.bottom
                                        width: parent.width; radius: 2
                                        height: parent.height * Math.min(1, load / 100)
                                        color: efficiency ? page.tones.blueSoft : page.tones.blue
                                        Behavior on height { NumberAnimation { duration: 250 } }
                                    }
                                }
                                HoverHandler { id: coreHover }
                                ToolTip.visible: coreHover.hovered
                                ToolTip.text: (efficiency ? "Efficiency" : page.cpu.kinds ? "Performance" : "Core") + " core " + (index + 1) + ": " + Math.round(load) + "%"
                            }
                        }
                    }
                }
            }

            // Graphics
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    Label { text: "GPU" + (page.info.gpuName ? "  ·  " + page.info.gpuName : ""); font.bold: true; font.pixelSize: Look.px(14); elide: Text.ElideRight; Layout.fillWidth: true }
                    Label { visible: !page.gpu; text: "This machine reports no GPU figures."; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    RowLayout {
                        visible: page.gpu !== null
                        spacing: 18
                        Stat { title: "Usage"; value: page.gpu && Format.has(page.gpu.percent) ? page.gpu.percent.toFixed(0) : "—"; unit: "%"; valueSize: 20 }
                        Stat { title: "Temperature"; value: page.gpu && Format.has(page.gpu.temperature) ? page.gpu.temperature.toFixed(0) : page.degrees(page.thermals.gpu).replace(" °C", ""); unit: "°C" }
                        Stat { title: "Clock"; value: page.gpu && Format.has(page.gpu.mhz) ? page.gpu.mhz.toFixed(0) : "—"; unit: "MHz"; visible: page.gpu !== null && Format.has(page.gpu.mhz) }
                        Stat { title: "Fan"; value: page.gpu && Format.has(page.gpu.fanPercent) ? page.gpu.fanPercent.toFixed(0) : "—"; unit: "%"; visible: page.gpu !== null && Format.has(page.gpu.fanPercent) }
                    }
                    Meter {
                        Layout.fillWidth: true
                        visible: page.gpu !== null && Format.has(page.gpu.memoryUsedGB)
                        readonly property real total: page.gpu && Format.has(page.gpu.memoryTotalGB) ? page.gpu.memoryTotalGB : page.memory.totalGB || 0
                        title: page.gpu && Format.has(page.gpu.memoryTotalGB) ? "Graphics Memory" : "Memory in Use by the GPU (shared)"
                        tint: page.tones.violet
                        fraction: total > 0 && page.gpu ? (page.gpu.memoryUsedGB || 0) / total : 0
                        value: page.gpu ? page.gb(page.gpu.memoryUsedGB) + " of " + page.gb(total) : ""
                    }
                    LineChart {
                        about: "GPU load over time"
                        Layout.fillWidth: true; implicitHeight: 140; coarse: page.coarse; maximum: 100; suffix: "%"; visible: page.gpu !== null
                        series: [page.series("GPU", page.tones.violet, "gpu")]
                        placeholder: "Collecting…"
                    }
                    // Each card's own figures: what holds it back, its power limit, its slot, its memory errors.
                    Repeater {
                        model: page.cardFacts
                        ColumnLayout {
                            id: cardBlock
                            required property var modelData
                            Layout.fillWidth: true; spacing: 8
                            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.08) }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Label {
                                    text: page.cardFacts.length > 1 ? cardBlock.modelData.name : "This Card"
                                    font.pixelSize: Look.px(12); font.weight: Font.DemiBold; elide: Text.ElideRight; Layout.fillWidth: true
                                }
                                Rectangle {
                                    id: cardState
                                    readonly property var status: cardBlock.modelData.status || null
                                    visible: status !== null
                                    radius: height / 2
                                    color: status && status.tone !== "" ? page.toneColor(status.tone) : Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                                    implicitWidth: cardStateLabel.implicitWidth + 16; implicitHeight: cardStateLabel.implicitHeight + 4
                                    Label {
                                        id: cardStateLabel; anchors.centerIn: parent
                                        color: cardState.status && cardState.status.tone !== "" ? page.tones.onTone : palette.text
                                        font.pixelSize: Look.px(10); font.weight: Font.DemiBold
                                        text: cardState.status ? cardState.status.value : ""
                                    }
                                    HoverHandler { id: cardStateHover }
                                    ToolTip.visible: cardStateHover.hovered && cardState.status !== null && !!cardState.status.help
                                    ToolTip.delay: 400
                                    ToolTip.text: cardState.status && cardState.status.help ? cardState.status.help : ""
                                }
                            }
                            Flow {
                                Layout.fillWidth: true; spacing: 18
                                Repeater {
                                    model: cardBlock.modelData.figures
                                    Stat {
                                        id: cardFigure
                                        required property var modelData
                                        title: modelData.title; value: modelData.value; valueSize: 13
                                        tint: page.toneColor(modelData.tone)
                                        HoverHandler { id: cardFigureHover }
                                        ToolTip.visible: cardFigureHover.hovered && !!cardFigure.modelData.help
                                        ToolTip.delay: 400
                                        ToolTip.text: cardFigure.modelData.help || ""
                                    }
                                }
                            }
                        }
                    }
                    Label {
                        visible: page.gpuCores > 0
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: page.gpuCores + " cores" + (page.info.gpuCoreKind ? " (" + page.info.gpuCoreKind + "s)" : "")
                              + " · the GPU doesn't report each core's load, simulated"
                    }
                    // A bar per GPU core. No driver reports each core's own load, so each bar is the GPU's one load
                    // figure give or take up to 5 points, drawn afresh with every reading; an idle GPU stays flat.
                    Item {
                        id: gpuCoreRow
                        visible: page.gpuCores > 0
                        Layout.fillWidth: true; implicitHeight: 56
                        readonly property real load: page.gpu && Format.has(page.gpu.percent) ? page.gpu.percent : 0
                        readonly property real slot: page.gpuBars > 0 ? width / page.gpuBars : 0
                        readonly property real gap: slot >= 6 ? 3 : slot >= 2 ? 1 : 0
                        Repeater {
                            model: page.gpuBars
                            Rectangle {
                                x: index * gpuCoreRow.slot + gpuCoreRow.gap / 2
                                width: Math.max(1, gpuCoreRow.slot - gpuCoreRow.gap); height: gpuCoreRow.height
                                radius: gpuCoreRow.slot >= 6 ? 2 : 0
                                color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.08)
                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    width: parent.width; radius: parent.radius
                                    // Re-drawn whenever the load changes.
                                    readonly property real shown: gpuCoreRow.load > 0 ? Math.max(0, Math.min(100, gpuCoreRow.load + (Math.random() * 10 - 5))) : 0
                                    height: parent.height * shown / 100
                                    color: page.tones.violet
                                    Behavior on height { NumberAnimation { duration: 250 } }
                                }
                            }
                        }
                        HoverHandler { id: gpuCoreHover }
                        ToolTip.visible: gpuCoreHover.hovered
                        ToolTip.text: "All " + page.gpuCores + " GPU cores share one load figure: "
                                      + (page.gpu && Format.has(page.gpu.percent) ? Math.round(page.gpu.percent) + "%" : "not reported")
                                      + "."
                    }
                }
            }

            // Memory
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    id: memoryColumn
                    width: parent.width; spacing: 10
                    RowLayout {
                        Layout.fillWidth: true
                        Label { text: "Memory"; font.bold: true; font.pixelSize: Look.px(14) }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            radius: height / 2; color: page.pressureColor
                            implicitWidth: pressureLabel.implicitWidth + 16; implicitHeight: pressureLabel.implicitHeight + 4
                            Label { id: pressureLabel; anchors.centerIn: parent; color: page.tones.onTone; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; text: page.pressureText + " pressure" }
                        }
                    }
                    RowLayout {
                        spacing: 18
                        Stat { title: "In Use"; value: page.gb(page.memory.usedGB); valueSize: 20 }
                        Stat { title: "Free"; value: page.gb((page.memory.totalGB || 0) - (page.memory.usedGB || 0)) }
                        Stat { title: "Total"; value: page.gb(page.memory.totalGB) }
                    }
                    readonly property var parts: [
                        { name: "Apps", value: page.memory.appGB, color: page.tones.pink },
                        { name: "Wired", value: page.memory.wiredGB, color: page.tones.blue },
                        { name: "Compressed", value: page.memory.compressedGB, color: page.tones.indigo },
                        { name: "Cached Files", value: page.memory.cachedGB, color: page.tones.slate }
                    ].filter(function (p) { return Format.has(p.value) && p.value > 0.05 })
                    StackedBar {
                        Layout.fillWidth: true
                        parts: memoryColumn.parts.concat([{ value: Math.max(0, (page.memory.totalGB || 0) - memoryColumn.parts.reduce(function (s, p) { return s + p.value }, 0)), color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12) }])
                    }
                    Flow {
                        Layout.fillWidth: true; spacing: 14
                        Repeater {
                            model: memoryColumn.parts
                            Row {
                                spacing: 5
                                Rectangle { width: 8; height: 8; radius: 4; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                                Label { text: modelData.name + " " + page.gb(modelData.value); font.pixelSize: Look.px(11); opacity: Look.dim(0.75) }
                            }
                        }
                    }
                    Meter {
                        Layout.fillWidth: true
                        visible: (page.memory.swapTotalGB || 0) > 0 || (page.memory.swapUsedGB || 0) > 0
                        title: "Swap"; tint: (page.memory.swapUsedGB || 0) > 1 ? page.tones.amber : page.tones.grey
                        fraction: (page.memory.swapTotalGB || 0) > 0 ? page.memory.swapUsedGB / page.memory.swapTotalGB : 0
                        value: page.gb(page.memory.swapUsedGB) + (page.memory.swapTotalGB ? " of " + page.gb(page.memory.swapTotalGB) : "")
                    }
                    LineChart {
                        about: "Memory over time"
                        Layout.fillWidth: true; implicitHeight: 120; coarse: page.coarse; maximum: 100; suffix: "%"
                        series: [page.series("Memory", page.tones.pink, "memory")]
                        placeholder: "Collecting…"
                    }
                }
            }

            // Thermals
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    RowLayout {
                        Layout.fillWidth: true
                        Label { text: "Thermals"; font.bold: true; font.pixelSize: Look.px(14) }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            // Hidden by opacity: a RowLayout doesn't always place an item that becomes visible later.
                            opacity: page.thermals.throttling !== undefined ? 1 : 0
                            radius: height / 2; color: page.thermals.throttling ? page.tones.red : page.tones.green
                            implicitWidth: throttleLabel.implicitWidth + 16; implicitHeight: throttleLabel.implicitHeight + 4
                            Label { id: throttleLabel; anchors.centerIn: parent; color: page.tones.onTone; font.pixelSize: Look.px(10); font.weight: Font.DemiBold
                                    text: page.thermals.throttling ? "Throttling" : "Not throttling" }
                        }
                    }
                    RowLayout {
                        spacing: 18
                        Stat { title: "CPU"; value: Format.has(page.thermals.cpu) ? page.thermals.cpu.toFixed(0) : "—"; unit: "°C"; valueSize: 20 }
                        Stat { title: "GPU"; value: Format.has(page.thermals.gpu) ? page.thermals.gpu.toFixed(0) : "—"; unit: "°C"; valueSize: 20 }
                        Stat { title: "State"; value: page.thermals.state ? page.thermals.state.charAt(0).toUpperCase() + page.thermals.state.slice(1) : "—"; visible: page.thermals.state !== undefined }
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        visible: !Format.has(page.thermals.cpu) && !Format.has(page.thermals.gpu)
                        text: "No temperature sensors can be read on this machine."
                    }
                    LineChart {
                        about: "Temperature over time"
                        Layout.fillWidth: true; implicitHeight: 120; coarse: page.coarse; suffix: "°"
                        visible: Format.has(page.thermals.cpu) || Format.has(page.thermals.gpu)
                        series: [page.series("CPU", page.tones.blue, "cpuTemp"), page.series("GPU", page.tones.violet, "gpuTemp")]
                        placeholder: "Collecting…"
                    }
                }
            }

            // Disk
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    Label { text: "Disk"; font.bold: true; font.pixelSize: Look.px(14) }
                    Meter {
                        Layout.fillWidth: true; visible: page.disk !== null
                        title: "Free space where your home folder is" + (page.disk ? " (" + page.disk.path + ")" : "")
                        tint: page.disk && page.disk.freeGB < page.disk.totalGB * 0.1 ? page.tones.red : page.tones.blue
                        fraction: page.disk && page.disk.totalGB > 0 ? 1 - page.disk.freeGB / page.disk.totalGB : 0
                        value: page.disk ? page.gb(page.disk.freeGB) + " free" : ""
                    }
                    RowLayout {
                        spacing: 18
                        Stat { title: "Read"; value: page.disk ? page.rate(page.disk.readMBs) : "—" }
                        Stat { title: "Write"; value: page.disk ? page.rate(page.disk.writeMBs) : "—" }
                    }
                    LineChart {
                        about: "Disk over time"
                        Layout.fillWidth: true; implicitHeight: 120; coarse: page.coarse; suffix: ""
                        series: [page.series("Read MB/s", page.tones.blue, "read"), page.series("Write MB/s", page.tones.pink, "write")]
                        placeholder: "Collecting…"
                    }
                }
            }

            // Network, across the whole width: each card and how full its link is, the machines it talks to with
            // their round trip and jitter, and oMLX's prefill offload when it is set up.
            Card {
                Layout.fillWidth: true; Layout.columnSpan: page.columns; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 12
                    RowLayout {
                        Layout.fillWidth: true
                        Label { text: "Network"; font.bold: true; font.pixelSize: Look.px(14) }
                        Item { Layout.fillWidth: true }
                        Label { text: "From traffic already flowing; nothing is sent only to measure"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55) }
                    }
                    GridLayout {
                        Layout.fillWidth: true; columns: page.columns; columnSpacing: 28; rowSpacing: 14
                        // Cards
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; spacing: 10
                            RowLayout {
                                spacing: 18
                                Stat { title: "Received"; value: page.network ? page.rate(page.network.receivedMBs) : "—"; valueSize: 20 }
                                Stat { title: "Sent"; value: page.network ? page.rate(page.network.sentMBs) : "—"; valueSize: 20 }
                            }
                            Label { text: "Interfaces"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.7); visible: page.cards.length > 0 }
                            Repeater {
                                model: page.cards
                                Meter {
                                    Layout.fillWidth: true
                                    readonly property real link: (modelData.speedMbps || 0) * 125000
                                    readonly property real busiest: Math.max(modelData.receivedPerSecond || 0, modelData.sentPerSecond || 0)
                                    title: modelData.name + (Format.cardLink(modelData) ? "  ·  " + Format.cardLink(modelData) : "")
                                        + (link > 0 ? "  ·  " + Math.round(busiest / link * 100) + "% of the link" : "")
                                    value: "↓ " + Format.rate(modelData.receivedPerSecond) + "   ↑ " + Format.rate(modelData.sentPerSecond)
                                    fraction: link > 0 ? busiest / link : 0
                                    tint: link > 0 && busiest / link > 0.8 ? page.tones.amber : page.tones.indigo
                                    HoverHandler { id: cardHover }
                                    ToolTip.visible: cardHover.hovered; ToolTip.delay: 600
                                    ToolTip.text: "Bytes a second through " + modelData.name + " since the last refresh, from the counters the system keeps for it. The bar is the busier direction against the link speed" + (link > 0 ? "." : ", which this card doesn't report.")
                                }
                            }
                        }
                        // Other machines and prefill offload
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop; spacing: 8
                            Label { text: "To other machines"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.7) }
                            Label {
                                visible: page.links.length === 0; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); wrapMode: Text.Wrap; Layout.fillWidth: true
                                text: "No calls to other machines in the last minute."
                            }
                            GridLayout {
                                Layout.fillWidth: true; visible: page.links.length > 0
                                columns: 4; columnSpacing: 16; rowSpacing: 5
                                Label { text: "Machine"; font.pixelSize: Look.px(10); opacity: Look.dim(0.5); Layout.fillWidth: true }
                                Label { text: "Round trip"; font.pixelSize: Look.px(10); opacity: Look.dim(0.5); Layout.alignment: Qt.AlignRight }
                                Label { text: "Jitter"; font.pixelSize: Look.px(10); opacity: Look.dim(0.5); Layout.alignment: Qt.AlignRight }
                                Label { text: "Calls"; font.pixelSize: Look.px(10); opacity: Look.dim(0.5); Layout.alignment: Qt.AlignRight }
                                Repeater {
                                    model: page.links.length * 4
                                    Label {
                                        readonly property var row: page.links[Math.floor(index / 4)]
                                        readonly property int column: index % 4
                                        Layout.fillWidth: column === 0; Layout.alignment: column === 0 ? Qt.AlignLeft : Qt.AlignRight
                                        elide: Text.ElideRight; font.pixelSize: Look.px(12)
                                        font.family: column === 0 ? Qt.application.font.family : "monospace"
                                        color: column === 2 && row.jitterMs > row.roundTripMs ? page.tones.amber : palette.windowText
                                        text: column === 0 ? page.machineName(row.host) + (page.machineName(row.host) !== row.host ? "  (" + row.host + ")" : "")
                                            : column === 1 ? Format.millis(row.roundTripMs)
                                            : column === 2 ? Format.millis(row.jitterMs)
                                            : String(row.calls || 0)
                                        HoverHandler { id: linkHover }
                                        ToolTip.visible: linkHover.hovered; ToolTip.delay: 600
                                        ToolTip.text: "The fastest of the calls this machine's Tokenmeter already made to " + row.host + " in the last minute; jitter is how much slower the slower ones ran. Nothing is sent only to measure."
                                    }
                                }
                            }
                            Label {
                                text: "Prefill offload"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.7); Layout.topMargin: 6
                                visible: page.helped.length > 0 || page.sending.length > 0
                            }
                            Repeater {
                                model: page.helped
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 8
                                    Rectangle { width: 8; height: 8; radius: 4; color: modelData.helper.reading ? page.tones.lime : page.tones.grey }
                                    Label {
                                        Layout.fillWidth: true; font.pixelSize: Look.px(12); elide: Text.ElideMiddle
                                        text: (modelData.helper.reading ? "Reading prompts via " : "Helper ") + page.machineName(modelData.helper.name) + "  ·  " + modelData.model
                                    }
                                    Label {
                                        font.pixelSize: Look.px(12); font.family: "monospace"
                                        color: modelData.helper.reading ? page.tones.lime : palette.windowText
                                        opacity: modelData.helper.reading ? 1 : 0.6
                                        text: modelData.helper.reading && Format.has(modelData.helper.held)
                                            ? (Format.has(modelData.helper.used) ? modelData.helper.used + "/" : "") + modelData.helper.held + " layers"
                                            : Format.helperState(modelData.helper)
                                    }
                                    HoverHandler { id: helpedHover }
                                    ToolTip.visible: helpedHover.hovered; ToolTip.delay: 600
                                    ToolTip.text: Format.helperLine(modelData.helper) + (Format.helperLast(modelData.helper) ? "\n" + Format.helperLast(modelData.helper) : "")
                                }
                            }
                            Repeater {
                                model: page.sending
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 8
                                    Rectangle { width: 8; height: 8; radius: 4; color: page.tones.lime }
                                    Label { text: "Helping " + page.machineName(modelData.peer) + " read its prompts"; font.pixelSize: Look.px(12); elide: Text.ElideRight; Layout.fillWidth: true }
                                    Label { text: "↑ " + Format.rate(modelData.sentPerSecond) + "  ↓ " + Format.rate(modelData.receivedPerSecond); font.pixelSize: Look.px(12); font.family: "monospace"; color: page.tones.lime }
                                    HoverHandler { id: sendHover }
                                    ToolTip.visible: sendHover.hovered; ToolTip.delay: 600
                                    ToolTip.text: "What the oMLX prefill helper on this machine sends to the Mac it helps, from the byte counts the kernel keeps for its open connections (ports 8851 and 8852)."
                                }
                            }
                        }
                    }
                    LineChart {
                        about: "Prefill helper traffic over time"
                        Layout.fillWidth: true; implicitHeight: 120; coarse: page.coarse; suffix: ""
                        series: [page.series("Received MB/s", page.tones.indigo, "received"), page.series("Sent MB/s", page.tones.lilac, "sent")]
                        placeholder: "Collecting…"
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.live
            columns: page.columns
            columnSpacing: 14; rowSpacing: 14

            // Tokens per watt
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    Label { text: "Tokens per Watt"; font.bold: true; font.pixelSize: Look.px(14) }
                    Label {
                        Layout.fillWidth: true; visible: !page.power; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: "Needs this machine's power reading."
                    }
                    RowLayout {
                        visible: page.power !== null
                        spacing: 18
                        Stat { title: "Now"; value: page.perWhNow !== null ? Math.round(page.perWhNow).toLocaleString(Qt.locale(), "f", 0) : "—"; unit: "tok/Wh"; valueSize: 20 }
                        Stat { title: "Today"; value: page.perWhToday !== null ? Math.round(page.perWhToday).toLocaleString(Qt.locale(), "f", 0) : "—"; unit: "tok/Wh"; valueSize: 20 }
                    }
                    Label {
                        Layout.fillWidth: true; visible: page.power !== null; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: page.perWhNow === null ? "Now counts while a model is writing. Today is the tokens written today over the energy the machine drew today, idle time included."
                            : "Writing " + page.tps.toFixed(1) + " tok/s on " + page.watts(page.power.watts) + "."
                    }
                    RowLayout {
                        visible: page.power !== null
                        spacing: 18
                        Stat { title: "Electricity per 1M Tokens"; value: page.report && page.report.rate > 0 ? page.money(page.perMillion(page.perWhToday || page.perWhNow)) : "set a price" }
                        Stat { title: page.report ? page.report.cloudModel + " per 1M Output" : "Cloud"; value: page.report ? "$" + page.report.cloudOutput.toFixed(2) : "—" }
                    }
                    Label {
                        Layout.fillWidth: true; visible: page.power !== null; wrapMode: Text.Wrap; font.pixelSize: Look.px(10); opacity: Look.dim(0.5)
                        text: "Electricity only, at the price under Power; the cloud model is the one picked on the Usage page."
                    }
                }
            }

            // Headroom
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: page.half; Layout.alignment: Qt.AlignTop
                ColumnLayout {
                    width: parent.width; spacing: 10
                    Label { text: "Headroom"; font.bold: true; font.pixelSize: Look.px(14) }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(15); font.weight: Font.Medium
                        text: page.headroom ? "About " + page.gb(page.headroom.memoryGB) + " more could be loaded" + (page.headroom.gpuFreeGB !== undefined ? ", " + page.gb(page.headroom.gpuFreeGB) + " of it on the graphics card" : "") + "." : "—"
                    }
                    Meter {
                        Layout.fillWidth: true
                        visible: page.headroom !== null && page.headroom.gpuLimitGB !== undefined
                        readonly property real used: page.gpu && Format.has(page.gpu.memoryUsedGB) ? page.gpu.memoryUsedGB : 0
                        title: "GPU memory against what macOS lets it wire"; tint: page.tones.violet
                        fraction: page.headroom && page.headroom.gpuLimitGB ? used / page.headroom.gpuLimitGB : 0
                        value: page.headroom && page.headroom.gpuLimitGB ? page.gb(used) + " of " + page.gb(page.headroom.gpuLimitGB) : ""
                    }
                    Meter {
                        Layout.fillWidth: true
                        visible: page.headroom !== null && page.headroom.gpuFreeGB !== undefined && page.gpu !== null && Format.has(page.gpu.memoryTotalGB)
                        title: "Graphics memory free"; tint: page.tones.violet
                        fraction: page.gpu && page.gpu.memoryTotalGB ? (page.headroom ? page.headroom.gpuFreeGB || 0 : 0) / page.gpu.memoryTotalGB : 0
                        value: page.headroom && page.headroom.gpuFreeGB !== undefined ? page.gb(page.headroom.gpuFreeGB) + " free" : ""
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: "What the system can hand out without swapping, less 2 GB for everything else"
                              + (page.headroom && page.headroom.gpuLimitGB !== undefined ? ", and no more than the GPU may still wire." : ".")
                              + " A model needs about its file size, plus its context's KV cache."
                    }
                }
            }
        }

        // Requests and speed lined up with power and the GPU, over the same span.
        Card {
            Layout.fillWidth: true
            visible: page.live
            ColumnLayout {
                width: parent.width; spacing: 6
                Label { text: "Timeline"; font.bold: true; font.pixelSize: Look.px(14) }
                Label { text: "Throughput and requests"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                LineChart {
                    about: "Throughput and requests"
                    Layout.fillWidth: true; implicitHeight: 110; coarse: page.coarse
                    series: [page.series("tok/s", page.tones.violet, "tps"), page.series("Requests", page.tones.blue, "requests")]
                    placeholder: "Collecting…"
                }
                Label { text: "Power"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); visible: page.power !== null }
                LineChart {
                    about: "Power"
                    Layout.fillWidth: true; implicitHeight: 90; coarse: page.coarse; suffix: " W"; visible: page.power !== null
                    series: [page.series("Watts", page.tones.indigo, "watts")]
                    placeholder: "Collecting…"
                }
                Label { text: "GPU"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); visible: page.gpu !== null }
                LineChart {
                    about: "GPU"
                    Layout.fillWidth: true; implicitHeight: 90; coarse: page.coarse; maximum: 100; suffix: "%"; visible: page.gpu !== null
                    series: [page.series("GPU", page.tones.violet, "gpu")]
                    placeholder: "Collecting…"
                }
            }
        }

        // Clock policy, paging, each disk, the fans and the error counts, as the service worded them.
        Card {
            Layout.fillWidth: true
            visible: page.live && page.detailFacts.length > 0
            ColumnLayout {
                width: parent.width; spacing: 10
                Label { text: "More From This Machine"; font.bold: true; font.pixelSize: Look.px(14) }
                Repeater {
                    model: page.detailFacts
                    ColumnLayout {
                        id: detailGroup
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true; spacing: 8
                        Rectangle {
                            Layout.fillWidth: true; implicitHeight: 1; visible: detailGroup.index > 0
                            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.08)
                        }
                        Label { text: detailGroup.modelData.title; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                        Flow {
                            Layout.fillWidth: true; spacing: 18
                            Repeater {
                                model: detailGroup.modelData.figures
                                Stat {
                                    id: detailFigure
                                    required property var modelData
                                    title: modelData.title; value: modelData.value; valueSize: 13
                                    tint: page.toneColor(modelData.tone)
                                    HoverHandler { id: detailFigureHover }
                                    ToolTip.visible: detailFigureHover.hovered && !!detailFigure.modelData.help
                                    ToolTip.delay: 400
                                    ToolTip.text: detailFigure.modelData.help || ""
                                }
                            }
                        }
                    }
                }
            }
        }

        // The inference servers on this machine, with their part of it.
        Card {
            Layout.fillWidth: true
            visible: page.live
            ColumnLayout {
                width: parent.width; spacing: 10
                Label { text: "Engines on This Server"; font.bold: true; font.pixelSize: Look.px(14) }
                Label {
                    visible: page.engineKeys.keys.length === 0; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "No inference server found on this machine."
                }
                Repeater {
                    model: page.engineKeys.keys
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        readonly property var entry: page.engine(modelData)
                        readonly property var server: entry.server
                        Rectangle { width: 8; height: 8; radius: 4; color: Format.statusColor(server.status, palette.window) }
                        ColumnLayout {
                            Layout.preferredWidth: 260; Layout.fillWidth: true
                            spacing: 1
                            Label { Layout.fillWidth: true; text: server.model || "No model loaded"; elide: Text.ElideMiddle; font.pixelSize: Look.px(12); font.weight: Font.Medium }
                            Label { text: server.engine + " · :" + server.port; font.pixelSize: Look.px(10); opacity: Look.dim(0.6) }
                        }
                        Label {
                            Layout.preferredWidth: 90; horizontalAlignment: Text.AlignRight; font.family: "monospace"; font.pixelSize: Look.px(11)
                            text: server.status !== "online" ? Format.statusLabel(server.status) : Format.has(server.generationTPS) ? server.generationTPS.toFixed(1) + " tok/s" : "idle"
                        }
                        Meter {
                            Layout.preferredWidth: 200
                            title: "Share of memory"; tint: page.tones.pink
                            fraction: entry.memory || 0
                            value: Format.has(entry.memory) ? page.gb(server.memoryUsedGB) + " · " + Math.round(entry.memory * 100) + "%" : "—"
                        }
                        Stat {
                            Layout.preferredWidth: 80
                            title: "Power"; value: server.status === "online" && Format.has(entry.watts) ? entry.watts.toFixed(1) : "—"; unit: "W"
                        }
                    }
                }
                Label { text: "Processes"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); visible: page.processes.length > 0; topPadding: 6 }
                Table {
                    Layout.fillWidth: true
                    visible: page.processes.length > 0
                    columns: [{ title: "Process", weight: 3 }, { title: "PID", weight: 1, right: true }, { title: "Port", weight: 1, right: true },
                              { title: "CPU", weight: 1, right: true }, { title: "Memory", weight: 1.3, right: true }, { title: "GPU", weight: 1, right: true },
                              { title: "GPU Memory", weight: 1.3, right: true }, { title: "In Swap", weight: 1.2, right: true },
                              { title: "Disk Read", weight: 1.3, right: true }]
                    rows: page.processes.map(function (p) {
                        return [p.name, String(p.pid), String(p.port), p.cpu.toFixed(0) + "%", page.gb(p.memoryGB),
                                Format.has(p.gpuPercent) ? Math.round(p.gpuPercent) + "%" : "—", Format.has(p.gpuMemoryGB) ? page.gb(p.gpuMemoryGB) : "—",
                                Format.has(p.swapGB) ? page.gb(p.swapGB) : "—", Format.has(p.readMBs) ? page.rate(p.readMBs) : "—"]
                    })
                }
            }
        }

        // What the machine is.
        Card {
            Layout.fillWidth: true
            visible: page.live
            ColumnLayout {
                width: parent.width; spacing: 10
                Label { text: "Machine"; font.bold: true; font.pixelSize: Look.px(14) }
                GridLayout {
                    Layout.fillWidth: true
                    columns: Math.max(1, Math.floor((page.columnWidth - 40) / 250))
                    columnSpacing: 20; rowSpacing: 10
                    Repeater {
                        model: [
                            { title: "Name", value: page.report ? page.report.name : "" },
                            { title: "Model", value: page.info.model || "" },
                            { title: "Processor", value: page.info.chip || "" },
                            { title: "Cores", value: page.info.cores ? page.info.cores + (page.info.performanceCores ? " (" + page.info.performanceCores + "P + " + page.info.efficiencyCores + "E)" : "") : "" },
                            { title: "Memory", value: page.info.memoryTotalGB ? page.gb(page.info.memoryTotalGB) : "" },
                            { title: "Graphics", value: (page.info.gpuName || "") + (page.info.gpuMemoryTotalGB ? " · " + page.gb(page.info.gpuMemoryTotalGB) : "") + (page.info.gpuName && page.info.gpuCores ? " · " + page.info.gpuCores + " cores" : "") },
                            { title: "System", value: page.info.os || "" },
                            { title: "Up Since", value: page.info.bootedAt ? new Date(Date.parse(page.info.bootedAt)).toLocaleString(Qt.locale(), Locale.ShortFormat) : "" },
                            { title: "Battery", value: page.info.battery ? Math.round(page.info.battery.percent) + "%" + (page.info.battery.charging ? ", charging" : page.info.battery.pluggedIn ? ", plugged in" : ", on battery") : "" },
                            { title: "Address", value: page.serverId === "here" ? "" : page.serverId }
                        ].filter(function (row) { return row.value !== "" })
                        Column {
                            Layout.fillWidth: true; spacing: 2
                            Label { text: modelData.title; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                            Label { width: parent.width; text: modelData.value; font.pixelSize: Look.px(12); elide: Text.ElideRight }
                        }
                    }
                }
            }
        }
    }
}
