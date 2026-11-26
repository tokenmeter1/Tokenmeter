import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// One task as its agent loop ran it (`GET /xray/trace`): each model step with the tools it asked for under it, a
// subagent's steps under the tool call that started it, and each stretch nothing was seen running as its own row;
// a bar per row on one time axis, and a row opening the evidence it was worked out from. The same as the Mac
// app's and the web dashboard's Trace.
Column {
    objectName: "figure:sessions.trace"
    id: trace
    property var backend
    property string session: ""
    property int task: 0
    property var answer: null
    property bool slowestFirst: false
    property int openRow: -1
    readonly property var tones: Format.tones(palette.window)
    spacing: 6

    function load() {
        if (!session || task <= 0) return
        backend.get("/xray/trace?machine=" + encodeURIComponent(backend.machineScope) + "&id=" + encodeURIComponent(session) + "&task=" + task,
                    function (got) { trace.answer = got })
    }
    Component.onCompleted: load()
    onSessionChanged: load()
    onTaskChanged: load()

    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 60) return (value < 10 ? value.toFixed(1) : Math.round(value)) + " s"
        return Math.floor(value / 60) + " min " + Math.round(value % 60) + " s"
    }
    // An axis label: "0 s", "10 s", "1:10".
    function tick(value) {
        if (value < 60) return Math.round(value) + " s"
        var rest = Math.round(value % 60)
        return Math.floor(value / 60) + ":" + (rest < 10 ? "0" : "") + rest
    }
    function tokens(n) { return Format.has(n) ? Format.compactTokens(n) : "—" }
    // The rows in reading order, or each level sorted by its time, the slowest first.
    function rows() {
        var all = trace.answer ? trace.answer.rows : []
        if (!trace.slowestFirst) return all
        var under = {}
        all.forEach(function (r) { var key = r.parent === undefined || r.parent === null ? 0 : r.parent; (under[key] = under[key] || []).push(r) })
        var out = []
        function walk(key) {
            (under[key] || []).slice().sort(function (a, b) { return b.seconds - a.seconds }).forEach(function (r) { out.push(r); walk(r.id) })
        }
        walk(0)
        return out
    }
    function meta(r) {
        var parts = []
        if (r.kind === "step") {
            if (Format.has(r.firstToken)) parts.push("first token " + seconds(r.firstToken))
            parts.push(tokens(r.prompt) + " in" + (r.cached ? " (" + tokens(r.cached) + " cached)" : "") + " / " + tokens(r.output) + " out")
            if (r.asked) parts.push(r.asked === 1 ? "1 tool" : r.asked + " tools")
            if (r.final) parts.push("final answer")
            if (r.ok === false) parts.push("failed")
        } else if (r.kind === "tool") {
            if (r.server) parts.push(r.server + (r.machine ? "@" + r.machine : ""))
            if (Format.has(r.tokensBack)) parts.push("~" + tokens(r.tokensBack) + " back")
            if (r.running) parts.push("running")
        } else {
            parts.push(r.evidence.length ? r.evidence[0].replace(/^[0-9:]+ to [0-9:]+: /, "") : "")
        }
        return parts.join(" · ")
    }
    // The pieces of a row's bar, as [colour, seconds].
    function pieces(r) {
        if (r.kind === "unseen") return [[trace.tones.grey, r.seconds]]
        if (r.kind === "step") {
            var first = Format.has(r.firstToken) ? Math.min(r.firstToken, r.seconds) : 0
            return [[Qt.darker(trace.tones.violet, 1.6), first], [r.ok === false ? trace.tones.red : trace.tones.violet, r.seconds - first]]
        }
        if (r.ok === false) return [[trace.tones.red, r.seconds]]
        var out = []
        if (Format.has(r.beforeServer)) out.push([trace.tones.amber, r.beforeServer])
        if (Format.has(r.onTheWay)) out.push([trace.tones.sky, r.onTheWay])
        var rest = r.seconds - (r.beforeServer || 0) - (r.onTheWay || 0)
        out.push([r.subagent || r.label === "Task" ? trace.tones.teal : trace.tones.blue, Math.max(0, rest)])
        return out
    }
    function dot(r) {
        return r.kind === "step" ? trace.tones.violet : r.kind === "unseen" ? trace.tones.grey : r.ok === false ? trace.tones.red : trace.tones.blue
    }

    readonly property real labelWidth: Math.min(470, width * 0.5)
    readonly property real barWidth: width - labelWidth - 70
    readonly property real whole: answer ? Math.max(0.001, answer.seconds) : 1
    function at(date) { return answer ? labelWidth + barWidth * Math.max(0, (new Date(date).getTime() - new Date(answer.start).getTime()) / 1000) / whole : 0 }

    Label {
        visible: trace.answer === null
        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
        text: "Reading the trace…"
    }
    Row {
        visible: trace.answer !== null
        spacing: 6
        Button { objectName: "traceInOrder"; text: "In Order"; checkable: true; checked: !trace.slowestFirst; onClicked: trace.slowestFirst = false }
        Button { objectName: "traceSlowest"; text: "Slowest First"; checkable: true; checked: trace.slowestFirst; onClicked: trace.slowestFirst = true }
        Label {
            anchors.verticalCenter: parent.verticalCenter
            leftPadding: 10
            font.pixelSize: Look.px(11); opacity: Look.dim(0.65)
            text: trace.answer ? (trace.answer.links === "exact" ? "Each tool is under the step that asked for it (by call id)."
                                  : trace.answer.links === "none" ? "No tools ran in this task."
                                  : "Tools marked inferred were placed under the last step that ended before them; the agent's reporter sent no call ids.") : ""
        }
    }
    // The time axis.
    Item {
        visible: trace.answer !== null
        width: parent.width; height: 14
        Repeater {
            model: {
                var step = trace.whole > 600 ? 120 : trace.whole > 120 ? 30 : trace.whole > 40 ? 10 : trace.whole > 12 ? 2 : 1
                var ticks = []
                for (var s = 0; s <= trace.whole; s += step) ticks.push(s)
                return ticks
            }
            Label {
                x: trace.labelWidth + trace.barWidth * modelData / trace.whole - width / 2
                font.pixelSize: Look.px(10); opacity: Look.dim(0.5)
                text: trace.tick(modelData)
            }
        }
    }
    Repeater {
        model: trace.rows()
        Column {
            id: rowItem
            readonly property var row: modelData
            width: trace.width
            Rectangle {
                objectName: "traceRow_" + rowItem.row.kind + "_" + rowItem.row.label.replace(/[^A-Za-z0-9]+/g, "")
                width: parent.width; height: 26; radius: 4
                color: trace.openRow === rowItem.row.id ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.07)
                       : rowHover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.04) : "transparent"
                Row {
                    x: 6 + rowItem.row.depth * 16; width: trace.labelWidth - x - 6
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6; clip: true
                    Rectangle { width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter; color: trace.dot(rowItem.row) }
                    Label {
                        font.pixelSize: Look.px(12); font.bold: rowItem.row.kind === "step" && rowItem.row.depth === 0
                        opacity: rowItem.row.kind === "unseen" ? Look.dim(0.7) : 1
                        text: rowItem.row.label + (rowItem.row.kind === "step" ? "  " + rowItem.row.name : "")
                    }
                    Label {
                        visible: rowItem.row.link === "inferred"
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: Look.px(10); opacity: Look.dim(0.6); text: "inferred"
                    }
                    Label {
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: trace.meta(rowItem.row)
                    }
                }
                Row {
                    x: trace.at(rowItem.row.start)
                    anchors.verticalCenter: parent.verticalCenter
                    opacity: rowItem.row.alongside ? 0.4 : 1
                    Repeater {
                        model: trace.pieces(rowItem.row)
                        Rectangle {
                            width: Math.max(index === 0 ? 2 : 0, trace.barWidth * modelData[1] / trace.whole)
                            height: 12; color: modelData[0]
                            radius: 2
                        }
                    }
                    Label {
                        leftPadding: 6
                        font.pixelSize: Look.px(10); opacity: Look.dim(0.7)
                        text: rowItem.row.seconds >= 0.5 ? trace.seconds(rowItem.row.seconds) : ""
                    }
                }
                HoverHandler { id: rowHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: trace.openRow = trace.openRow === rowItem.row.id ? -1 : rowItem.row.id }
            }
            Rectangle {
                visible: trace.openRow === rowItem.row.id
                x: 6 + rowItem.row.depth * 16; width: parent.width - x; height: visible ? lines.height + 12 : 0
                radius: 6
                color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.03)
                border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                Column {
                    id: lines
                    x: 10; y: 6; width: parent.width - 20; spacing: 2
                    Repeater {
                        model: trace.openRow === rowItem.row.id ? rowItem.row.evidence : []
                        Label { width: lines.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.8); text: modelData }
                    }
                }
            }
        }
    }
    Label {
        visible: trace.answer !== null
        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
        text: "Darker violet: waiting for the first token. Faded rows ran inside another row's time, off the critical path. Tokens back are inferred from how much the next prompt grew. Click a row for what it was worked out from."
    }
}
