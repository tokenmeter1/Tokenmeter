import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "TokenFlow.js" as TokenFlowJs
import "Look"

// The session X-ray: sessions found lately (`GET /xray`), from a coding agent's own session id, the engine's
// conversation id, or quiet time; and the one picked told as a story (`GET /xray/session`): where the time went
// (the model, tools, waiting for you), how the context grew, what went wrong, and each task's time and energy.
// The same as the Mac app's Sessions page.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    property bool active: false
    // How far back the list goes: the range picked last, here or on another history page that offers it
    // (Backend.ranges). A tool call opened from the Tools view may widen it past these for that visit.
    readonly property var rangeDays: ({ today: 1, last3Days: 3, last7Days: 7, days14: 14 })
    property real days: backend ? rangeDays[backend.rangeFor("sessions", Object.keys(rangeDays), "today")] : 1
    function followRange() { days = Qt.binding(function () { return rangeDays[backend.rangeFor("sessions", Object.keys(rangeDays), "today")] }) }
    function pickDays(range) { backend.setRange("sessions", range); followRange() }
    Connections { target: page.backend; function onRangesChanged() { page.followRange() } }
    property var list: null
    property string picked: ""
    property var story: null
    // Tasks that started alike, compared by the model that answered them (`GET /xray/compare`).
    property var compare: null
    property var comparePick: null
    function loadCompare() {
        var pick = page.comparePick
        var query = "/xray/compare?machine=" + encodeURIComponent(backend.machineScope) + "&days=7"
        if (pick) query += "&a=" + encodeURIComponent(pick.a) + "&b=" + encodeURIComponent(pick.b) + "&key=" + encodeURIComponent(pick.key || "")
        backend.get(query, function (answer) { page.compare = answer })
    }
    function figure(key, value) {
        if (!Format.has(value)) return "—"
        if (key === "turns" || key === "retries") return value.toFixed(1)
        if (key === "toolAnswers") return page.tokens(value)
        if (key === "energy") return page.energy(value)
        return page.seconds(value)
    }

    // A task the Doctor linked to ({ session, start, end, number }): its session is picked once the list comes.
    property var asked: null
    function ask(link) {
        asked = link
        // From Agents Live: open the trace of the task holding that call.
        if (link.trace) { traceAsked = link.number || 0; traceAskedAt = link.start; view = "sessions" }
        load()
    }
    property string traceAskedAt: ""
    // The session of `sessions` the linked task falls in: the link's session, its span overlapping the task's.
    function holding(sessions, link) {
        var from = new Date(link.start).getTime(), to = new Date(link.end).getTime()
        var found = sessions.find(function (s) {
            return s.id.indexOf(link.session + "|") === 0 && new Date(s.start).getTime() <= to + 1000 && new Date(s.end).getTime() >= from - 1000
        })
        return found ? found.id : ""
    }

    function load() {
        loadCompare()
        backend.get("/xray?machine=" + encodeURIComponent(backend.machineScope) + "&days=" + days, function (answer) {
            page.list = answer
            var sessions = answer ? answer.sessions || [] : []
            var linked = page.asked ? page.holding(sessions, page.asked) : ""
            page.asked = null
            if (linked) page.pick(linked)
            // In a drill, its slow task's session.
            else if (page.backend.drill && sessions.some(function (s) { return s.id.indexOf(page.backend.drill.session) >= 0 }))
                page.pick(sessions.filter(function (s) { return s.id.indexOf(page.backend.drill.session) >= 0 })[0].id)
            else if (sessions.length > 0 && !sessions.some(function (s) { return s.id === page.picked })) page.pick(sessions[0].id)
            else if (sessions.length === 0) { page.picked = ""; page.story = null }
            else if (page.picked) page.pick(page.picked)
        })
    }
    function pick(id) {
        if (id !== picked) openTraces = []
        picked = id
        backend.get("/xray/session?machine=" + encodeURIComponent(backend.machineScope) + "&id=" + encodeURIComponent(id), function (answer) {
            if (page.picked !== id) return
            page.story = answer
            if (page.traceAsked <= 0 && page.traceAskedAt) {
                var at = new Date(page.traceAskedAt).getTime()
                var holding = (answer.tasks || []).filter(function (t) { return new Date(t.start).getTime() - 1000 <= at && at <= new Date(t.end).getTime() + 2000 })
                // A call still running lies past its task's last request: the last task begun before it.
                if (!holding.length) holding = (answer.tasks || []).filter(function (t) { return new Date(t.start).getTime() - 1000 <= at })
                if (holding.length) page.traceAsked = holding[holding.length - 1].id
                page.traceAskedAt = ""
            }
            if (page.traceAsked > 0) {
                var asked = page.traceAsked
                page.openTraces = [asked]
                page.traceAsked = 0
                if (!page.waits().some(function (t) { return t.id === asked })) page.allWaits = true
                // Down to where the wait went, where the trace opens.
                page.scrollToWaits = true
            }
        })
    }
    onActiveChanged: if (active) load()
    onDaysChanged: load()
    Connections {
        target: page.backend
        function onMachineScopeChanged() { page.picked = ""; page.story = null; page.openTraces = []; page.load() }
        // A drill's sessions are its own recording's (Backend.drillPath), and back to this machine's after it.
        function onDrillChanged() { page.picked = ""; page.story = null; page.openPart = ""; page.openTraces = []; page.load() }
    }
    Component.onCompleted: load()
    Timer { interval: page.list && page.list.reading === true ? 3000 : 30000; running: page.active; repeat: true; onTriggered: page.load() }

    // Where an MCP server runs, for a person.
    function runsOn(place) {
        if (!place) return "—"
        switch (place.kind) {
        case "here": return place.machine + " (this machine)"
        case "member": return place.machine
        case "elsewhere": return place.machine + " (in no mesh)"
        case "outside": return place.machine + " (outside the mesh)"
        default: return "not in the agent's list"
        }
    }
    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 60) return (value < 10 ? value.toFixed(1) : Math.round(value)) + " s"
        if (value < 3600) return Math.floor(value / 60) + " min " + Math.round(value % 60) + " s"
        return Math.floor(value / 3600) + " h " + Math.round(value % 3600 / 60) + " min"
    }
    function clock(iso) {
        var d = new Date(iso)
        function two(n) { return (n < 10 ? "0" : "") + n }
        return two(d.getHours()) + ":" + two(d.getMinutes())
    }
    function when(iso) {
        var d = new Date(iso), now = new Date()
        return (d.toDateString() === now.toDateString() ? "Today" : d.toLocaleDateString(Qt.locale(), "d MMM")) + " " + clock(iso)
    }
    function energy(wh) { return Format.has(wh) ? (wh < 0.001 ? "<1 mWh" : wh < 1 ? (wh * 1000).toFixed(0) + " mWh" : wh.toFixed(2) + " Wh") : "—" }
    function tokens(n) { return Format.has(n) ? Format.compactTokens(n) : "—" }
    readonly property var lanes: [
        { key: "modelSeconds", label: "Model", color: page.tones.violet },
        { key: "toolSeconds", label: "Tools", color: page.tones.blue },
        { key: "idleSeconds", label: "Waiting for you", color: page.tones.grey },
        { key: "otherSeconds", label: "Can't tell", color: page.tones.greySoft }
    ]
    readonly property var gapColors: ({ tool: page.tones.blue, idle: page.tones.grey, unknown: page.tones.greySoft })
    // Where a task's wait went (`breakdown`): the part a colour stands for, and the part opened to its evidence.
    readonly property var waitColors: ({ model: page.tones.violet, server: page.tones.blue, transfer: page.tones.teal, way: page.tones.sky, before: page.tones.amber,
                                         proxy: page.tones.lilac, reporter: page.tones.slate, inferred: page.tones.greySoft, unseen: page.tones.grey })
    property string openPart: ""
    // Tasks whose "Where the Tokens Went" is unfolded.
    property var openTokens: []
    property bool allWaits: false
    // The tasks whose trace is open, by number.
    property var openTraces: []
    // "sessions", or "tools": each tool's calls across sessions (`ToolStats`).
    property string view: "sessions"
    // A call picked in the Tools view: its task's trace opens once its session is read.
    property int traceAsked: 0
    property bool scrollToWaits: false
    Timer {
        interval: 300; running: page.scrollToWaits
        onTriggered: {
            page.scrollToWaits = false
            if (waitCard.visible) page.contentY = Math.max(0, Math.min(page.contentHeight - page.height, column.y + waitCard.y - 12))
        }
    }
    function openCall(ref) {
        var parts = ref.session.split("|")
        parts.pop()
        page.view = "sessions"
        page.traceAsked = ref.task
        var end = new Date(new Date(ref.start).getTime() + ref.seconds * 1000).toISOString()
        if (page.days < toolStats.days) page.days = toolStats.days
        page.ask({ session: parts.join("|"), start: ref.start, end: end, number: ref.task })
    }
    // The tasks with a breakdown, the slowest first: the five slowest unless all are asked for.
    function waits() {
        var tasks = (page.story ? page.story.tasks : []).filter(function (t) { return t.breakdown })
        tasks.sort(function (a, b) { return b.breakdown.seconds - a.breakdown.seconds })
        return page.allWaits ? tasks : tasks.slice(0, 5)
    }
    readonly property var markColors: ({ error: page.tones.red, retry: page.tones.amber, switch: page.tones.pink, compaction: page.tones.indigo })
    readonly property var modelColors: [page.tones.violet, page.tones.lilac, page.tones.indigo, page.tones.rose, page.tones.slate]
    function sourceLabel(source) { return source === "agent" ? "Agent" : source === "engine" ? "Engine" : source === "mcp" ? "MCP Proxy" : "Guessed" }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                spacing: 2
                Layout.fillWidth: true
                Label { text: "Sessions"; font.pixelSize: Look.px(26); font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "Each run of requests told as a story: where the time went, how the context grew, what went wrong, and what each task took from your prompt to the final answer."
                }
            }
            Repeater {
                model: [{ key: "sessions", label: "Sessions" }, { key: "tools", label: "Tools" }]
                Button {
                    objectName: "sessionsView_" + modelData.key
                    text: modelData.label; font.pixelSize: Look.px(12)
                    checkable: true; checked: page.view === modelData.key
                    onClicked: page.view = modelData.key
                }
            }
            MachinePicker { backend: page.backend }
        }

        Card {
            Layout.fillWidth: true
            visible: page.list !== null && !!page.list.hint
            accent: page.tones.blue
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: page.list && page.list.hint ? page.list.hint : "" }
        }

        ToolStats {
            id: toolStats
            Layout.fillWidth: true
            visible: page.view === "tools"
            backend: page.backend
            active: page.active && page.view === "tools"
            onOpenCall: function (ref) { page.openCall(ref) }
        }

        Card {
            objectName: "figure:sessions.list"
            visible: page.view === "sessions"
            Layout.fillWidth: true
            ColumnLayout {
                width: parent.width; spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Recent Sessions"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Repeater {
                        model: [{ days: 1, label: "Today", range: "today" }, { days: 3, label: "3 Days", range: "last3Days" }, { days: 7, label: "7 Days", range: "last7Days" }, { days: 14, label: "14 Days", range: "days14" }]
                        Button {
                            text: modelData.label; flat: true; font.pixelSize: Look.px(12)
                            checkable: true; checked: Math.abs(page.days - modelData.days) < 0.001
                            onClicked: page.pickDays(modelData.range)
                        }
                    }
                }
                // The first answer of a long history takes the service a few seconds, on a line of its own: the
                // other pages and the live figures go on meanwhile.
                Label {
                    visible: page.list === null || page.list.reading === true
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    text: page.list === null ? "Reading your sessions…" : "Reading history: the service is still reading what it has saved, and earlier sessions appear as it does."
                }
                EmptyState {
                    Layout.fillWidth: true; big: false
                    visible: page.list !== null && page.list.reading !== true && (page.list.sessions || []).length === 0
                    backend: page.backend; name: "sessions"
                    fallbackText: "No requests in this time."
                }
                RowLayout {
                    Layout.fillWidth: true; Layout.leftMargin: 8; Layout.rightMargin: 8; spacing: 12
                    visible: page.list !== null && (page.list.sessions || []).length > 0
                    Label { text: "Started"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 110 }
                    Label { text: "Session"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.fillWidth: true }
                    Label { text: "Where the time went"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 180 }
                    Label { text: "Tasks"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 50; horizontalAlignment: Text.AlignRight }
                    Label { text: "Peak Context"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 80; horizontalAlignment: Text.AlignRight }
                    Label { text: "Energy"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 70; horizontalAlignment: Text.AlignRight }
                }
                Repeater {
                    model: page.list ? page.list.sessions || [] : []
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 34; radius: 6
                        color: modelData.id === page.picked ? Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.18)
                             : hover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                        HoverHandler { id: hover }
                        TapHandler { onTapped: page.pick(modelData.id) }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 12
                            Label { text: page.when(modelData.start); font.pixelSize: Look.px(12); Layout.preferredWidth: 110 }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 6
                                Label {
                                    text: modelData.name + (modelData.project ? " · " + modelData.project : "")
                                    font.pixelSize: Look.px(12); elide: Text.ElideRight; Layout.fillWidth: true
                                }
                                Label {
                                    text: page.sourceLabel(modelData.source); font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
                                    ToolTip.text: modelData.source === "agent" ? "Found by the agent's own session id" : modelData.source === "engine"
                                                  ? "Found by the engine's conversation id" : modelData.source === "mcp"
                                                  ? "Seen only through the MCP Proxy: tool calls, no model requests" : "Guessed from quiet time between requests"
                                    ToolTip.visible: srcHover.hovered
                                    HoverHandler { id: srcHover }
                                }
                            }
                            // The session's time, model against tools against you.
                            Row {
                                id: share
                                Layout.preferredWidth: 180; height: 10
                                readonly property var session: modelData
                                readonly property real whole: session.modelSeconds + session.toolSeconds + session.idleSeconds + session.otherSeconds
                                Repeater {
                                    model: page.lanes
                                    Rectangle {
                                        height: 10
                                        width: share.whole > 0 ? 180 * share.session[modelData.key] / share.whole : 0
                                        color: modelData.color
                                    }
                                }
                            }
                            Label { text: modelData.knowsStops ? modelData.finishedTasks + "/" + modelData.tasks : String(modelData.tasks); font.pixelSize: Look.px(12); Layout.preferredWidth: 50; horizontalAlignment: Text.AlignRight }
                            Label { text: page.tokens(modelData.peakContext); font.pixelSize: Look.px(12); Layout.preferredWidth: 80; horizontalAlignment: Text.AlignRight }
                            Label { text: page.energy(modelData.energyWh); font.pixelSize: Look.px(12); Layout.preferredWidth: 70; horizontalAlignment: Text.AlignRight }
                        }
                    }
                }
            }
        }

        // The session picked.
        GridLayout {
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null)
            columns: 4; columnSpacing: 14; rowSpacing: 14
            Repeater {
                model: page.story ? [
                    { title: "Wall Time", value: page.seconds((new Date(page.story.session.end) - new Date(page.story.session.start)) / 1000) },
                    { title: "Model", value: page.seconds(page.story.session.modelSeconds), tint: page.tones.violet },
                    { title: page.story.session.toolsMeasured ? "Tools (reported)" : "Tools (inferred)", value: page.seconds(page.story.session.toolSeconds), tint: page.tones.blue },
                    { title: "Waiting for You", value: page.seconds(page.story.session.idleSeconds) },
                    { title: page.story.session.knowsStops ? "Tasks Finished" : "Tasks", value: page.story.session.knowsStops ? page.story.session.finishedTasks + " of " + page.story.session.tasks : String(page.story.session.tasks) },
                    { title: "Peak Context", value: page.tokens(page.story.session.peakContext) + " tokens" },
                    { title: "Prompt from Cache", value: page.story.session.prompt > 0 ? Math.round(page.story.session.cached / page.story.session.prompt * 100) + "%" : "—" },
                    { title: "Energy", value: page.energy(page.story.session.energyWh) }
                ] : []
                Card {
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    Column {
                        width: parent.width; spacing: 4
                        objectName: "figure:" + (modelData.title === "Model" ? "sessions.model" : modelData.title.indexOf("Tools") === 0 ? "sessions.toolTime" : modelData.title === "Waiting for You" ? "sessions.idle" : modelData.title === "Peak Context" ? "sessions.context" : "sessions.session")
                        Label { text: modelData.title; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Label { text: modelData.value; font.pixelSize: Look.px(18); font.bold: true; color: modelData.tint || palette.text }
                    }
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null)
            Column {
                width: parent.width; spacing: 10
                Label { text: "Timeline"; font.bold: true }
                Item {
                    id: timeline
                    width: parent.width; height: 210
                    readonly property var calls: page.story ? page.story.calls : []
                    readonly property real from: page.story ? new Date(page.story.session.start).getTime() : 0
                    readonly property real to: page.story ? Math.max(from + 1000, new Date(page.story.session.end).getTime()) : 1
                    readonly property int pad: 54
                    function xOf(iso) { return pad + (width - pad - 8) * (new Date(iso).getTime() - from) / (to - from) }
                    Canvas {
                        id: canvas
                        anchors.fill: parent
                        property color ink: palette.text
                        Connections { target: page; function onStoryChanged() { canvas.requestPaint() } }
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d")
                            ctx.reset()
                            if (!page.story) return
                            var story = page.story, w = width - timeline.pad - 8
                            ctx.font = "10px sans-serif"
                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
                            ctx.textAlign = "right"
                            ctx.fillText("Requests", timeline.pad - 6, 22)
                            ctx.fillText("Context", timeline.pad - 6, 120)
                            // The gaps: tools, you, can't tell.
                            for (var g = 0; g < story.gaps.length; g++) {
                                var gap = story.gaps[g]
                                var gx = timeline.xOf(gap.start), gw = Math.max(1, timeline.xOf(gap.end) - gx)
                                ctx.fillStyle = page.gapColors[gap.kind] || page.tones.greySoft
                                ctx.globalAlpha = 0.55
                                ctx.fillRect(gx, 14, gw, 12)
                            }
                            ctx.globalAlpha = 1
                            // The requests, coloured by model.
                            var models = story.session.models
                            for (var c = 0; c < story.calls.length; c++) {
                                var call = story.calls[c]
                                var cx = timeline.xOf(call.start), cw = Math.max(2, timeline.xOf(call.end) - cx)
                                ctx.fillStyle = page.modelColors[Math.max(0, models.indexOf(call.model)) % page.modelColors.length]
                                ctx.fillRect(cx, 10, cw, 20)
                            }
                            // The tools the agent reported running, over the gaps they filled.
                            var tools = story.tools || []
                            for (var r = 0; r < tools.length; r++) {
                                var run = tools[r]
                                var rx = timeline.xOf(run.start), rw = Math.max(2, timeline.xOf(run.end) - rx)
                                ctx.fillStyle = run.ok ? page.tones.blue : page.tones.red
                                ctx.fillRect(rx, 12, rw, 16)
                            }
                            // Tasks as brackets under the lane.
                            ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.45)
                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.6)
                            ctx.textAlign = "left"
                            for (var t = 0; t < story.tasks.length; t++) {
                                var task = story.tasks[t]
                                var tx = timeline.xOf(task.start), tw = Math.max(2, timeline.xOf(task.end) - tx)
                                ctx.beginPath(); ctx.moveTo(tx + 0.5, 34); ctx.lineTo(tx + 0.5, 40); ctx.lineTo(tx + tw - 0.5, 40); ctx.lineTo(tx + tw - 0.5, 34); ctx.stroke()
                                if (tw > 16) ctx.fillText((task.finished === false ? "…" : "") + task.id, tx + 2, 52)
                            }
                            // Context: prompt tokens per request, with the cached part lighter.
                            var peak = Math.max(1, story.session.peakContext), top = 66, h = 110
                            ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.1)
                            ctx.beginPath(); ctx.moveTo(timeline.pad, top + h + 0.5); ctx.lineTo(timeline.pad + w, top + h + 0.5); ctx.stroke()
                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
                            ctx.textAlign = "right"
                            ctx.fillText(page.tokens(peak), timeline.pad - 6, top + 8)
                            for (var p = 0; p < story.calls.length; p++) {
                                var item = story.calls[p]
                                var px = timeline.xOf(item.start), pw = Math.max(2, timeline.xOf(item.end) - px)
                                var ph = h * item.prompt / peak, ch = h * item.cached / peak
                                ctx.fillStyle = page.tones.blue
                                ctx.globalAlpha = 0.85
                                ctx.fillRect(px, top + h - ph, pw, ph - ch)
                                ctx.globalAlpha = 0.3
                                ctx.fillRect(px, top + h - ch, pw, ch)
                            }
                            ctx.globalAlpha = 1
                            // What happened.
                            for (var m = 0; m < story.marks.length; m++) {
                                var mark = story.marks[m], mx = Math.round(timeline.xOf(mark.time)) + 0.5
                                ctx.strokeStyle = page.markColors[mark.kind] || "#888"
                                ctx.setLineDash([3, 3])
                                ctx.beginPath(); ctx.moveTo(mx, 6); ctx.lineTo(mx, top + h); ctx.stroke()
                                ctx.setLineDash([])
                            }
                            // Clock under it.
                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
                            ctx.textAlign = "center"
                            for (var k = 0; k <= 4; k++) {
                                var at = new Date(timeline.from + (timeline.to - timeline.from) * k / 4)
                                ctx.textAlign = k === 0 ? "left" : k === 4 ? "right" : "center"
                                ctx.fillText(page.clock(at.toISOString()), timeline.pad + w * k / 4, height - 4)
                            }
                        }
                    }
                    MouseArea {
                        id: hoverArea
                        anchors.fill: parent; hoverEnabled: true
                        property var call: null
                        onPositionChanged: function (mouse) {
                            var found = null
                            for (var i = 0; i < timeline.calls.length; i++) {
                                var c = timeline.calls[i], x0 = timeline.xOf(c.start), x1 = Math.max(x0 + 3, timeline.xOf(c.end))
                                if (mouse.x >= x0 - 2 && mouse.x <= x1 + 2) { found = c; break }
                            }
                            call = found
                        }
                        onExited: call = null
                        // In a drill, a reply's first token can be pinned as the evidence.
                        cursorShape: page.backend.drill !== null && call !== null ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (page.backend.drill !== null && call !== null && Format.has(call.firstToken))
                            page.backend.pin("call.firstToken", "The reply at " + page.clock(call.start) + ": first token after " + page.seconds(call.firstToken))
                    }
                    ToolTip {
                        visible: hoverArea.call !== null
                        readonly property var c: hoverArea.call
                        text: !c ? "" : page.clock(c.start) + "  " + c.model + "\n" + page.seconds((new Date(c.end) - new Date(c.start)) / 1000)
                              + " (" + c.evidence + "), first token " + page.seconds(c.firstToken)
                              + "\n" + page.tokens(c.prompt) + " prompt (" + page.tokens(c.cached) + " cached) → " + page.tokens(c.output)
                              + (c.stop ? "\nStopped: " + c.stop : "") + (c.error ? "\nError: " + c.error : "")
                              + (Format.has(c.energyWh) ? "\n" + page.energy(c.energyWh) + " above idle" : "")
                    }
                }
                Flow {
                    width: parent.width; spacing: 14
                    Repeater {
                        model: page.story ? page.story.session.models : []
                        Row {
                            spacing: 5
                            Rectangle { width: 10; height: 10; radius: 2; color: page.modelColors[index % page.modelColors.length]; anchors.verticalCenter: parent.verticalCenter }
                            Label { text: modelData; font.pixelSize: Look.px(11) }
                        }
                    }
                    Repeater {
                        model: [{ k: "tool", l: page.story && page.story.session.toolsMeasured ? "Tool time" : "Tool running" },
                                { k: "idle", l: "Waiting for you" }, { k: "unknown", l: "Can't tell" }]
                        Row {
                            spacing: 5
                            Rectangle { width: 10; height: 10; radius: 2; color: page.gapColors[modelData.k]; opacity: 0.55; anchors.verticalCenter: parent.verticalCenter }
                            Label { text: modelData.l; font.pixelSize: Look.px(11) }
                        }
                    }
                    Row {
                        spacing: 5; visible: page.story !== null && page.story.session.toolsMeasured
                        Rectangle { width: 10; height: 10; radius: 2; color: page.tones.blue; anchors.verticalCenter: parent.verticalCenter }
                        Label { text: "A tool's run (failed in red)"; font.pixelSize: Look.px(11) }
                    }
                    Row {
                        spacing: 5
                        Rectangle { width: 10; height: 10; radius: 2; color: page.tones.blue; opacity: 0.3; anchors.verticalCenter: parent.verticalCenter }
                        Label { text: "Prompt from cache"; font.pixelSize: Look.px(11) }
                    }
                }
                // What happened, newest first: at most the 200 most recent, about 20 rows showing and a scroll bar for the rest,
                // so a long session doesn't stretch the page.
                Label {
                    visible: events.total > 0; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: events.total > events.cap ? "Latest " + events.cap + " of " + events.total + " events, newest first"
                        : events.total + (events.total === 1 ? " event" : " events") + ", newest first"
                }
                Rectangle {
                    width: parent.width
                    height: events.height + 12
                    visible: events.count > 0
                    radius: 6
                    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.03)
                    border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                    ListView {
                        id: events
                        readonly property int cap: 200
                        readonly property int shown: 20
                        readonly property int rowHeight: 18
                        readonly property int total: page.story ? page.story.marks.length : 0
                        readonly property bool scrolls: count > shown
                        x: 10; y: 6
                        width: parent.width - 14
                        height: Math.min(count, shown) * rowHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: page.story ? page.story.marks.slice(-cap).reverse() : []
                        ScrollBar.vertical: ScrollBar {
                            policy: events.scrolls ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                            contentItem: Rectangle {
                                implicitWidth: 6; radius: 3
                                color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, parent.pressed ? 0.6 : parent.hovered ? 0.45 : 0.3)
                            }
                            background: Item {}
                        }
                        delegate: Label {
                            width: events.width - (events.scrolls ? 14 : 0); height: events.rowHeight
                            verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight; font.pixelSize: Look.px(11)
                            color: page.markColors[modelData.kind] || palette.text
                            text: page.clock(modelData.time) + "  " + modelData.detail
                            ToolTip.text: text; ToolTip.visible: truncated && rowHover.hovered; ToolTip.delay: 400
                            HoverHandler { id: rowHover }
                        }
                    }
                }
            }
        }

        // Where each task's wait went, the slowest first: one sentence, a strip whose parts add up to the task, who was
        // watching, and each part opening the evidence it was worked out from.
        Card {
            objectName: "figure:sessions.wait"
            id: waitCard
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null && page.waits().length > 0)
            Column {
                width: parent.width; spacing: 12
                Label { text: "Where the Wait Went"; font.bold: true }
                Repeater {
                    model: page.waits()
                    Column {
                        id: waitRow
                        readonly property var task: modelData
                        readonly property var wait: modelData.breakdown
                        width: parent.width; spacing: 5
                        Label {
                            width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(13)
                            text: "Task " + waitRow.task.id + " · " + page.when(waitRow.task.start) + ". " + waitRow.wait.sentence
                        }
                        Row {
                            id: strip
                            width: parent.width; height: 16; spacing: 1
                            Repeater {
                                model: waitRow.wait.parts
                                Rectangle {
                                    readonly property string partKey: waitRow.task.id + ":" + modelData.key
                                    objectName: "waitPart_" + modelData.key
                                    // In a drill a part is also a figure to pin as the evidence (Drills.anchor).
                                    readonly property bool pinnedHere: page.backend.pinned("waitPart." + modelData.key) && page.backend.drillPin.label.indexOf("Task " + waitRow.task.id + ":") === 0
                                    width: Math.max(3, (strip.width - (waitRow.wait.parts.length - 1)) * modelData.seconds / Math.max(0.001, waitRow.wait.seconds))
                                    height: strip.height; radius: 3
                                    color: page.waitColors[modelData.key] || page.tones.grey
                                    opacity: page.openPart.indexOf(waitRow.task.id + ":") !== 0 || page.openPart === partKey ? 1 : 0.45
                                    border.width: pinnedHere ? 3 : page.openPart === partKey ? 2 : 0
                                    border.color: pinnedHere ? page.tones.violet : palette.text
                                    ToolTip.text: modelData.label + ": " + page.seconds(modelData.seconds)
                                                  + (page.backend.drill !== null ? " · click for the evidence and to pin it" : " · click for the evidence")
                                    ToolTip.visible: partHover.hovered; ToolTip.delay: 300
                                    HoverHandler { id: partHover; cursorShape: Qt.PointingHandCursor }
                                    TapHandler {
                                        onTapped: {
                                            page.openPart = page.openPart === parent.partKey ? "" : parent.partKey
                                            if (page.backend.drill !== null)
                                                page.backend.pin("waitPart." + modelData.key, "Task " + waitRow.task.id + ": " + modelData.label + " " + page.seconds(modelData.seconds))
                                        }
                                    }
                                }
                            }
                        }
                        Flow {
                            width: parent.width; spacing: 12
                            Repeater {
                                model: waitRow.wait.parts
                                Row {
                                    spacing: 5
                                    Rectangle { width: 9; height: 9; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: page.waitColors[modelData.key] || page.tones.grey }
                                    Label {
                                        font.pixelSize: Look.px(11); opacity: Look.dim(0.75); font.underline: partLink.hovered
                                        text: modelData.label + " " + page.seconds(modelData.seconds)
                                        HoverHandler { id: partLink; cursorShape: Qt.PointingHandCursor }
                                        TapHandler { onTapped: { var id = waitRow.task.id + ":" + modelData.key; page.openPart = page.openPart === id ? "" : id } }
                                    }
                                }
                            }
                        }
                        Label {
                            width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                            text: waitRow.wait.watching + (waitRow.wait.missing ? " " + waitRow.wait.missing : "")
                        }
                        // The receipt: turns, retries, time on failed attempts, what ran alongside, tokens, tool bytes and
                        // energy by meter, each line opening the rows it was worked out from.
                        Repeater {
                            model: waitRow.task.receipt ? waitRow.task.receipt.lines : []
                            Column {
                                id: receiptLine
                                readonly property string lineKey: waitRow.task.id + ":r:" + modelData.key + ":" + index
                                readonly property bool opens: modelData.evidence.length > 0
                                width: parent.width; spacing: 2
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                                    font.underline: receiptLine.opens && lineLink.hovered
                                    text: "<b>" + modelData.label + "</b>  " + modelData.text + (receiptLine.opens ? (page.openPart === receiptLine.lineKey ? "  ▾" : "  ›") : "")
                                    textFormat: Text.StyledText
                                    HoverHandler { id: lineLink; enabled: receiptLine.opens; cursorShape: Qt.PointingHandCursor }
                                    TapHandler { enabled: receiptLine.opens; onTapped: page.openPart = page.openPart === receiptLine.lineKey ? "" : receiptLine.lineKey }
                                }
                                Repeater {
                                    model: page.openPart === receiptLine.lineKey ? modelData.evidence : []
                                    Label { x: 12; width: receiptLine.width - 12; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.8); text: modelData }
                                }
                            }
                        }
                        // Where the tokens went: one sentence, then (folded) the flow and each band opening its rows.
                        Column {
                            id: tokenFold
                            readonly property var flow: waitRow.task.tokens || null
                            readonly property string foldKey: waitRow.task.id + ":tokens"
                            readonly property bool shown: page.openTokens.indexOf(foldKey) >= 0
                            visible: flow !== null
                            width: parent.width; spacing: 4
                            Label {
                                objectName: "tokenFold"
                                font.pixelSize: Look.px(12); font.bold: true; font.underline: foldLink.hovered
                                text: (tokenFold.shown ? "▾ " : "› ") + "Where the Tokens Went"
                                HoverHandler { id: foldLink; cursorShape: Qt.PointingHandCursor }
                                TapHandler {
                                    onTapped: page.openTokens = tokenFold.shown
                                        ? page.openTokens.filter(function (k) { return k !== tokenFold.foldKey })
                                        : page.openTokens.concat([tokenFold.foldKey])
                                }
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                                text: tokenFold.flow ? tokenFold.flow.sentence : ""
                            }
                            TokenFlowChart {
                                visible: tokenFold.shown
                                width: parent.width; height: visible ? 230 : 0
                                flow: tokenFold.shown ? tokenFold.flow : null
                            }
                            Repeater {
                                model: tokenFold.shown && tokenFold.flow ? tokenFold.flow.inputs.concat(tokenFold.flow.reads, tokenFold.flow.outputs, tokenFold.flow.waste) : []
                                Column {
                                    id: bandLine
                                    readonly property string lineKey: waitRow.task.id + ":t:" + modelData.key
                                    readonly property bool opens: modelData.evidence.length > 0
                                    width: tokenFold.width; spacing: 2
                                    Row {
                                        spacing: 6
                                        Rectangle { width: 9; height: 9; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: page.tones[TokenFlowJs.colorKey(modelData.key)] || page.tones.slate }
                                        Label {
                                            width: bandLine.width - 15; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                                            font.underline: bandLine.opens && bandLink.hovered
                                            textFormat: Text.StyledText
                                            text: "<b>" + modelData.label + "</b>  " + TokenFlowJs.tokens(modelData.tokens)
                                                  + (modelData.seconds >= 0.05 ? ", about " + page.seconds(modelData.seconds) + " of reading" : "")
                                                  + " · " + modelData.witness + (modelData.estimated ? " · estimated" : "")
                                                  + (bandLine.opens ? (page.openPart === bandLine.lineKey ? "  ▾" : "  ›") : "")
                                            HoverHandler { id: bandLink; enabled: bandLine.opens; cursorShape: Qt.PointingHandCursor }
                                            TapHandler { enabled: bandLine.opens; onTapped: page.openPart = page.openPart === bandLine.lineKey ? "" : bandLine.lineKey }
                                        }
                                    }
                                    Repeater {
                                        model: page.openPart === bandLine.lineKey ? modelData.evidence : []
                                        Label { x: 15; width: bandLine.width - 15; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.8); text: modelData }
                                    }
                                }
                            }
                            Repeater {
                                model: tokenFold.shown && tokenFold.flow ? tokenFold.flow.notes : []
                                Label { width: tokenFold.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: modelData }
                            }
                            Label {
                                visible: tokenFold.shown
                                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                                text: "Inputs and reads each add up to every prompt token read; outputs and what was thrown away to every token written. Estimated bands (hatched) are inferred: tool answers from how the prompt grew, a lost cache from a prompt that grew but found less than half of it cached, an output split from the streamed pieces. Seconds are each call's wait for its first token, shared over the tokens it read new."
                            }
                        }
                        // The task as its agent loop ran it: steps, the tools each asked for, subagents and the time not seen.
                        Label {
                            objectName: "traceToggle_" + waitRow.task.id
                            readonly property bool open: page.openTraces.indexOf(waitRow.task.id) >= 0
                            font.pixelSize: Look.px(12); font.bold: true; color: page.tones.blue
                            font.underline: traceLink.hovered
                            text: (open ? "▾ " : "› ") + "Trace"
                            HoverHandler { id: traceLink; cursorShape: Qt.PointingHandCursor }
                            TapHandler {
                                onTapped: {
                                    var open = page.openTraces.slice(), at = open.indexOf(waitRow.task.id)
                                    if (at >= 0) open.splice(at, 1); else open.push(waitRow.task.id)
                                    page.openTraces = open
                                }
                            }
                        }
                        Loader {
                            width: parent.width
                            active: page.openTraces.indexOf(waitRow.task.id) >= 0 && page.story !== null
                            visible: active
                            sourceComponent: AgentTrace {
                                width: parent ? parent.width : 0
                                backend: page.backend
                                session: page.story ? page.story.session.id : ""
                                task: waitRow.task.id
                            }
                        }
                        Rectangle {
                            readonly property var part: waitRow.wait.parts.filter(function (p) { return page.openPart === waitRow.task.id + ":" + p.key })[0]
                            visible: part !== undefined
                            width: parent.width; height: visible ? evidence.height + 12 : 0
                            radius: 6
                            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.03)
                            border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                            Column {
                                id: evidence
                                x: 10; y: 6; width: parent.width - 20; spacing: 3
                                Label { font.bold: true; font.pixelSize: Look.px(11); text: parent.parent.part ? parent.parent.part.label + ", " + page.seconds(parent.parent.part.seconds) : "" }
                                Repeater {
                                    model: parent.parent.part ? parent.parent.part.evidence : []
                                    Label { width: evidence.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.8); text: modelData }
                                }
                            }
                        }
                    }
                }
                Button {
                    readonly property int count: (page.story ? page.story.tasks : []).filter(function (t) { return t.breakdown }).length
                    visible: count > 5
                    text: page.allWaits ? "Show the Five Slowest" : "Show All " + count + " Tasks"
                    onClicked: page.allWaits = !page.allWaits
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Each second of a task counts once: the model's when a request was running, else a tool's when a call was running, else not seen. A call the agent's reporter sent is reporter-confirmed; one an MCP Proxy timed is proxy-observed, and with a proxy on the server's machine too its time splits into the server and the way there and back. Where the proxy noted when the answer began, the answer coming back is its own part: a slow tool or a large answer. Click a part for what it was worked out from."
                }
            }
        }

        // Tasks that started alike (the agent, the project, the prompt's length, the context and the first tool),
        // compared by the model that answered them: how long you waited, and whether it was more turns or slower ones.
        Card {
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.compare !== null)
            Column {
                width: parent.width; spacing: 10
                Label { text: "Compare Alike Tasks"; font.bold: true }
                Label {
                    visible: !page.compare || !page.compare.comparison
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.75)
                    text: "No two models have answered five tasks each that started alike in the last week yet. Tasks are alike when the same agent worked in the same project on a prompt and context of about the same size, starting with the same tool."
                }
                Flow {
                    width: parent.width; spacing: 6
                    visible: page.compare && page.compare.pairs.length > 1
                    Repeater {
                        model: page.compare ? page.compare.pairs : []
                        Button {
                            readonly property bool current: page.compare && page.compare.comparison
                                && ((page.compare.comparison.a === modelData.a && page.compare.comparison.b === modelData.b) || (page.compare.comparison.a === modelData.b && page.compare.comparison.b === modelData.a))
                            text: modelData.a + " vs " + modelData.b
                            highlighted: current; checkable: true; checked: current
                            ToolTip.text: modelData.alike; ToolTip.visible: hovered; ToolTip.delay: 300
                            onClicked: { page.comparePick = { a: modelData.a, b: modelData.b, key: "" }; page.loadCompare() }
                        }
                    }
                }
                Label {
                    visible: page.compare && page.compare.comparison
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(13)
                    text: page.compare && page.compare.comparison ? page.compare.comparison.sentence : ""
                }
                GridLayout {
                    visible: page.compare && page.compare.comparison
                    width: parent.width; columns: 3; columnSpacing: 18; rowSpacing: 3
                    Label { text: ""; Layout.fillWidth: true }
                    Label { font.bold: true; font.pixelSize: Look.px(11); text: page.compare && page.compare.comparison ? page.compare.comparison.a + " (" + page.compare.comparison.aTasks + ")" : "" }
                    Label { font.bold: true; font.pixelSize: Look.px(11); text: page.compare && page.compare.comparison ? page.compare.comparison.b + " (" + page.compare.comparison.bTasks + ")" : "" }
                    Repeater {
                        model: page.compare && page.compare.comparison ? page.compare.comparison.figures : []
                        delegate: Label {
                            required property var modelData
                            required property int index
                            Layout.row: index + 1; Layout.column: 0; Layout.fillWidth: true
                            font.pixelSize: Look.px(12); opacity: Look.dim(0.8); text: modelData.label
                        }
                    }
                    Repeater {
                        model: page.compare && page.compare.comparison ? page.compare.comparison.figures : []
                        delegate: Label {
                            required property var modelData
                            required property int index
                            Layout.row: index + 1; Layout.column: 1
                            font.pixelSize: Look.px(12); text: page.figure(modelData.key, modelData.a)
                        }
                    }
                    Repeater {
                        model: page.compare && page.compare.comparison ? page.compare.comparison.figures : []
                        delegate: Label {
                            required property var modelData
                            required property int index
                            Layout.row: index + 1; Layout.column: 2
                            font.pixelSize: Look.px(12)
                            color: modelData.verdict === "better" ? page.tones.green : modelData.verdict === "worse" ? page.tones.red : palette.text
                            text: page.figure(modelData.key, modelData.b) + (modelData.verdict === "better" ? "  better" : modelData.verdict === "worse" ? "  worse" : "")
                        }
                    }
                }
                Repeater {
                    model: page.compare && page.compare.comparison ? page.compare.comparison.notes : []
                    Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: modelData }
                }
            }
        }

        Card {
            objectName: "figure:sessions.tasks"
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null && page.story.tasks.length > 0)
            Column {
                width: parent.width; spacing: 10
                Label { text: "Tasks"; font.bold: true }
                Table {
                    width: parent.width
                    columns: [
                        { title: "#", weight: 0.4 }, { title: "Started", weight: 1.1 }, { title: "Took", right: true },
                        { title: "Model", right: true }, { title: "Tools", right: true }, { title: "Can't Tell", right: true },
                        { title: "Requests", weight: 0.8, right: true }, { title: "Prompt → Reply", weight: 1.4, right: true },
                        { title: "Energy", right: true }, { title: "Ended", weight: 1.7, right: true }
                    ]
                    rows: (page.story ? page.story.tasks : []).map(function (t) {
                        return [String(t.id), page.when(t.start), page.seconds(t.seconds !== undefined ? t.seconds : (new Date(t.end) - new Date(t.start)) / 1000),
                                page.seconds(t.modelSeconds), page.seconds(t.toolSeconds), t.otherSeconds > 0 ? page.seconds(t.otherSeconds) : "—",
                                String(t.calls), page.tokens(t.prompt) + " → " + page.tokens(t.output), page.energy(t.energyWh),
                                t.finished === true ? (t.retries > 0 ? "Answered, " + t.retries + (t.retries === 1 ? " retry" : " retries") : "Answered")
                                    : t.finished === false ? { text: "Not finished", color: page.tones.amber } : "Can't tell"]
                    })
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "A task is one prompt from you to the agent's final answer. Prompt is every request's prompt tokens added up, so it grows with each tool call."
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null && (page.story.toolServers || []).length > 0)
            Column {
                width: parent.width; spacing: 10
                Label { text: "Tool Time by Server"; font.bold: true }
                Table {
                    width: parent.width
                    columns: [{ title: "MCP Server", weight: 1.6 }, { title: "Runs On", weight: 1.8 }, { title: "Tools", weight: 2 }, { title: "Runs", right: true },
                              { title: "Time", right: true }, { title: "Share", right: true }, { title: "Failed", right: true }]
                    rows: (page.story ? page.story.toolServers || [] : []).map(function (t) {
                        var whole = Math.max(0.001, page.story.session.toolSeconds)
                        return [t.server !== "" ? t.server : "Agent's own tools", page.runsOn(t.place), (t.tools || []).join(", "), String(t.runs),
                                page.seconds(t.seconds), Math.round(t.seconds / whole * 100) + "%",
                                t.failed > 0 ? { text: String(t.failed), color: page.tones.red } : "—"]
                    })
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Each tool call is given its MCP server by its name, and the server its machine from the list of servers the agent sent. A program the agent starts runs on the agent's own machine."
                }
            }
        }

        Card {
            objectName: "figure:sessions.tools"
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null && (page.story.toolTotals || []).length > 0)
            Column {
                width: parent.width; spacing: 10
                Label { text: "Tools Used"; font.bold: true }
                Table {
                    width: parent.width
                    columns: [{ title: "Tool", weight: 2 }, { title: "Runs", right: true }, { title: "Time", right: true },
                              { title: "Share of Tool Time", weight: 1.4, right: true }, { title: "Failed", right: true }]
                    rows: (page.story ? page.story.toolTotals || [] : []).map(function (t) {
                        var whole = Math.max(0.001, page.story.session.toolSeconds)
                        return [t.name, String(t.runs), page.seconds(t.seconds), Math.round(t.seconds / whole * 100) + "%",
                                t.failed > 0 ? { text: String(t.failed), color: page.tones.red } : "—"]
                    })
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "As the agent reported each tool starting and ending. Tools that ran at the same time count once in the session's tool time, so the shares can add up to more than 100%."
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.view === "sessions" && (page.story !== null)
            Column {
                width: parent.width; spacing: 6
                Label { text: "How This Is Known"; font.bold: true }
                Repeater {
                    model: page.story ? page.story.notes : []
                    Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.75); text: "• " + modelData }
                }
            }
        }
    }
}
