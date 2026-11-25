import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The Tuning Lab's workload tests (App/LabWorkload.swift): a stretch picked on the Machine Room's replay sent
// again to a server with synthetic text. Set up from "Test a Workload Like This" (`GET /lab/workload/preview`:
// what would be sent, the lanes to keep and cap, what can't be copied), started with `POST /lab/workload`, then
// each run with how close it came, and two runs side by side (`GET /lab/workload/compare`). The same as the Mac
// app's WorkloadSectionView.
ColumnLayout {
    id: section
    property Backend backend
    property var lab: null
    property var tones: Format.darkTones
    // The stretch to set up a test for, { from, to } in seconds since 1970; null when none.
    property var ask: null
    signal changed()

    readonly property var runs: lab ? lab.workloads || [] : []
    readonly property var servers: lab ? lab.servers || [] : []
    readonly property bool running: lab !== null && !!lab.progress
    property string server: ""
    property var preview: null
    property string problem: ""
    // Lanes left out, and the most at once for capped lanes, by lane id.
    property var skipped: ({})
    property var caps: ({})
    // Up to two runs to compare, the earlier first.
    property var picked: []
    property var comparison: null

    spacing: 14

    function setUp(from, to) {
        ask = { from: from, to: to }
        skipped = ({}); caps = ({}); problem = ""
        if (server === "" && servers.length > 0) server = servers[0].id
        askPreview()
    }
    function askPreview() {
        preview = null
        if (!ask || server === "") return
        var key = server + "|" + ask.from + "|" + ask.to
        backend.get("/lab/workload/preview?server=" + encodeURIComponent(server) + "&from=" + Math.floor(ask.from) + "&to=" + Math.ceil(ask.to),
                    function (answer) { if (section.ask && key === section.server + "|" + section.ask.from + "|" + section.ask.to) section.preview = answer })
    }
    onServerChanged: askPreview()
    onServersChanged: if (ask && server === "" && servers.length > 0) server = servers[0].id
    function toggleLane(id) { var copy = Object.assign({}, skipped); if (copy[id]) delete copy[id]; else copy[id] = true; skipped = copy }
    function setCap(id, most) { var copy = Object.assign({}, caps); if (most > 0) copy[id] = most; else delete copy[id]; caps = copy }
    readonly property var lanes: preview ? preview.plan.lanes : []
    readonly property int kept: lanes.filter(function (l) { return !section.skipped[l.id] }).reduce(function (sum, l) { return sum + l.requests }, 0)
    // Both a chat and a batch kept: the slots question can be asked.
    readonly property bool canAskSlots: lanes.some(function (l) { return !section.skipped[l.id] && l.kind === "batch" && l.requests > 0 })
                                        && lanes.some(function (l) { return !section.skipped[l.id] && l.kind !== "batch" && l.requests > 0 })
    function start(slots) {
        if (!ask || !preview) return
        var keep = lanes.filter(function (l) { return !section.skipped[l.id] }).map(function (l) { return l.id })
        var capped = ({})
        for (var id in caps) if (keep.indexOf(id) >= 0) capped[id] = caps[id]
        problem = ""
        var fields = { server: server, from: Math.floor(ask.from), to: Math.ceil(ask.to), lanes: keep, caps: capped, note: workloadNote.text }
        if (slots) fields.question = "slots"
        backend.send("POST", "/lab/workload", fields,
                     function (failed) {
            section.problem = failed
            if (!failed) { section.ask = null; section.preview = null; workloadNote.text = ""; section.changed() }
        })
    }
    function remove(id) { backend.send("DELETE", "/lab/workload?id=" + encodeURIComponent(id), "", function () { section.changed() }) }
    function run(id) {
        for (var i = 0; i < runs.length; i++) if (runs[i].id === id) return runs[i]
        return null
    }
    function toggle(id) {
        var list = picked.slice()
        var at = list.indexOf(id)
        if (at >= 0) list.splice(at, 1)
        else { list.push(id); if (list.length > 2) list.shift() }
        list.sort(function (x, y) { return new Date(run(x).started) - new Date(run(y).started) })
        picked = list
        compare()
    }
    function compare() {
        if (picked.length !== 2) { comparison = null; return }
        var a = picked[0], b = picked[1]
        backend.get("/lab/workload/compare?a=" + encodeURIComponent(a) + "&b=" + encodeURIComponent(b),
                    function (answer) { if (section.picked[0] === a && section.picked[1] === b) section.comparison = answer })
    }
    onRunsChanged: {
        var ids = runs.map(function (r) { return r.id })
        var kept = picked.filter(function (id) { return ids.indexOf(id) >= 0 })
        if (kept.length !== picked.length) { picked = kept; compare() }
        // A slots question just answered: its two runs side by side.
        var newest = runs.length > 1 ? runs[0].id + runs[1].id : ""
        if (newest !== lastNewest) {
            if (lastNewest !== "" && runs[0].pair && runs[0].pair === runs[1].pair) { picked = [runs[1].id, runs[0].id]; compare() }
            lastNewest = newest
        }
    }
    property string lastNewest: ""

    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 60) return (value < 10 ? value.toFixed(1) : Math.round(value)) + " s"
        return Math.floor(value / 60) + " min " + Math.round(value % 60) + " s"
    }
    function clock(epoch) {
        var d = new Date(epoch * 1000)
        function two(n) { return (n < 10 ? "0" : "") + n }
        return two(d.getHours()) + ":" + two(d.getMinutes())
    }
    function when(iso) {
        var d = new Date(iso), now = new Date()
        function two(n) { return (n < 10 ? "0" : "") + n }
        return (d.toDateString() === now.toDateString() ? "Today" : d.toLocaleDateString(Qt.locale(), "d MMM")) + " " + two(d.getHours()) + ":" + two(d.getMinutes())
    }
    function capsText(run) {
        var parts = []
        for (var id in run.caps || {}) {
            var lane = (run.lanes || []).filter(function (l) { return l.id === id })[0]
            parts.push((lane ? lane.name : id) + " capped at " + run.caps[id])
        }
        return parts.join(", ")
    }
    readonly property var verdictColors: ({ close: tones.green, off: tones.amber, unknown: tones.grey, better: tones.green, worse: tones.red, same: tones.grey })

    // Setting up a test for a stretch picked on the replay.
    Card {
        objectName: "workloadSetUp"
        Layout.fillWidth: true
        visible: section.ask !== null
        accent: section.tones.amber
        ColumnLayout {
            width: parent.width; spacing: 10
            RowLayout {
                Layout.fillWidth: true
                Label { text: "Test a Workload Like This"; font.bold: true }
                Item { Layout.fillWidth: true }
                Button { text: "Cancel"; flat: true; font.pixelSize: Look.px(12); onClicked: { section.ask = null; section.preview = null } }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                text: section.ask ? "The stretch from " + section.clock(section.ask.from) + " to " + section.clock(section.ask.to)
                      + ", sent again with synthetic text: when each request came, how big it was and how much was cached, and how many ran at once. "
                      + "Chats go turn by turn, after each reply and the pause that followed it; batches go on their clock. No text of yours and no tool is sent." : ""
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                visible: section.servers.length === 0
                text: "No server with a model loaded is up to send it to."
            }
            RowLayout {
                Layout.fillWidth: true; spacing: 10
                visible: section.servers.length > 0
                Label { text: "Send to"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                ComboBox {
                    Layout.fillWidth: true
                    model: section.servers.map(function (s) { return s.label })
                    currentIndex: Math.max(0, section.servers.map(function (s) { return s.id }).indexOf(section.server))
                    onActivated: function (index) { section.server = section.servers[index].id }
                }
            }
            Label {
                visible: section.ask !== null && section.preview === null && section.servers.length > 0
                text: "Working out what would be sent…"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
            }
            // The lanes: each kept or left out, a batch capped at so many at once (the lab holds it; nothing on
            // the server changes).
            Repeater {
                model: section.lanes
                RowLayout {
                    objectName: "workloadLane_" + modelData.kind
                    Layout.fillWidth: true; spacing: 10
                    CheckBox {
                        checked: !section.skipped[modelData.id]
                        onToggled: section.toggleLane(modelData.id)
                    }
                    Label { text: modelData.name; font.pixelSize: Look.px(13); font.weight: Font.DemiBold }
                    Label {
                        text: modelData.kind === "batch" ? "Batch" : "Chat"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                        color: modelData.kind === "batch" ? section.tones.amber : section.tones.blue
                    }
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                        text: modelData.requests + " requests" + (modelData.sessions > 1 ? " in " + modelData.sessions + " sessions" : "")
                              + (modelData.peak > 1 ? ", up to " + modelData.peak + " at once" : "")
                              + (Format.has(modelData.cachedShare) ? ", " + Math.round(modelData.cachedShare * 100) + "% of the prompt cached" : "")
                    }
                    Label { visible: modelData.kind === "batch"; text: "At most at once"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    SpinBox {
                        visible: modelData.kind === "batch"
                        from: 0; to: 128; editable: true
                        value: section.caps[modelData.id] || 0
                        textFromValue: function (value) { return value === 0 ? "No cap" : value }
                        valueFromText: function (text) { return text === "No cap" ? 0 : parseInt(text) || 0 }
                        onValueModified: section.setCap(modelData.id, value)
                        ToolTip.visible: hovered; ToolTip.delay: 300
                        ToolTip.text: "The lab sends at most this many of the batch's requests at once: fewer parallel slots for the batch, without restarting the server."
                    }
                }
            }
            Repeater {
                model: section.preview ? section.preview.plan.notes : []
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: modelData }
            }
            Repeater {
                model: section.preview ? section.preview.checks : []
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: section.tones.amber; text: "⚠ " + modelData }
            }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 3
                visible: section.preview !== null
                Label { text: "What It Can't Reproduce"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                Repeater {
                    model: section.preview ? section.preview.plan.cannot : []
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        opacity: index < 2 ? 1 : Look.dim(0.65)
                        text: "• " + modelData
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true; spacing: 10
                visible: section.preview !== null
                TextField { id: workloadNote; Layout.fillWidth: true; placeholderText: "Note (what you changed, optional)" }
                Button {
                    objectName: "askSlots"
                    visible: section.canAskSlots
                    text: "Would Fewer Slots Protect the Chats?"
                    enabled: !section.running
                    onClicked: section.start(true)
                    ToolTip.visible: hovered; ToolTip.delay: 300
                    ToolTip.text: "Runs the stretch twice: as the server is now, then with each batch held to the cap above (half its most at once where none is set). The two are compared and the question answered."
                }
                Button {
                    objectName: "startWorkload"
                    text: "Start the Test"; highlighted: true
                    enabled: !section.running && section.kept > 0
                    onClicked: section.start(false)
                }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                visible: section.preview !== null
                text: (section.running ? "A run is going; start this once it's done. " : "")
                      + section.kept + " requests over " + section.seconds(section.preview ? (new Date(section.preview.plan.to) - new Date(section.preview.plan.from)) / 1000 : 0)
                      + ". It waits for two quiet minutes on the server first and stops if requests of yours arrive."
                      + (section.canAskSlots ? " To try fewer slots on the server itself instead, run it, change the server's parallel slots, and run it again: any two runs compare." : "")
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: section.tones.red
                visible: section.problem !== ""; text: section.problem
            }
        }
    }

    // The runs kept.
    Card {
        objectName: "workloadRuns"
        Layout.fillWidth: true
        visible: section.runs.length > 0 || section.ask !== null
        ColumnLayout {
            width: parent.width; spacing: 6
            Item {
                Layout.fillWidth: true
                implicitHeight: runsTitle.implicitHeight
                Label { id: runsTitle; text: "Workload Tests"; font.bold: true }
                Label {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    text: "Pick two to compare; A is the earlier."; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); visible: section.runs.length > 1
                }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                visible: section.runs.length === 0
                text: "None yet. Run it once as the server is now, change one thing (or cap the batch), and run it again."
            }
            Repeater {
                model: section.runs
                Rectangle {
                    readonly property int slot: section.picked.indexOf(modelData.id)
                    Layout.fillWidth: true
                    implicitHeight: runRow.implicitHeight + 12; radius: 6
                    color: slot >= 0 ? Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.18)
                         : runHover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                    HoverHandler { id: runHover }
                    TapHandler { onTapped: section.toggle(modelData.id) }
                    RowLayout {
                        id: runRow
                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 8; rightMargin: 8 }
                        spacing: 12
                        Rectangle {
                            Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11
                            color: slot === 0 ? section.tones.blue : slot === 1 ? section.tones.pink : "transparent"
                            border.width: slot >= 0 ? 0 : 1
                            border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.3)
                            Label { anchors.centerIn: parent; text: slot === 0 ? "A" : slot === 1 ? "B" : ""; color: section.tones.onTone; font.pixelSize: Look.px(11); font.bold: true }
                        }
                        Label { text: section.when(modelData.started); font.pixelSize: Look.px(12); Layout.preferredWidth: 100 }
                        Label {
                            Layout.preferredWidth: 200; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                            text: modelData.model + " · " + modelData.engine + (modelData.machine ? " · " + modelData.machine : "")
                        }
                        Label {
                            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                            text: [modelData.note, section.capsText(modelData), modelData.stopped ? "stopped early" : ""].filter(function (s) { return !!s }).join(" · ") || "—"
                            color: modelData.stopped ? section.tones.amber : palette.text
                        }
                        ToolButton {
                            Layout.preferredWidth: 24; text: "✕"; font.pixelSize: Look.px(11); opacity: 0.6
                            onClicked: section.remove(modelData.id)
                            ToolTip.visible: hovered; ToolTip.text: "Delete this test"
                        }
                    }
                }
            }
        }
    }

    // Two runs side by side: the chats' first tokens and the batch's time to finish.
    Card {
        objectName: "workloadComparison"
        Layout.fillWidth: true
        visible: section.comparison !== null
        ColumnLayout {
            width: parent.width; spacing: 6
            Label { text: "A Against B"; font.bold: true }
            Label {
                objectName: "slotsAnswer"
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(14); font.weight: Font.DemiBold
                visible: section.comparison !== null && !!section.comparison.answer
                text: section.comparison && section.comparison.answer ? section.comparison.answer : ""
            }
            Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(13); text: section.comparison ? section.comparison.headline : "" }
            Repeater {
                model: section.comparison ? section.comparison.warnings : []
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: section.tones.amber; text: "⚠ " + modelData }
            }
            Repeater {
                model: section.comparison ? section.comparison.rows : []
                RowLayout {
                    Layout.fillWidth: true; spacing: 12
                    Label { text: modelData.lane + ": " + modelData.label; font.pixelSize: Look.px(12); Layout.preferredWidth: 280; elide: Text.ElideRight }
                    Label { text: section.seconds(modelData.a); font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 110; horizontalAlignment: Text.AlignRight }
                    Label { text: section.seconds(modelData.b); font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 110; horizontalAlignment: Text.AlignRight }
                    Label {
                        Layout.fillWidth: true; font.pixelSize: Look.px(12); color: section.verdictColors[modelData.verdict]
                        text: modelData.verdict === "same" ? "No real difference" : modelData.verdict === "better" ? "Better" : "Worse"
                    }
                }
            }
        }
    }

    // One run: its lanes, how close it came to the stretch, and what it couldn't copy.
    Card {
        id: shownCard
        objectName: "workloadRun"
        Layout.fillWidth: true
        readonly property var shown: section.picked.length === 1 ? section.run(section.picked[0]) : null
        visible: shown !== null
        ColumnLayout {
            width: parent.width; spacing: 6
            Label { text: "Workload Test"; font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: section.tones.amber
                visible: shownCard.shown !== null && !!shownCard.shown.stopped
                text: shownCard.shown && shownCard.shown.stopped ? "Stopped early: " + shownCard.shown.stopped : ""
            }
            Repeater {
                model: shownCard.shown ? shownCard.shown.lanes : []
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(13); text: modelData.sentence }
            }
            RowLayout {
                Layout.fillWidth: true; Layout.topMargin: 4; spacing: 12
                Label { text: "Against the Stretch"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; Layout.preferredWidth: 260 }
                Label { text: "In the stretch"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 150; horizontalAlignment: Text.AlignRight }
                Label { text: "In the test"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 110; horizontalAlignment: Text.AlignRight }
                Item { Layout.fillWidth: true }
            }
            Repeater {
                model: shownCard.shown ? shownCard.shown.fidelity : []
                RowLayout {
                    Layout.fillWidth: true; spacing: 12
                    Label { text: modelData.label; font.pixelSize: Look.px(12); Layout.preferredWidth: 260; elide: Text.ElideRight }
                    Label { text: modelData.stretch; font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 150; horizontalAlignment: Text.AlignRight }
                    Label { text: modelData.test; font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 110; horizontalAlignment: Text.AlignRight }
                    Label {
                        Layout.fillWidth: true; font.pixelSize: Look.px(12); color: section.verdictColors[modelData.verdict]
                        text: modelData.verdict === "close" ? "Close" : modelData.verdict === "off" ? "Off" : "Unknown"
                    }
                }
            }
            Label { text: "What It Couldn't Reproduce"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; Layout.topMargin: 4 }
            Repeater {
                model: shownCard.shown ? shownCard.shown.plan.cannot : []
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: index < 2 ? 1 : Look.dim(0.65); text: "• " + modelData }
            }
            Repeater {
                model: shownCard.shown ? shownCard.shown.noisy : []
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: section.tones.amber; text: "⚠ " + modelData }
            }
        }
    }
}
