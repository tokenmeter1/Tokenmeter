import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Each tool's calls across sessions (`GET /xray/tools`): how often it worked, its median and p90, its time on the
// critical path, retries, where its time went, the tokens its answers added and how many prompts carried them,
// and how it compares with the window before. A row opens its slowest and failed calls; each opens its trace.
// The same as the Mac app's and the web dashboard's Tools view.
Card {
    id: stats
    property var backend
    property bool active: false
    property real days: 7
    property string agent: ""
    property var answer: null
    property string openTool: ""
    readonly property var tones: Format.tones(palette.window)
    signal openCall(var ref)

    function load() {
        if (!active || !backend) return
        var query = "/xray/tools?machine=" + encodeURIComponent(backend.machineScope) + "&days=" + days
        if (agent) query += "&agent=" + encodeURIComponent(agent)
        backend.get(query, function (got) { stats.answer = got })
    }
    onActiveChanged: load()
    onDaysChanged: load()
    onAgentChanged: load()
    Connections {
        target: stats.backend
        function onMachineScopeChanged() { stats.answer = null; stats.load() }
    }

    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 60) return value.toFixed(1) + " s"
        return Math.floor(value / 60) + " min " + (Math.round(value % 60) < 10 ? "0" : "") + Math.round(value % 60) + " s"
    }
    function when(iso) {
        var t = new Date(iso).getTime() / 1000
        return Format.day(t) + " " + Format.clock(t).slice(0, 5)
    }
    function key(t) { return t.name + "|" + (t.server || "") }
    // The tools by where they run: each MCP server, then the agent's own tools.
    function groups() {
        var tools = stats.answer ? stats.answer.tools : []
        var out = [], at = {}
        tools.forEach(function (t) {
            var title = t.server ? t.server + " · MCP server" + (t.machine ? " on " + t.machine : "") : "Agent's own tools"
            if (at[title] === undefined) { at[title] = out.length; out.push({ title: title, own: !t.server, tools: [] }) }
            out[at[title]].tools.push(t)
        })
        out.sort(function (a, b) { return a.own === b.own ? 0 : a.own ? 1 : -1 })
        return out
    }
    function critical(t) {
        var whole = stats.answer ? stats.answer.taskSeconds : 0
        return seconds(t.critical) + (whole > 0 ? " · " + Math.round(100 * t.critical / whole) + "%" : "")
    }
    // Against the window before: the p90 when it moved a quarter or more, else how often it failed.
    function versus(t) {
        var b = t.before
        if (!b || b.calls < 5) return { text: "—", color: palette.text, dim: true }
        var ended = t.calls - t.running
        var failedNow = ended > 0 ? t.failed / ended : 0, failedThen = b.failed / b.calls
        var points = Math.round(100 * (failedNow - failedThen))
        if (points >= 10) return { text: "fails ▲ " + points + " pts", color: stats.tones.red }
        if (b.p90 > 0) {
            var change = Math.round(100 * (t.p90 / b.p90 - 1))
            if (change >= 25) return { text: "p90 ▲ " + change + "%", color: stats.tones.red }
            if (change <= -25) return { text: "p90 ▼ " + (-change) + "%", color: stats.tones.green }
            return { text: (change >= 0 ? "▲ " : "▼ ") + Math.abs(change) + "%", color: palette.text, dim: true }
        }
        return { text: "—", color: palette.text, dim: true }
    }
    readonly property var columns: [
        { label: "Tool", width: 0 }, { label: "Calls", width: 48 }, { label: "Success", width: 56 }, { label: "Median", width: 56 },
        { label: "p90", width: 56 }, { label: "On critical path", width: 104 }, { label: "Retries", width: 48 },
        { label: "Where its time goes", width: 110 }, { label: "Tokens back", width: 76 }, { label: "Carried", width: 52 },
        { label: "vs before", width: 86 }]

    ColumnLayout {
        width: parent.width; spacing: 6
        RowLayout {
            Layout.fillWidth: true
            Label { text: "Tools Across All Sessions"; font.bold: true }
            Item { Layout.fillWidth: true }
            Repeater {
                model: [{ days: 1, label: "1 Day" }, { days: 7, label: "7 Days" }, { days: 30, label: "30 Days" }]
                Button {
                    objectName: "toolDays_" + modelData.days
                    text: modelData.label; flat: true; font.pixelSize: Look.px(12)
                    checkable: true; checked: Math.abs(stats.days - modelData.days) < 0.001
                    onClicked: stats.days = modelData.days
                }
            }
            ComboBox {
                objectName: "toolAgent"
                font.pixelSize: Look.px(12)
                model: ["All Agents"].concat(stats.answer ? stats.answer.agents : [])
                currentIndex: stats.agent ? Math.max(0, model.indexOf(stats.agent)) : 0
                onActivated: function (index) { stats.agent = index === 0 ? "" : model[index] }
            }
        }
        Label {
            visible: stats.answer === null
            font.pixelSize: Look.px(12); opacity: Look.dim(0.6); text: "Reading every task's tools…"
        }
        Label {
            visible: stats.answer !== null && stats.answer.tools.length === 0
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
            text: "No tool calls reported in this time. Connect a coding agent on the Agents page to see its tools here."
        }
        Label {
            visible: stats.answer !== null && stats.answer.tools.length > 0
            font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
            text: stats.answer ? stats.answer.calls + " calls in " + stats.answer.tasks + (stats.answer.tasks === 1 ? " task" : " tasks") : ""
        }
        // Column heads.
        RowLayout {
            visible: stats.answer !== null && stats.answer.tools.length > 0
            Layout.fillWidth: true; Layout.leftMargin: 8; Layout.rightMargin: 8; spacing: 8
            Repeater {
                model: stats.columns
                Label {
                    Layout.fillWidth: modelData.width === 0; Layout.preferredWidth: modelData.width || 120
                    Layout.minimumWidth: modelData.width || 110
                    horizontalAlignment: index === 0 || index === 7 ? Text.AlignLeft : Text.AlignRight
                    font.pixelSize: Look.px(11); opacity: Look.dim(0.55); text: modelData.label; elide: Text.ElideRight
                }
            }
        }
        Repeater {
            model: stats.groups()
            ColumnLayout {
                id: group
                readonly property var info: modelData
                Layout.fillWidth: true; spacing: 0
                Label {
                    Layout.leftMargin: 8; Layout.topMargin: 6; Layout.bottomMargin: 2
                    font.pixelSize: Look.px(10); font.capitalization: Font.AllUppercase; opacity: Look.dim(0.55); text: group.info.title
                }
                Repeater {
                    model: group.info.tools
                    ColumnLayout {
                        id: toolRow
                        readonly property var tool: modelData
                        readonly property bool open: stats.openTool === stats.key(tool)
                        readonly property var vs: stats.versus(tool)
                        Layout.fillWidth: true; spacing: 0
                        Rectangle {
                            objectName: "toolRow_" + toolRow.tool.name.replace(/[^A-Za-z0-9]+/g, "")
                            Layout.fillWidth: true; implicitHeight: 30; radius: 4
                            color: toolRow.open ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.07)
                                   : hover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.04) : "transparent"
                            HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: stats.openTool = toolRow.open ? "" : stats.key(toolRow.tool) }
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 8
                                Row {
                                    Layout.fillWidth: true; Layout.minimumWidth: 110; Layout.preferredWidth: 120; spacing: 6; clip: true
                                    Label { text: toolRow.tool.name; font.pixelSize: Look.px(12); font.bold: toolRow.tool.critical >= 60 }
                                    Label { visible: !!toolRow.tool.subagent; text: "subagent"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                                }
                                Label { Layout.preferredWidth: 48; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12); text: Format.grouped(toolRow.tool.calls) }
                                Label {
                                    Layout.preferredWidth: 56; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12)
                                    color: toolRow.tool.success < 0.8 ? stats.tones.red : palette.text
                                    text: Math.round(100 * toolRow.tool.success) + "%"
                                }
                                Label { Layout.preferredWidth: 56; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12); text: stats.seconds(toolRow.tool.median) }
                                Label { Layout.preferredWidth: 56; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12); text: stats.seconds(toolRow.tool.p90) }
                                Label { Layout.preferredWidth: 104; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12); text: stats.critical(toolRow.tool) }
                                Label {
                                    Layout.preferredWidth: 48; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12)
                                    color: toolRow.tool.retries >= 5 ? stats.tones.amber : palette.text; text: String(toolRow.tool.retries)
                                }
                                // Before the server, on the way, in the server; the agent's own tools aren't split.
                                Item {
                                    id: splitBar
                                    Layout.preferredWidth: 110; implicitHeight: 12
                                    readonly property var split: toolRow.tool.split
                                    readonly property real whole: split ? split.beforeServer + split.onTheWay + split.inServer : 0
                                    Label {
                                        visible: !parent.split || parent.whole <= 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                                        text: toolRow.tool.server ? "no proxy timing" : "agent's own"
                                    }
                                    Row {
                                        visible: !!parent.split && parent.whole > 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        Repeater {
                                            model: splitBar.split ? [[stats.tones.amber, splitBar.split.beforeServer], [stats.tones.sky, splitBar.split.onTheWay],
                                                                     [toolRow.tool.subagent ? stats.tones.teal : stats.tones.blue, splitBar.split.inServer]] : []
                                            Rectangle { width: Math.max(index === 2 ? 2 : 0, (splitBar.width - 4) * modelData[1] / Math.max(0.001, splitBar.whole)); height: 10; radius: 2; color: modelData[0] }
                                        }
                                    }
                                }
                                Label {
                                    Layout.preferredWidth: 76; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12)
                                    color: (toolRow.tool.tokensBack || 0) >= 4000 ? stats.tones.amber : palette.text
                                    text: Format.has(toolRow.tool.tokensBack) ? Format.compactTokens(toolRow.tool.tokensBack) : "—"
                                }
                                Label {
                                    Layout.preferredWidth: 52; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12)
                                    text: Format.has(toolRow.tool.rereads) ? toolRow.tool.rereads.toFixed(1) + "×" : "—"
                                }
                                Label {
                                    Layout.preferredWidth: 86; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12)
                                    color: toolRow.vs.color; opacity: toolRow.vs.dim ? Look.dim(0.55) : 1; text: toolRow.vs.text
                                }
                            }
                        }
                        // Its slowest and failed calls, each opening its task's trace.
                        Rectangle {
                            visible: toolRow.open
                            Layout.fillWidth: true; Layout.leftMargin: 20
                            implicitHeight: visible ? calls.height + 12 : 0
                            radius: 6
                            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.03)
                            border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                            Column {
                                id: calls
                                x: 10; y: 6; width: parent.width - 20; spacing: 2
                                Label {
                                    font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                                    text: "Used by " + toolRow.tool.agents.join(", ") + ". Its slowest and failed calls; click one for its task's trace."
                                }
                                Repeater {
                                    model: toolRow.open ? toolRow.tool.examples : []
                                    Label {
                                        objectName: "toolCall_" + index
                                        font.pixelSize: Look.px(12); color: palette.link
                                        text: stats.when(modelData.start) + " · " + stats.seconds(modelData.seconds)
                                              + (modelData.ok === false ? " · failed" : "") + " · task " + modelData.task + " ›"
                                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                                        TapHandler { onTapped: stats.openCall(modelData) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Label {
            visible: stats.answer !== null && stats.answer.tools.length > 0
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
            text: "On critical path: the tool's time no longer call of the same step covered, and its share of the tasks' time. Tokens back are inferred from how much the next prompt grew, split between a step's tools by answer size. Carried: how many prompts sent those tokens, on average, before a compaction. Click a row for its slowest and failed calls."
                  + (stats.answer && stats.answer.links !== "exact" && stats.answer.links !== "none" ? " Some tools were placed under their step by time: the agent's reporter sent no call ids." : "")
        }
    }
}
