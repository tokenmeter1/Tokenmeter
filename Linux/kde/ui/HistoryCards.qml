import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The Performance page's history: how a server's requests moved over days, phase by phase, beside what the
// machine was doing and the changes you noted (`GET /performance/history`); and two spans of time compared,
// saying "no real difference" when a gap is within the requests' own spread (`GET /performance/compare`).
// The same cards as the Mac app's Speed Over Time and Compare.
ColumnLayout {
    id: cards
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    property bool active: false
    // The page's server, or "" for every server.
    property string server: ""
    property int days: 7
    property string model: ""
    property string overlay: "pressure"
    property string preset: "week"
    property var chart: null
    property var compare: null
    property string noteError: ""
    spacing: 14

    readonly property var phases: [
        { key: "queue", label: "Waiting in line", color: cards.tones.grey },
        { key: "prefill", label: "Reading the prompt", color: cards.tones.blue },
        { key: "decode", label: "Writing the reply", color: cards.tones.violet }
    ]
    readonly property var overlays: [
        { id: "pressure", label: "Memory pressure", top: 3, unit: "" },
        { id: "throttled", label: "Time throttled", top: 1, unit: "%" },
        { id: "cpuTemp", label: "CPU heat", top: 110, unit: "°C" },
        { id: "otherCPU", label: "Other programs' CPU", top: 100, unit: "%" },
        { id: "watts", label: "Power", top: 0, unit: " W" },
        { id: "none", label: "Nothing", top: 0, unit: "" }
    ]
    readonly property var overlayEntry: overlays.find(function (o) { return o.id === cards.overlay }) || overlays[0]
    readonly property color markerColor: cards.tones.pink
    // What the machine was doing is drawn over the bars, so it takes the ink colour and no state's.
    readonly property color overlayColor: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.85)

    function query() {
        return "machine=" + encodeURIComponent(backend.machineScope) + "&server=" + encodeURIComponent(server)
             + "&model=" + encodeURIComponent(model)
    }
    function load() {
        backend.get("/performance/history?" + query() + "&days=" + days, function (answer) { cards.chart = answer })
        backend.get("/performance/compare?" + query() + "&preset=" + encodeURIComponent(preset), function (answer) { cards.compare = answer })
    }
    function overlayText(value) {
        if (!Format.has(value)) return "—"
        switch (overlay) {
        case "pressure": return ["", "normal", "warning", "critical"][Math.round(value)] || value.toFixed(1)
        case "throttled": return Math.round(value * 100) + "%"
        case "cpuTemp": return Math.round(value) + "°C"
        case "otherCPU": return Math.round(value) + "%"
        case "watts": return value.toFixed(1) + " W"
        }
        return ""
    }
    function figureText(value, unit) {
        if (!Format.has(value)) return "—"
        if (unit === "s") return Format.duration(value)
        if (unit === "%") return Math.round(value) + "%"
        return value >= 100 ? Math.round(value) + " " + unit : value.toFixed(1) + " " + unit
    }
    function stamp(time) {
        var date = new Date(time)
        return date.toLocaleDateString(Qt.locale(), "d MMM") + (chart && chart.bucketSeconds < 86400 ? " " + date.toLocaleTimeString(Qt.locale(), "HH:mm") : "")
    }
    function addMarker(note) {
        noteError = ""
        backend.send("POST", "/markers", JSON.stringify({ note: note, server: server }), function (error) {
            if (error) { cards.noteError = error; return }
            noteField.text = ""
            cards.load()
        })
    }
    function removeMarker(id) {
        backend.send("DELETE", "/markers?id=" + encodeURIComponent(id), "", function (error) {
            if (error) cards.noteError = error; else cards.load()
        })
    }

    onActiveChanged: if (active) load()
    onServerChanged: { model = ""; preset = "week"; load() }
    onDaysChanged: load()
    onModelChanged: load()
    onPresetChanged: load()
    Connections { target: cards.backend; function onMachineScopeChanged() { cards.load() } }
    Component.onCompleted: load()
    Timer { interval: 60000; running: cards.active; repeat: true; onTriggered: cards.load() }

    Card {
        Layout.fillWidth: true
        visible: cards.chart !== null
        Column {
            width: parent.width; spacing: 12
            Label { text: "Speed Over Time"; font.bold: true }
            RowLayout {
                width: parent.width; spacing: 8
                Repeater {
                    model: [1, 3, 7, 14, 30]
                    Button {
                        text: modelData + (modelData === 1 ? " day" : " days")
                        flat: cards.days !== modelData; highlighted: cards.days === modelData
                        Layout.minimumWidth: implicitWidth
                        onClicked: cards.days = modelData
                    }
                }
                Item { Layout.fillWidth: true }
                // As wide as the longest model name. On a narrow card the two menus
                // give up width, never the day buttons, so "30 days" stays whole.
                ComboBox {
                    readonly property var choices: [{ id: "", name: "Every model" }].concat((cards.chart ? cards.chart.models : []).map(function (m) { return { id: m, name: m } }))
                    model: choices; textRole: "name"
                    implicitContentWidthPolicy: ComboBox.WidestText
                    Layout.fillWidth: true
                    Layout.minimumWidth: 80
                    Layout.preferredWidth: Math.max(180, implicitWidth)
                    Layout.maximumWidth: Math.max(180, implicitWidth)
                    ToolTip.visible: hovered && width < implicitWidth
                    ToolTip.text: displayText
                    currentIndex: Math.max(0, choices.findIndex(function (c) { return c.id === cards.model }))
                    onActivated: function (index) { cards.model = choices[index].id }
                }
                ComboBox {
                    model: cards.overlays; textRole: "label"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 110
                    Layout.preferredWidth: 190
                    Layout.maximumWidth: 190
                    currentIndex: Math.max(0, cards.overlays.findIndex(function (o) { return o.id === cards.overlay }))
                    onActivated: function (index) { cards.overlay = cards.overlays[index].id; canvas.requestPaint() }
                }
            }

            Item {
                id: plot
                width: parent.width; height: 240
                readonly property var buckets: cards.chart ? cards.chart.buckets : []
                readonly property real from: buckets.length > 0 ? new Date(buckets[0].start).getTime() : 0
                readonly property real to: buckets.length > 0 ? new Date(buckets[buckets.length - 1].end).getTime() : 1
                readonly property int padLeft: 44
                readonly property int padRight: 44
                readonly property int padBottom: 20
                property int hovered: -1

                Canvas {
                    id: canvas
                    anchors.fill: parent
                    property color ink: palette.text
                    Connections { target: cards; function onChartChanged() { canvas.requestPaint() } }
                    onWidthChanged: requestPaint()
                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.reset()
                        var buckets = plot.buckets
                        var w = width - plot.padLeft - plot.padRight, h = height - plot.padBottom - 6, top = 6
                        if (buckets.length === 0 || w <= 0) return
                        var peak = 0
                        for (var i = 0; i < buckets.length; i++) {
                            var b = buckets[i]
                            peak = Math.max(peak, (b.queue || 0) + (b.prefill || 0) + (b.decode || 0), b.slowTotal || 0, b.total || 0)
                        }
                        peak = peak > 0 ? peak * 1.1 : 1
                        ctx.font = "10px sans-serif"
                        ctx.lineWidth = 1
                        for (var g = 0; g <= 4; g++) {
                            var gy = top + h - h * g / 4
                            ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.1)
                            ctx.beginPath(); ctx.moveTo(plot.padLeft, gy + 0.5); ctx.lineTo(plot.padLeft + w, gy + 0.5); ctx.stroke()
                            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
                            ctx.textAlign = "right"
                            ctx.fillText(Format.duration(peak * g / 4), plot.padLeft - 6, gy + 3)
                        }
                        var slot = w / buckets.length, bar = Math.max(1, slot * 0.7)
                        // Stacked medians: line, prompt, reply.
                        for (var k = 0; k < buckets.length; k++) {
                            var bucket = buckets[k], x = plot.padLeft + k * slot + (slot - bar) / 2, y = top + h
                            for (var p = 0; p < cards.phases.length; p++) {
                                var value = bucket[cards.phases[p].key] || 0
                                if (value <= 0) continue
                                var bh = h * value / peak
                                ctx.fillStyle = cards.phases[p].color
                                ctx.globalAlpha = plot.hovered === -1 || plot.hovered === k ? 0.9 : 0.45
                                ctx.fillRect(x, y - bh, bar, bh)
                                y -= bh
                            }
                            ctx.globalAlpha = 1
                            if (Format.has(bucket.slowTotal)) {
                                var sy = top + h - h * bucket.slowTotal / peak
                                ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.6)
                                ctx.beginPath(); ctx.moveTo(x - 1, sy + 0.5); ctx.lineTo(x + bar + 1, sy + 0.5); ctx.stroke()
                            }
                        }
                        // Dates under the bars, about six of them.
                        ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
                        ctx.textAlign = "center"
                        var every = Math.max(1, Math.ceil(buckets.length / 6))
                        for (var d = 0; d < buckets.length; d += every)
                            ctx.fillText(cards.stamp(buckets[d].start), plot.padLeft + d * slot + slot / 2, height - 5)
                        // What the machine was doing, on its own scale at the right.
                        if (cards.overlay !== "none") {
                            var topValue = cards.overlayEntry.top
                            if (topValue === 0) for (var m = 0; m < buckets.length; m++) topValue = Math.max(topValue, (buckets[m][cards.overlay] || 0) * 1.1)
                            if (topValue > 0) {
                                ctx.strokeStyle = cards.overlayColor
                                ctx.lineWidth = 2
                                ctx.beginPath()
                                var drawing = false
                                for (var o = 0; o < buckets.length; o++) {
                                    var v = buckets[o][cards.overlay]
                                    if (!Format.has(v)) { drawing = false; continue }
                                    var ox = plot.padLeft + o * slot + slot / 2, oy = top + h - h * Math.min(1, v / topValue)
                                    if (drawing) ctx.lineTo(ox, oy); else ctx.moveTo(ox, oy)
                                    drawing = true
                                }
                                ctx.stroke()
                                ctx.lineWidth = 1
                                ctx.fillStyle = cards.overlayColor
                                ctx.textAlign = "left"
                                ctx.fillText(cards.overlay === "pressure" ? "critical" : cards.overlayText(topValue), plot.padLeft + w + 6, top + 8)
                                ctx.fillText(cards.overlay === "pressure" ? "" : cards.overlayText(0), plot.padLeft + w + 6, top + h)
                            }
                        }
                        // The changes you noted.
                        var markers = cards.chart.markers || []
                        ctx.strokeStyle = cards.markerColor
                        ctx.fillStyle = cards.markerColor
                        ctx.textAlign = "left"
                        for (var n = 0; n < markers.length; n++) {
                            var t = new Date(markers[n].time).getTime()
                            if (t < plot.from || t > plot.to) continue
                            var mx = Math.round(plot.padLeft + w * (t - plot.from) / (plot.to - plot.from)) + 0.5
                            ctx.setLineDash([4, 3])
                            ctx.beginPath(); ctx.moveTo(mx, top); ctx.lineTo(mx, top + h); ctx.stroke()
                            ctx.setLineDash([])
                            ctx.fillText((n + 1).toString(), mx + 3, top + 10)
                        }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onPositionChanged: function (mouse) {
                        var w = width - plot.padLeft - plot.padRight
                        var index = Math.floor((mouse.x - plot.padLeft) / (w / Math.max(1, plot.buckets.length)))
                        var next = index >= 0 && index < plot.buckets.length ? index : -1
                        if (next !== plot.hovered) { plot.hovered = next; canvas.requestPaint() }
                    }
                    onExited: { plot.hovered = -1; canvas.requestPaint() }
                }
                ToolTip {
                    visible: plot.hovered >= 0
                    readonly property var bucket: plot.hovered >= 0 ? plot.buckets[plot.hovered] : null
                    text: !bucket ? "" : cards.stamp(bucket.start) + "\n" + (bucket.requests === 0 ? "No timed requests"
                        : Format.grouped(bucket.requests) + (bucket.requests === 1 ? " request" : " requests") + ", the middle one:"
                          + "\n  waiting " + Format.duration(bucket.queue) + ", reading " + Format.duration(bucket.prefill)
                          + ", writing " + Format.duration(bucket.decode)
                          + "\n  first token " + Format.duration(bucket.firstToken) + ", whole " + Format.duration(bucket.total)
                          + (Format.has(bucket.slowTotal) ? "\n  a slow one (1 in 10): " + Format.duration(bucket.slowTotal) : "")
                          + (Format.has(bucket.writeSpeed) ? "\n  writing " + bucket.writeSpeed.toFixed(1) + " tok/s" : "")
                          + (Format.has(bucket.readSpeed) ? ", reading " + Math.round(bucket.readSpeed) + " tok/s" : ""))
                          + (cards.overlay !== "none" ? "\n" + cards.overlayEntry.label + ": " + cards.overlayText(bucket[cards.overlay]) : "")
                }
                Label {
                    anchors.centerIn: parent; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    visible: cards.chart !== null && cards.chart.counted === 0
                    text: "No requests with their own timings in these days"
                }
            }

            Flow {
                width: parent.width; spacing: 16
                Repeater {
                    model: cards.phases
                    Row {
                        spacing: 5
                        Rectangle { width: 10; height: 10; radius: 2; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                        Label { text: modelData.label; font.pixelSize: Look.px(11) }
                    }
                }
                Row {
                    spacing: 5
                    Rectangle { width: 12; height: 1; color: palette.text; opacity: 0.6; anchors.verticalCenter: parent.verticalCenter }
                    Label { text: "A slow request (1 in 10)"; font.pixelSize: Look.px(11) }
                }
                Row {
                    spacing: 5; visible: cards.overlay !== "none"
                    Rectangle { width: 12; height: 2; color: cards.overlayColor; anchors.verticalCenter: parent.verticalCenter }
                    Label { text: cards.overlayEntry.label + (cards.chart && cards.chart.machine ? " (" + cards.chart.machine + ")" : ""); font.pixelSize: Look.px(11) }
                }
            }
            Repeater {
                model: cards.chart ? cards.chart.markers : []
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: cards.markerColor
                    text: (index + 1) + ". " + cards.stamp(modelData.time) + "  " + modelData.note
                          + (modelData.machine ? "  (" + modelData.machine + ")" : "")
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: {
                    if (!cards.chart) return ""
                    var hours = cards.chart.bucketSeconds / 3600
                    var text = "Each bar is the middle request of " + (hours >= 24 ? "a day" : hours === 1 ? "an hour" : hours + " hours")
                             + ", split into its phases. Only requests with their own timings count (" + Format.grouped(cards.chart.counted) + ")"
                    if (cards.chart.leftOut > 0) text += "; " + Format.grouped(cards.chart.leftOut) + " with only averaged figures are left out"
                    text += "."
                    if (cards.overlay !== "none" && !cards.chart.machine) text += " This server's machine doesn't share its history here, so there is nothing to show beside it."
                    return text
                }
            }
        }
    }

    Card {
        id: compareCard
        Layout.fillWidth: true
        visible: cards.compare !== null
        readonly property var comparison: cards.compare ? cards.compare.comparison : null
        Column {
            width: parent.width; spacing: 12
            RowLayout {
                width: parent.width; spacing: 8
                Label { text: "Compare Before and After"; font.bold: true; Layout.fillWidth: true }
                ComboBox {
                    readonly property var choices: cards.compare ? cards.compare.presets : []
                    model: choices; textRole: "label"; implicitWidth: 340
                    currentIndex: Math.max(0, choices.findIndex(function (c) { return c.id === (cards.compare ? cards.compare.preset : cards.preset) }))
                    onActivated: function (index) { cards.preset = choices[index].id }
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.bold: true
                text: compareCard.comparison ? compareCard.comparison.summary : ""
            }
            Table {
                width: parent.width
                readonly property var comparison: compareCard.comparison
                columns: [
                    { title: "", weight: 2.2 },
                    { title: comparison ? "Before (" + cards.stamp(comparison.aFrom) + ", " + Format.grouped(comparison.aRequests) + ")" : "Before", weight: 2, right: true },
                    { title: comparison ? "After (" + cards.stamp(comparison.bFrom) + ", " + Format.grouped(comparison.bRequests) + ")" : "After", weight: 2, right: true },
                    { title: "Change", right: true },
                    { title: "Verdict", weight: 1.6, right: true }
                ]
                rows: (comparison ? comparison.figures : []).map(function (f) {
                    var change = Format.has(f.change) ? (f.change > 0 ? "+" : "") + Math.round(f.change * 100) + (f.unit === "%" ? " pts" : "%") : "—"
                    var verdicts = { better: { text: "Better", color: cards.tones.green }, worse: { text: "Worse", color: cards.tones.red },
                                     same: "No real difference", few: "Too few requests", shown: "Not judged" }
                    return [f.label, cards.figureText(f.a, f.unit), cards.figureText(f.b, f.unit), change, verdicts[f.verdict] || f.verdict]
                })
            }
            Label {
                visible: !!compareCard.comparison && compareCard.comparison.markers.length > 0
                text: "Changes noted within these spans"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
            }
            Repeater {
                model: compareCard.comparison ? compareCard.comparison.markers : []
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: cards.markerColor
                    text: cards.stamp(modelData.time) + ": " + modelData.note + (modelData.machine ? " (" + modelData.machine + ")" : "")
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "Each figure is the middle request of each span. Better or Worse only when the gap is more than twice what the requests' own spread could give by chance, and at least 3%; five requests a side are needed. The cache share is shown but not judged."
            }
            RowLayout {
                width: parent.width; spacing: 8
                TextField {
                    id: noteField
                    Layout.fillWidth: true
                    placeholderText: cards.server ? "Note a change to " + cards.server + ", such as \"context 32k\"" : "Note a change to this machine, such as \"closed the browser\""
                    onAccepted: if (text.trim().length > 0) cards.addMarker(text)
                }
                Button { text: "Add Marker"; enabled: noteField.text.trim().length > 0; onClicked: cards.addMarker(noteField.text) }
            }
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: cards.tones.red; visible: cards.noteError !== ""; text: cards.noteError }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "A marker is a dated note of something you changed. It shows on the chart and can be compared since. Machines you share history with see yours."
            }
            Repeater {
                model: (cards.chart ? cards.chart.markers : []).filter(function (m) { return !m.machine })
                RowLayout {
                    width: parent.width; spacing: 6
                    Label { Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); text: cards.stamp(modelData.time) + "  " + modelData.note + (modelData.server ? "  (" + modelData.server + ")" : "") }
                    ToolButton { text: "Remove"; font.pixelSize: Look.px(11); onClicked: cards.removeMarker(modelData.id) }
                }
            }
        }
    }
}
