import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// What coding agents are doing now (`GET /agents/live`): the tool calls and model requests running, on top with
// their time ticking (amber past the tool's own p90), then the latest that ended. A row opens its task's trace on
// the Sessions page. The same as the Mac app's and the web dashboard's Agents Live card.
Card {
    id: live
    property var backend
    signal taskRequested(var link)
    property string agent: ""
    property bool failuresOnly: false
    property bool paused: false
    // What the card shows: the answer as it was when paused.
    property var shown: null
    readonly property var answer: backend.live
    onAnswerChanged: if (!paused) shown = answer
    onPausedChanged: if (!paused) shown = answer
    readonly property var tones: Format.tones(palette.window)
    visible: shown !== null && (shown.running.length > 0 || shown.recent.length > 0)

    function agents() {
        var all = shown ? shown.running.concat(shown.recent) : []
        var names = []
        all.forEach(function (i) { if (names.indexOf(i.agent) < 0) names.push(i.agent) })
        return names.sort()
    }
    function keep(i) { return (!agent || i.agent === agent) && (!failuresOnly || i.ok === false || i.late === true) }
    function rows() {
        if (!shown) return []
        var running = shown.running.filter(keep).map(function (i) { return { item: i, running: true } })
        var recent = shown.recent.filter(keep).slice(0, 12).map(function (i) { return { item: i, running: false } })
        return running.concat(recent)
    }
    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 60) return value.toFixed(1) + " s"
        return Math.floor(value / 60) + " min " + (Math.round(value % 60) < 10 ? "0" : "") + Math.round(value % 60) + " s"
    }
    function time(iso) { return Format.clock(new Date(iso).getTime() / 1000) }
    function where(i) {
        if (i.kind === "task") return ""
        if (i.kind === "step") return i.server ? (i.server.indexOf("localhost:") === 0 ? ":" + i.server.slice(10) : i.server) : ""
        return i.server ? i.server : "agent's own"
    }
    function status(i, running) {
        if (running) {
            if (i.kind === "tool") {
                if (i.late) return { text: "running · past " + (i.lateBasis === "30 s" ? "30 s" : "its p90 " + seconds(i.lateAfter)), color: live.tones.amber }
                return { text: "running" + (Format.has(i.usual) ? " · usually " + seconds(i.usual) : ""), color: live.tones.blue }
            }
            return { text: i.kind === "step" ? "waiting on the model" : "working", color: live.tones.blue }
        }
        if (i.ok === false) return { text: "failed", color: live.tones.red }
        if (i.kind === "step") {
            var parts = []
            if (i.asked) parts.push(i.asked === 1 ? "asked for 1 tool" : "asked for " + i.asked + " tools")
            else parts.push("answered")
            if (Format.has(i.firstToken)) parts.push("first token " + seconds(i.firstToken))
            return { text: parts.join(" · "), color: palette.text, dim: true }
        }
        return { text: i.kind === "task" ? "done" : "ok", color: live.tones.green }
    }
    function seen(i) {
        return { "reporter": "reporter", "mcp-proxy": "MCP Proxy only", "mcp-wrap": "mcp-wrap only",
                 "reporter+mcp-proxy": "reporter + MCP Proxy", "reporter+mcp-wrap": "reporter + mcp-wrap" }[i.via] || i.via
    }

    Column {
        width: parent.width; spacing: 8
        RowLayout {
            width: parent.width
            ColumnLayout {
                spacing: 1
                Label { text: "Agents Live"; font.bold: true }
                Label { text: "Model requests and tool calls as they happen on every machine, as the agents and the MCP Proxy saw them"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
            }
            Item { Layout.fillWidth: true }
            ComboBox {
                objectName: "liveAgent"
                font.pixelSize: Look.px(12)
                model: ["All Agents"].concat(live.agents())
                currentIndex: live.agent ? Math.max(0, model.indexOf(live.agent)) : 0
                onActivated: function (index) { live.agent = index === 0 ? "" : model[index] }
            }
            Button { objectName: "liveFailures"; text: "Failures Only"; checkable: true; checked: live.failuresOnly; font.pixelSize: Look.px(12); onClicked: live.failuresOnly = !live.failuresOnly }
            Button { objectName: "livePause"; text: live.paused ? "Resume" : "Pause"; font.pixelSize: Look.px(12); onClicked: live.paused = !live.paused }
        }
        // Column heads.
        RowLayout {
            x: 6; width: parent.width - 12; spacing: 10
            Repeater {
                model: [{ t: "Time", w: 62 }, { t: "Agent", w: 84 }, { t: "Machine", w: 96 }, { t: "Project", w: 84 }, { t: "", w: 40 }, { t: "Name", w: 0 },
                        { t: "Where", w: 96 }, { t: "Time Taken", w: 70, right: true }, { t: "Status", w: 160 }, { t: "Seen By", w: 100 }]
                Label {
                    Layout.preferredWidth: modelData.w || 80; Layout.minimumWidth: modelData.w || 80; Layout.fillWidth: modelData.w === 0
                    horizontalAlignment: modelData.right ? Text.AlignRight : Text.AlignLeft
                    font.pixelSize: Look.px(11); opacity: Look.dim(0.55); text: modelData.t
                }
            }
        }
        Repeater {
            model: live.rows()
            Rectangle {
                id: line
                readonly property var item: modelData.item
                readonly property bool running: modelData.running
                readonly property var state: live.status(item, running)
                objectName: "liveRow_" + item.kind + "_" + item.name.replace(/[^A-Za-z0-9]+/g, "")
                width: parent.width; height: 26; radius: 4
                color: running && item.late ? Qt.rgba(live.tones.amber.r, live.tones.amber.g, live.tones.amber.b, 0.14)
                       : running ? Qt.rgba(live.tones.blue.r, live.tones.blue.g, live.tones.blue.b, 0.07)
                       : hover.hovered && item.link ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                HoverHandler { id: hover; cursorShape: line.item.link ? Qt.PointingHandCursor : Qt.ArrowCursor }
                TapHandler { enabled: !!line.item.link; onTapped: live.taskRequested(Object.assign({ trace: true }, line.item.link)) }
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 6; anchors.rightMargin: 6; spacing: 10
                    Label { Layout.preferredWidth: 62; font.pixelSize: Look.px(12); text: live.time(line.item.start) }
                    Label { Layout.preferredWidth: 84; font.pixelSize: Look.px(12); text: line.item.agent; elide: Text.ElideRight }
                    Label { Layout.preferredWidth: 96; font.pixelSize: Look.px(12); text: line.item.machine || "This machine"; elide: Text.ElideMiddle; opacity: line.item.machine ? 1 : Look.dim(0.6) }
                    Label { Layout.preferredWidth: 84; font.pixelSize: Look.px(12); text: line.item.project || "—"; elide: Text.ElideRight }
                    Rectangle {
                        Layout.preferredWidth: 40; implicitHeight: 16; radius: 4
                        color: line.item.kind === "tool" ? Qt.rgba(live.tones.blue.r, live.tones.blue.g, live.tones.blue.b, 0.18)
                               : line.item.kind === "step" ? Qt.rgba(live.tones.violet.r, live.tones.violet.g, live.tones.violet.b, 0.2)
                               : Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.1)
                        Label { anchors.centerIn: parent; font.pixelSize: Look.px(10); text: line.item.kind === "step" ? "model" : line.item.kind }
                    }
                    Label {
                        Layout.fillWidth: true; Layout.preferredWidth: 80; Layout.minimumWidth: 80; font.pixelSize: Look.px(12); elide: Text.ElideRight
                        font.bold: line.running
                        text: line.item.name + (line.item.subagent ? "  (subagent)" : "")
                    }
                    Label { Layout.preferredWidth: 96; font.pixelSize: Look.px(12); elide: Text.ElideRight; opacity: Look.dim(0.8); text: live.where(line.item) }
                    Label {
                        Layout.preferredWidth: 70; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12)
                        font.bold: line.running && !!line.item.late; color: line.running && line.item.late ? live.tones.amber : palette.text
                        text: live.seconds(line.item.seconds)
                    }
                    Label {
                        Layout.preferredWidth: 160; font.pixelSize: Look.px(12); elide: Text.ElideRight
                        color: line.state.color; opacity: line.state.dim ? Look.dim(0.75) : 1; text: line.state.text
                    }
                    Label { Layout.preferredWidth: 100; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); elide: Text.ElideRight; text: live.seen(line.item) }
                }
            }
        }
        Label {
            visible: live.rows().length === 0
            font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
            text: live.failuresOnly ? "No failed or late calls lately." : "Nothing from this agent lately."
        }
        Label {
            width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
            text: "Running rows stay on top with their time ticking. Amber: past that tool's own p90 this week (10 calls or more), else past 30 s. Click a row to open its task's trace on the Sessions page."
        }
    }
}
