import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// The Tuning Lab's batch test (`GET /lab`): pick a server, run the same requests every time, and put two runs side
// by side (`GET /lab/compare`). Tokenmeter never changes the server: you change one thing, run it again and compare.
// The same as the Mac app's Tuning Lab page.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    property var lab: null
    property var comparison: null
    // Up to two runs, the first picked is A.
    property var picked: []
    property string server: ""
    property string basis: "synthetic"
    property string mode: "full"
    property string error: ""

    readonly property var choice: {
        var list = lab ? lab.servers || [] : []
        for (var i = 0; i < list.length; i++) if (list[i].id === server) return list[i]
        return list.length > 0 ? list[0] : null
    }
    readonly property var runs: lab ? lab.runs || [] : []
    readonly property var progress: lab ? lab.progress || null : null

    function load() {
        backend.get("/lab?machine=" + encodeURIComponent(backend.machineScope), function (answer) {
            page.lab = answer
            var ids = (answer.runs || []).map(function (run) { return run.id })
            var kept = page.picked.filter(function (id) { return ids.indexOf(id) >= 0 })
            if (kept.length !== page.picked.length) page.picked = kept
            if (page.picked.length === 0 && ids.length >= 2) page.picked = [ids[1], ids[0]]
            else if (page.picked.length === 0 && ids.length === 1) page.picked = [ids[0]]
            page.compare()
        })
    }
    function compare() {
        if (picked.length !== 2) { comparison = null; return }
        var a = picked[0], b = picked[1]
        backend.get("/lab/compare?machine=" + encodeURIComponent(backend.machineScope) + "&a=" + encodeURIComponent(a) + "&b=" + encodeURIComponent(b),
                    function (answer) { if (page.picked[0] === a && page.picked[1] === b) page.comparison = answer })
    }
    function toggle(id) {
        var list = picked.slice()
        var at = list.indexOf(id)
        if (at >= 0) list.splice(at, 1)
        else { list.push(id); if (list.length > 2) list.shift() }
        // A is the earlier run.
        list.sort(function (x, y) { return new Date(run(x).started) - new Date(run(y).started) })
        picked = list
        compare()
    }
    function run(id) {
        for (var i = 0; i < runs.length; i++) if (runs[i].id === id) return runs[i]
        return null
    }
    function start() {
        if (!choice) return
        error = ""
        backend.send("POST", "/lab/run", { server: choice.id, basis: basis, mode: mode, note: noteField.text }, function (problem, answer) {
            page.error = problem
            if (!problem) { noteField.text = ""; page.lab = answer; page.load() }
        })
    }
    function stop() { backend.send("POST", "/lab/cancel", "", function () { page.load() }) }
    function remove(id) { backend.send("DELETE", "/lab/run?id=" + encodeURIComponent(id), "", function () { page.load() }) }

    onActiveChanged: if (active) load()
    Connections { target: page.backend; function onMachineScopeChanged() { page.picked = []; page.load() } }
    Component.onCompleted: load()
    Timer { interval: page.progress ? 1500 : 15000; running: page.active; repeat: true; onTriggered: page.load() }

    function value(number, unit) {
        if (!Format.has(number)) return "—"
        if (unit === "s") return number < 1 ? Math.round(number * 1000) + " ms" : number.toFixed(number < 10 ? 2 : 1) + " s"
        if (unit === "tok/s") return (number < 100 ? number.toFixed(1) : Math.round(number)) + " tok/s"
        if (unit === "%") return Math.round(number) + "%"
        if (unit === "J") return (number < 1 ? number.toFixed(3) : number < 10 ? number.toFixed(1) : Math.round(number)) + " J"
        if (unit === "W") return Math.round(number) + " W"
        return number.toFixed(1) + " " + unit
    }
    function spread(figure) { return value(figure.low, figure.unit) + " – " + value(figure.high, figure.unit) }
    function when(iso) {
        var d = new Date(iso), now = new Date()
        function two(n) { return (n < 10 ? "0" : "") + n }
        return (d.toDateString() === now.toDateString() ? "Today" : d.toLocaleDateString(Qt.locale(), "d MMM")) + " " + two(d.getHours()) + ":" + two(d.getMinutes())
    }
    function headline(run) {
        var reply = (run.results || []).filter(function (r) { return r.test === "reply" })[0]
        var speed = reply ? (reply.figures || []).filter(function (f) { return f.key === "writeSpeed" })[0] : null
        var chat = (run.results || []).filter(function (r) { return r.test === "short" })[0]
        var first = chat ? (chat.figures || []).filter(function (f) { return f.key === "firstToken" })[0] : null
        return (first ? value(first.median, "s") + " first token" : "") + (first && speed ? " · " : "") + (speed ? value(speed.median, "tok/s") : "")
    }
    readonly property var verdictColors: ({ better: "#3fb950", worse: "#ef4444", same: "#8b8b8b", unknown: "#8b8b8b" })
    function verdictText(row) {
        if (row.verdict === "same") return "No real difference"
        if (row.verdict === "unknown") return "—"
        var change = Format.has(row.change) ? Math.abs(row.change * 100) : null
        return (row.verdict === "better" ? "Better" : "Worse") + (change !== null ? " by " + (change < 10 ? change.toFixed(1) : Math.round(change)) + "%" : "")
    }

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
                Label { text: "Tuning Lab"; font.pixelSize: 26; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.6
                    text: "The same batch of requests every time, so you can change one thing on your server, run it again and see what it did. Tokenmeter never changes the server itself."
                }
            }
            MachinePicker { backend: page.backend }
        }

        Card {
            Layout.fillWidth: true
            accent: page.progress ? "#3b82f6" : "transparent"
            ColumnLayout {
                width: parent.width; spacing: 10
                Label { text: "Batch Test"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; opacity: 0.6
                    visible: page.lab !== null && (page.lab.servers || []).length === 0 && !page.progress
                    text: "No server with a model loaded is up on this computer. Start one, or add one under Engines."
                }
                GridLayout {
                    Layout.fillWidth: true
                    visible: !page.progress && page.choice !== null
                    columns: 2; columnSpacing: 14; rowSpacing: 8
                    Label { text: "Server"; font.pixelSize: 12; opacity: 0.6 }
                    ComboBox {
                        Layout.fillWidth: true
                        model: page.lab ? page.lab.servers || [] : []
                        textRole: "title"
                        currentIndex: Math.max(0, (page.lab ? page.lab.servers || [] : []).findIndex(function (s) { return page.choice && s.id === page.choice.id }))
                        onActivated: function (index) { page.server = page.lab.servers[index].id }
                    }
                    Label { text: "Request sizes"; font.pixelSize: 12; opacity: 0.6 }
                    RowLayout {
                        spacing: 4
                        Button { text: "Fixed"; checkable: true; checked: page.basis === "synthetic"; onClicked: page.basis = "synthetic"; font.pixelSize: 12 }
                        Button {
                            text: "Like Your Traffic"; checkable: true; checked: page.basis === "traffic"; onClicked: page.basis = "traffic"; font.pixelSize: 12
                            enabled: page.choice !== null && page.choice.traffic >= (page.lab ? page.lab.minimumTraffic : 10)
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: enabled ? "Prompt and answer sizes taken from this server's logged requests over 14 days. No prompt text is kept; the words are the lab's own."
                                : "Needs at least " + (page.lab ? page.lab.minimumTraffic : 10) + " logged requests for this model."
                        }
                        Label {
                            leftPadding: 8; font.pixelSize: 11; opacity: 0.55
                            text: page.basis === "synthetic" ? "200 and 8,000 prompt tokens, 64 and 512 written" : "Sized like " + (page.choice ? page.choice.traffic : 0) + " recent requests"
                        }
                    }
                    Label { text: "Length"; font.pixelSize: 12; opacity: 0.6 }
                    RowLayout {
                        spacing: 4
                        Button { text: "Full"; checkable: true; checked: page.mode === "full"; onClicked: page.mode = "full"; font.pixelSize: 12 }
                        Button { text: "Quick"; checkable: true; checked: page.mode === "quick"; onClicked: page.mode = "quick"; font.pixelSize: 12 }
                        Label {
                            leftPadding: 8; font.pixelSize: 11; opacity: 0.55
                            text: page.mode === "full" ? "Six tests, five repeats each after a warm-up. A few minutes of full load."
                                : "Five tests, three repeats each, without Four at Once."
                        }
                    }
                    Label { text: "What changed"; font.pixelSize: 12; opacity: 0.6 }
                    TextField {
                        id: noteField
                        Layout.fillWidth: true
                        placeholderText: "Since the last run, such as \"context 32k → 16k\" (optional)"
                    }
                }
                Repeater {
                    model: page.progress ? page.progress.checks || [] : page.choice ? page.choice.checks || [] : []
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; color: "#f59e0b"; text: "⚠ " + modelData }
                }
                RowLayout {
                    Layout.fillWidth: true
                    visible: !page.progress
                    Button { text: "Run Test"; highlighted: true; enabled: page.choice !== null; onClicked: page.start() }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; color: "#ef4444"
                        text: page.error || (page.lab && page.lab.problem ? page.lab.problem : "")
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true; spacing: 6
                    visible: page.progress !== null
                    Label {
                        text: page.progress ? "Testing " + page.progress.model + " on " + page.progress.engine + ": " + page.progress.step : ""
                        font.pixelSize: 13
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        ProgressBar {
                            Layout.fillWidth: true
                            from: 0; to: page.progress ? page.progress.total : 1; value: page.progress ? page.progress.done : 0
                        }
                        Button { text: "Stop"; onClicked: page.stop() }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.5
                    text: "Temperature 0 and fixed answer lengths. The lab's requests are kept out of Usage, Gizmo and the Performance history. It measures speed and energy only, not how good the answers are."
                }
            }
        }

        Card {
            Layout.fillWidth: true
            ColumnLayout {
                width: parent.width; spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Runs"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Label { text: "Pick two to compare; A is the earlier."; font.pixelSize: 11; opacity: 0.55; visible: page.runs.length > 1 }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; opacity: 0.6
                    visible: page.runs.length === 0
                    text: "No runs yet. Run the test once before you change anything, so later runs have something to compare with."
                }
                RowLayout {
                    Layout.fillWidth: true; Layout.leftMargin: 8; Layout.rightMargin: 8; spacing: 12
                    visible: page.runs.length > 0
                    Label { text: ""; Layout.preferredWidth: 22 }
                    Label { text: "When"; font.pixelSize: 11; opacity: 0.55; Layout.preferredWidth: 100 }
                    Label { text: "Model"; font.pixelSize: 11; opacity: 0.55; Layout.preferredWidth: 200 }
                    Label { text: "What changed"; font.pixelSize: 11; opacity: 0.55; Layout.fillWidth: true }
                    Label { text: "Short chat · long reply"; font.pixelSize: 11; opacity: 0.55; Layout.preferredWidth: 210; horizontalAlignment: Text.AlignRight }
                    Label { text: ""; Layout.preferredWidth: 24 }
                }
                Repeater {
                    model: page.runs
                    Rectangle {
                        readonly property int slot: page.picked.indexOf(modelData.id)
                        Layout.fillWidth: true
                        implicitHeight: 34; radius: 6
                        color: slot >= 0 ? Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.18)
                             : hover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                        HoverHandler { id: hover }
                        TapHandler { onTapped: page.toggle(modelData.id) }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 12
                            Rectangle {
                                Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11
                                color: slot === 0 ? "#3b82f6" : slot === 1 ? "#a855f7" : "transparent"
                                border.width: slot >= 0 ? 0 : 1
                                border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.3)
                                Label { anchors.centerIn: parent; text: slot === 0 ? "A" : slot === 1 ? "B" : ""; color: "white"; font.pixelSize: 11; font.bold: true }
                            }
                            Label { text: page.when(modelData.started); font.pixelSize: 12; Layout.preferredWidth: 100 }
                            Label {
                                Layout.preferredWidth: 200; elide: Text.ElideRight; font.pixelSize: 12
                                text: modelData.model + " · " + modelData.engine + (modelData.machine ? " · " + modelData.machine : "")
                            }
                            Label {
                                Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 12
                                text: (modelData.noisy || []).length > 0 ? "⚠ " + (modelData.note || "") : (modelData.note || "—")
                                color: (modelData.noisy || []).length > 0 ? "#f59e0b" : palette.text
                                opacity: modelData.note ? 1 : 0.5
                                ToolTip.visible: tipHover.hovered && (modelData.noisy || []).length > 0
                                ToolTip.text: (modelData.noisy || []).join("\n")
                                HoverHandler { id: tipHover }
                            }
                            Label {
                                Layout.preferredWidth: 210; horizontalAlignment: Text.AlignRight; font.pixelSize: 12; font.family: "monospace"
                                text: page.headline(modelData) + (modelData.mode === "quick" ? " (quick)" : "")
                            }
                            ToolButton {
                                Layout.preferredWidth: 24; text: "✕"; font.pixelSize: 11; opacity: 0.6
                                visible: !modelData.machine
                                onClicked: page.remove(modelData.id)
                                ToolTip.visible: hovered; ToolTip.text: "Delete this run"
                            }
                        }
                    }
                }
            }
        }

        // Two runs side by side.
        Card {
            Layout.fillWidth: true
            visible: page.comparison !== null
            ColumnLayout {
                width: parent.width; spacing: 8
                Label { text: "A Against B"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 13
                    text: page.comparison ? page.comparison.headline : ""
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; opacity: 0.7
                    readonly property var b: page.comparison ? page.run(page.comparison.b) : null
                    visible: b !== null && !!b.note
                    text: b && b.note ? "B's change: " + b.note : ""
                }
                Repeater {
                    model: page.comparison ? page.comparison.warnings : []
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; color: "#f59e0b"; text: "⚠ " + modelData }
                }
                Repeater {
                    model: {
                        var tests = []
                        var rows = page.comparison ? page.comparison.rows : []
                        for (var i = 0; i < rows.length; i++) if (tests.indexOf(rows[i].testTitle) < 0) tests.push(rows[i].testTitle)
                        return tests
                    }
                    ColumnLayout {
                        id: group
                        Layout.fillWidth: true; Layout.topMargin: 6; spacing: 4
                        readonly property string test: modelData
                        Label { text: group.test; font.pixelSize: 12; font.weight: Font.DemiBold }
                        Repeater {
                            model: (page.comparison ? page.comparison.rows : []).filter(function (row) { return row.testTitle === group.test })
                            RowLayout {
                                Layout.fillWidth: true; spacing: 12
                                Label { text: modelData.title; font.pixelSize: 12; Layout.preferredWidth: 220; elide: Text.ElideRight }
                                Label {
                                    text: page.value(modelData.a, modelData.unit); font.pixelSize: 12; font.family: "monospace"
                                    Layout.preferredWidth: 120; horizontalAlignment: Text.AlignRight
                                    ToolTip.visible: aHover.hovered && Format.has(modelData.aLow)
                                    ToolTip.text: "A's repeats: " + page.value(modelData.aLow, modelData.unit) + " – " + page.value(modelData.aHigh, modelData.unit)
                                    HoverHandler { id: aHover }
                                }
                                Label {
                                    text: page.value(modelData.b, modelData.unit); font.pixelSize: 12; font.family: "monospace"
                                    Layout.preferredWidth: 120; horizontalAlignment: Text.AlignRight
                                    ToolTip.visible: bHover.hovered && Format.has(modelData.bLow)
                                    ToolTip.text: "B's repeats: " + page.value(modelData.bLow, modelData.unit) + " – " + page.value(modelData.bHigh, modelData.unit)
                                    HoverHandler { id: bHover }
                                }
                                Label {
                                    Layout.fillWidth: true; font.pixelSize: 12
                                    text: page.verdictText(modelData); color: page.verdictColors[modelData.verdict]
                                }
                                Label { text: modelData.grade; font.pixelSize: 11; opacity: 0.5 }
                            }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.5; Layout.topMargin: 6
                    text: "Medians of the repeats. A gap no wider than the two runs' own spread (hover a figure for it), or under 3%, is no real difference. Energy is the whole machine's draw above its idle before the run."
                }
            }
        }

        // One run's figures, with their spread.
        Card {
            id: runCard
            Layout.fillWidth: true
            visible: page.picked.length === 1 && page.run(page.picked[0]) !== null
            readonly property var shown: page.picked.length === 1 ? page.run(page.picked[0]) : null
            ColumnLayout {
                width: parent.width; spacing: 8
                Label { text: "Run Figures"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 12; opacity: 0.7
                    readonly property var shown: runCard.shown
                    text: shown ? shown.model + " on " + shown.engine + ", " + shown.repeats + " repeats per test. " + (shown.shape.note || "")
                          + (Format.has(shown.idleWatts) ? " Idle draw " + Math.round(shown.idleWatts) + " W." : "") : ""
                }
                Repeater {
                    model: runCard.shown ? runCard.shown.results : []
                    ColumnLayout {
                        id: result
                        Layout.fillWidth: true; Layout.topMargin: 6; spacing: 4
                        readonly property var info: modelData
                        Label { text: result.info.test === "short" ? "Short Chat" : result.info.test === "cold" ? "Long Prompt, Cold" : result.info.test === "warm" ? "Long Prompt, Warm"
                                    : result.info.test === "reply" ? "Long Reply" : result.info.test === "two" ? "Two at Once" : "Four at Once"
                                font.pixelSize: 12; font.weight: Font.DemiBold }
                        Label {
                            visible: !!result.info.problem; color: "#ef4444"; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.Wrap
                            text: result.info.problem || ""
                        }
                        Repeater {
                            model: result.info.figures
                            RowLayout {
                                Layout.fillWidth: true; spacing: 12
                                Label { text: modelData.title; font.pixelSize: 12; Layout.preferredWidth: 220 }
                                Label { text: page.value(modelData.median, modelData.unit); font.pixelSize: 12; font.family: "monospace"; Layout.preferredWidth: 120; horizontalAlignment: Text.AlignRight }
                                Label { text: page.spread(modelData); font.pixelSize: 11; opacity: 0.55; Layout.fillWidth: true }
                                Label { text: modelData.grade; font.pixelSize: 11; opacity: 0.5 }
                            }
                        }
                    }
                }
            }
        }
    }
}
