import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The Insights section: what Tokenmeter noticed on its own. Overview leads with what needs attention and the
// models still learning their normal; Anomalies lists every drift from normal and engine-reported fact with its
// evidence; History keeps every finding's moments and every change seen (restarts, new versions and context sizes,
// models loaded for the first time, machines that stopped answering). Insights notice; the Doctor investigates.
Flickable {
    id: page
    property Backend backend
    property string tab: "overview"
    signal doctorRequested()
    signal actionRequested(string action)
    readonly property var tones: Format.tones(palette.window)
    readonly property var report: backend.insights || ({})
    readonly property var open: report.open || []
    readonly property var recent: report.recent || []
    readonly property var learning: report.learning || []
    readonly property var levels: [
        { id: "conservative", title: "Conservative" }, { id: "normal", title: "Normal" }, { id: "aggressive", title: "Aggressive" }
    ]
    readonly property var forecastReport: report.forecasts || ({})
    readonly property var forecasts: forecastReport.forecasts || []
    readonly property var record: forecastReport.record || []
    readonly property var history: backend.insightsHistory || ({})
    property string historyFilter: "all"
    readonly property var historyEvents: (history.events || []).filter(function (e) {
        return historyFilter === "all" || (historyFilter === "changes" ? e.type === "change" : e.type === "finding")
    })
    readonly property var historyDays: {
        var days = [], byDay = {}
        var today = new Date(); today.setHours(0, 0, 0, 0)
        for (var i = 0; i < historyEvents.length; i++) {
            var event = historyEvents[i], time = new Date(event.time), day = new Date(time)
            day.setHours(0, 0, 0, 0)
            var ago = Math.round((today - day) / 86400000)
            var title = ago === 0 ? "Today" : ago === 1 ? "Yesterday" : day.toLocaleDateString(Qt.locale(), ago < 7 ? "dddd" : "ddd d MMM")
            if (!byDay[title]) { byDay[title] = { title: title, events: [] }; days.push(byDay[title]) }
            byDay[title].events.push(event)
        }
        return days
    }
    function toneColor(name) { return name === "amber" ? tones.amber : name === "green" ? tones.green : name === "grey" ? tones.grey : tones.blue }
    // The connected machines whose findings, forecasts and History are put together with this machine's.
    readonly property var fleet: report.fleet || []
    readonly property var outlooks: {
        var others = forecastReport.outlooks || []
        var here = forecastReport.outlook ? [others.length > 0 ? Object.assign({}, forecastReport.outlook, { machine: "this machine" }) : forecastReport.outlook] : []
        return here.concat(others)
    }
    readonly property var visibilityReport: backend.visibility || ({})
    // Targets (GET /targets): what the user declared good, and how each stands; what the Add Target form holds.
    property var targetsAnswer: ({})
    readonly property var targetRows: targetsAnswer.targets || []
    readonly property int burningTargets: targetRows.filter(function (t) { return t.status && ["burningFast", "burningSteadily", "usedUp"].indexOf(t.status.state) >= 0 }).length
    property string targetProblem: ""
    property string targetCheck: ""
    property string targetNormal: ""
    readonly property var figures: [
        { id: "firstToken", title: "Time to First Token", unit: "s", under: true, percent: 95 },
        { id: "writeSpeed", title: "Writing Speed", unit: "tok/s", under: false, percent: 90 },
        { id: "wholeRequest", title: "Whole Request", unit: "s", under: true, percent: 95 },
        { id: "success", title: "Successful Requests", unit: "", under: false, percent: 99 },
        { id: "up", title: "Server Answering", unit: "", under: false, percent: 99.5 }
    ]
    // The Add Target Server menu, as TargetsAnswer.choices has it (App/TargetStore.swift): every server on every
    // machine, then each machine that can be set with its "All Servers" and its servers.
    readonly property var targetMachines: targetsAnswer.machines || [{ id: "", name: targetsAnswer.machine || "", here: true, canSet: true, servers: targetsAnswer.servers || [] }]
    readonly property var targetChoices: {
        var settable = targetMachines.filter(function (m) { return m.canSet })
        var alone = settable.length < 2
        var list = []
        function models(servers) {
            var seen = {}
            servers.forEach(function (s) { (s.models || []).forEach(function (m) { seen[m] = true }) })
            return Object.keys(seen).sort()
        }
        if (!alone) {
            var all = []
            settable.forEach(function (m) { all = all.concat(m.servers || []) })
            list.push({ label: "All Servers on Every Machine", machine: "all", server: "*", models: models(all) })
        }
        settable.forEach(function (m) {
            var suffix = alone ? "" : " on " + m.name
            var machine = m.here ? "" : m.id
            list.push({ label: "All Servers" + suffix, machine: machine, server: "*", models: models(m.servers || []) })
            ;(m.servers || []).forEach(function (s) { list.push({ label: s.server + suffix, machine: machine, server: s.server, models: s.models || [] }) })
        })
        return list
    }
    // What the other machines say about setting their targets from here.
    readonly property var targetNotes: targetMachines.filter(function (m) { return !!m.note }).map(function (m) { return m.name + ": " + m.note })
    function targetCanChange(row) {
        if (!row.machineID) return true
        var found = targetMachines.filter(function (m) { return m.id === row.machineID })[0]
        return !!(found && found.canSet)
    }
    function targetChange(row, change) {
        change.id = row.id
        if (row.machineID) change.machine = row.machineID
        changeTarget(change)
    }
    function loadTargets() { backend.get("/targets", function (answer) { if (answer) page.targetsAnswer = answer }) }
    function changeTarget(change) {
        backend.send("POST", "/targets", change, function (error, answer) {
            page.targetProblem = error
            if (answer) page.targetsAnswer = answer
        })
    }
    function stateTag(state) {
        return ({ burningFast: ["Burning Fast", tones.red], burningSteadily: ["Burning", tones.amber], usedUp: ["Budget Used Up", tones.amber],
                  ok: ["Within Budget", tones.green], tooFew: ["Too Few to Judge", tones.grey], nothing: ["Nothing Yet", tones.grey] })[state] || ["Not Judged Yet", tones.grey]
    }
    Component.onCompleted: loadTargets()
    Timer {
        interval: 15000; repeat: true
        running: page.visible && page.backend.running && page.tab === "targets"
        onTriggered: page.loadTargets()
    }
    function cellColor(state) {
        return state === "good" ? tones.green : state === "partial" ? tones.amber : state === "timed" || state === "switchable" ? tones.blue : tones.grey
    }
    Timer {
        interval: 15000; repeat: true; triggeredOnStart: true
        running: page.visible && page.backend.running && page.tab === "visibility"
        onTriggered: page.backend.refreshVisibility()
    }
    Timer {
        interval: 15000; repeat: true; triggeredOnStart: true
        running: page.visible && page.backend.running && page.tab === "history"
        onTriggered: page.backend.refreshHistory()
    }
    readonly property real columnWidth: Math.min(1100, width - 48)
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    // The Doctor's finding about the same model or server, if it has one now.
    function hasDoctor(insight) {
        var found = report.doctor || []
        for (var i = 0; i < found.length; i++) {
            var subject = found[i].subject
            if (insight.machine) return false
            if (subject === insight.model || subject === insight.server || (!subject && insight.kind === "slower")) return true
        }
        return false
    }
    function lasted(insight) {
        var end = new Date(insight.resolved || insight.updated), start = new Date(insight.opened)
        var minutes = Math.max(1, Math.round((end - start) / 60000))
        return minutes < 120 ? "lasted " + minutes + " min" : "lasted " + Math.round(minutes / 60) + " h"
    }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            spacing: 2
            Layout.fillWidth: true
            Label { text: "Insights"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: "What Tokenmeter noticed on its own: each model against its own normal, and what the engines report. Insights notice; the Doctor investigates."
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 0
            Repeater {
                model: [{ id: "overview", title: "Overview" }, { id: "anomalies", title: "Anomalies" + (page.open.length > 0 ? " · " + page.open.length : "") },
                        { id: "forecasts", title: "Forecasts" + (page.forecasts.length > 0 ? " · " + page.forecasts.length : "") },
                        { id: "targets", title: "Targets" + (page.burningTargets > 0 ? " · " + page.burningTargets : "") },
                        { id: "history", title: "History" }, { id: "visibility", title: "Visibility" }]
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.tab === modelData.id
                    objectName: "figure:insights." + modelData.id
                    flat: !checked
                    onClicked: { page.tab = modelData.id; if (modelData.id === "targets") page.loadTargets() }
                }
            }
            Item { Layout.fillWidth: true }
            Label { text: "Sensitivity"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); rightPadding: 8 }
            ComboBox {
                id: level
                objectName: "figure:insights.sensitivity"
                model: page.levels
                textRole: "title"
                currentIndex: Math.max(0, page.levels.findIndex(function (l) { return l.id === (page.report.sensitivity || "normal") }))
                onActivated: function (index) { page.backend.setSensitivity(page.levels[index].id) }
                ToolTip.visible: hovered; ToolTip.delay: 600
                ToolTip.text: "Conservative finds less than Normal; Aggressive finds more. Changing it re-runs the rules over the stored history. What an engine reports shows at every level."
            }
        }

        // MARK: Overview
        Card {
            Layout.fillWidth: true
            visible: page.tab === "overview"
            padding: 22
            Flow {
                width: parent.width
                spacing: 28
                Stat { objectName: "figure:insights.attention"; title: "Need Attention"; valueSize: 22; value: String(page.open.length); tint: page.open.length > 0 ? page.tones.amber : page.tones.green }
                Stat { objectName: "figure:insights.high"; title: "High Priority"; valueSize: 22; value: String(page.open.filter(function (i) { return i.priority >= 2 }).length) }
                Stat { objectName: "figure:insights.learning"; title: "Still Learning"; valueSize: 22; value: String(page.learning.length) }
                Stat { objectName: "figure:insights.resolved"; title: "Resolved Today"; valueSize: 22; value: String(page.recent.filter(function (i) { return i.state === "resolved" }).length) }
            }
        }
        Repeater {
            model: page.tab === "overview" ? page.outlooks : []
            OutlookCard {
                Layout.fillWidth: true
                outlook: modelData
                objectName: "figure:insights.outlook"
                onForecastsRequested: page.tab = "forecasts"
            }
        }
        Card {
            Layout.fillWidth: true
            visible: page.open.length === 0 && (page.tab === "overview" || page.tab === "anomalies")
            Column {
                width: parent.width; spacing: 6; topPadding: 18; bottomPadding: 18
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: page.tab === "overview" ? "Nothing Needs Attention" : "No Anomalies"; font.pixelSize: Look.px(16); font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "Every model with enough history is within its normal, and no engine reports trouble."
                }
            }
        }
        Repeater {
            model: page.open
            InsightCard {
                Layout.fillWidth: true
                visible: page.tab === "overview" || page.tab === "anomalies"
                insight: modelData
                expanded: page.tab === "anomalies"
                doctor: page.hasDoctor(modelData)
                backend: page.backend
                onDoctorRequested: page.doctorRequested()
                onActionRequested: function (action) { page.actionRequested(action) }
            }
        }
        // MARK: Which connected machines are in it, and which keep theirs to themselves.
        Card {
            Layout.fillWidth: true
            visible: page.tab !== "visibility" && (page.fleet.length > 0 || (page.report.notSharing || []).length > 0)
            ColumnLayout {
                width: parent.width
                spacing: 6
                Label { text: "Across the Fleet"; font.bold: true }
                Label {
                    visible: page.fleet.length > 0
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    text: "This machine's findings, forecasts and history, with " + page.fleet.map(function (m) { return m.name }).join(", ") + "'s. Each one from another machine says where it is; it is marked normal there."
                }
                Label {
                    visible: (page.report.notSharing || []).length > 0
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: (page.report.notSharing || []).join(", ") + ((page.report.notSharing || []).length === 1 ? " doesn't share its usage history, so its findings stay there. Put it in this machine's mesh" : " don't share their usage history, so their findings stay there. Put them in this machine's mesh") + " on the Mesh page to see them here."
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.tab === "overview" && page.learning.length > 0
            ColumnLayout {
                width: parent.width
                spacing: 8
                Label { text: "Still Learning Their Normal"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "A model is judged only against its own history. Until it has enough, nothing about it is called unusual."
                }
                Repeater {
                    model: page.learning
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Label { text: modelData.model; font.pixelSize: Look.px(12); elide: Text.ElideMiddle; Layout.preferredWidth: 260 }
                        Label { text: modelData.engine + " · " + modelData.server + (modelData.machine ? " · on " + modelData.machine : ""); font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.fillWidth: true; elide: Text.ElideRight }
                        Label {
                            text: modelData.requests + " of " + modelData.needRequests + " requests · " + modelData.days.toFixed(1) + " of " + modelData.needDays.toFixed(0) + " days"
                            font.pixelSize: Look.px(11); font.family: "monospace"; opacity: Look.dim(0.7)
                        }
                        Meter {
                            Layout.preferredWidth: 80
                            fraction: Math.min(1, Math.min(modelData.requests / Math.max(1, modelData.needRequests), modelData.days / Math.max(0.1, modelData.needDays)))
                            tint: page.tones.blue
                        }
                    }
                }
            }
        }

        // MARK: Anomalies: what closed today.
        Card {
            Layout.fillWidth: true
            visible: page.tab === "anomalies" && page.recent.length > 0
            ColumnLayout {
                width: parent.width
                spacing: 8
                Label { text: "Earlier Today"; font.bold: true }
                Repeater {
                    model: page.recent
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Label {
                            text: modelData.state === "normal" ? "Marked normal" : "Resolved"
                            color: modelData.state === "normal" ? palette.text : page.tones.green
                            opacity: modelData.state === "normal" ? 0.6 : 1
                            font.pixelSize: Look.px(11); font.weight: Font.DemiBold; Layout.preferredWidth: 100
                        }
                        Label { text: modelData.title; font.pixelSize: Look.px(12) }
                        Label { text: [modelData.model, modelData.engine, modelData.server, modelData.machine ? "on " + modelData.machine : ""].filter(function (s) { return !!s }).join(" · "); font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.fillWidth: true; elide: Text.ElideRight }
                        Label { text: page.lasted(modelData); font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    }
                }
            }
        }
    
        // MARK: Forecasts: what is likely to happen next, and how far each kind has been right.
        Label {
            visible: page.tab === "forecasts"
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
            text: "What is likely to happen next. Every item here is a prediction, not an engine-reported fact."
        }
        Card {
            Layout.fillWidth: true
            visible: page.tab === "forecasts"
            ColumnLayout {
                width: parent.width
                spacing: 8
                Label { text: "Track Record"; font.bold: true }
                Label { text: "How past forecasts turned out on each machine, last 30 days"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                Label {
                    visible: page.record.length === 0
                    text: "No forecast has come due yet. Each is scored when its time comes, and a kind notifies only once most of its forecasts held."
                    font.pixelSize: Look.px(11); wrapMode: Text.Wrap; Layout.fillWidth: true
                }
                Repeater {
                    model: page.record
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Label { text: modelData.label + (modelData.machine ? " · " + modelData.machine : ""); font.pixelSize: Look.px(12); Layout.preferredWidth: 260; elide: Text.ElideRight }
                        Label { text: modelData.held + " of " + modelData.scored + " held"; font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 130 }
                        Label { text: modelData.note; font.pixelSize: Look.px(11); color: page.toneColor(modelData.tone); Layout.fillWidth: true }
                    }
                }
            }
        }
        Card {
            Layout.fillWidth: true
            visible: page.tab === "forecasts" && page.forecasts.length === 0
            Column {
                width: parent.width; spacing: 6; topPadding: 18; bottomPadding: 18
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing Forecast"; font.pixelSize: Look.px(16); font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "Nothing is heading for a limit within the hour, and no slow trend stands out over the last two weeks."
                }
            }
        }
        Repeater {
            model: page.tab === "forecasts" ? page.forecasts : []
            ForecastCard { Layout.fillWidth: true; forecast: modelData }
        }
        Label {
            visible: page.tab === "forecasts" && (page.forecastReport.notForecast || []).length > 0
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
            text: "Not forecast: " + (page.forecastReport.notForecast || []).join("; ") + "."
        }

        // MARK: Targets: what the user says good is, its error budget and how fast it burns (App/Targets.swift).
        Label {
            visible: page.tab === "targets"
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
            text: "Insights say what is unusual; a target says what is acceptable. Each is judged on requests that already happened, by the service of the machine that serves the model, and alerts when it burns its budget: Critical when fast (14× over the last hour), Warning when steady (3× over 6 hours) or used up."
        }
        Repeater {
            model: page.tab === "targets" ? page.targetRows : []
            Card {
                id: targetCard
                Layout.fillWidth: true
                readonly property var status: modelData.status || ({})
                readonly property var tag: page.stateTag(status.state)
                ColumnLayout {
                    width: parent.width
                    spacing: 8
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Label { text: modelData.sentence; font.bold: true; Layout.fillWidth: true; wrapMode: Text.Wrap }
                        Label {
                            text: tag[0]; font.pixelSize: Look.px(11); font.bold: true; color: tag[1]
                            leftPadding: 6; rightPadding: 6; topPadding: 1; bottomPadding: 1
                            background: Rectangle { color: "transparent"; radius: 4; border.width: 1; border.color: parent.color }
                        }
                    }
                    Label { text: modelData.scope + (modelData.machine ? " on " + modelData.machine : "") + " · over " + modelData.days + " day" + (modelData.days === 1 ? "" : "s"); font.pixelSize: Look.px(12); opacity: Look.dim(0.7) }
                    // The budget left: a bar that empties as misses spend it.
                    RowLayout {
                        Layout.fillWidth: true
                        visible: status.budgetLeft !== undefined
                        spacing: 10
                        Rectangle {
                            Layout.fillWidth: true; height: 8; radius: 4; color: Qt.rgba(1, 1, 1, 0.08)
                            Rectangle {
                                width: parent.width * Math.max(0, Math.min(1, status.budgetLeft || 0)); height: parent.height; radius: 4
                                color: (status.budgetLeft || 0) > 0.5 ? page.tones.green : (status.budgetLeft || 0) > 0 ? page.tones.amber : page.tones.red
                            }
                        }
                        Label { text: Math.max(0, Math.round((status.budgetLeft || 0) * 100)) + "% of budget left"; font.pixelSize: Look.px(12) }
                        Label {
                            visible: Format.has(status.burn1h) || Format.has(status.burn6h)
                            text: "Burn " + Format.burn(status.burn1h) + " 1 h · " + Format.burn(status.burn6h) + " 6 h"
                            font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                            ToolTip.visible: burnHover.hovered; ToolTip.delay: 400
                            ToolTip.text: "How fast the budget is spent: 1× spends it exactly by the window's end. 14× over an hour (and still over the last 5 minutes) is Critical; 3× over 6 hours (and the last 30 minutes) a Warning."
                            HoverHandler { id: burnHover }
                        }
                    }
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: modelData.text }
                    Repeater {
                        model: status.misses || []
                        Label {
                            font.pixelSize: Look.px(11); opacity: Look.dim(0.7); font.family: "monospace"
                            text: Qt.formatDateTime(new Date(modelData.time * 1000), "MMM d hh:mm") + "  "
                                + (modelData.value === undefined ? "failed" : modelData.value.toFixed(targetCard.figureUnit === "min down" || modelData.value >= 10 ? 0 : 2) + " " + targetCard.figureUnit)
                                + (modelData.model ? "  " + modelData.model : "") + (modelData.client ? "  " + modelData.client : "")
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Switch {
                            text: "Alert"
                            checked: modelData.alert !== false
                            enabled: page.backend.connected && page.targetCanChange(modelData)
                            onToggled: page.targetChange(modelData, { action: "update", alert: checked })
                        }
                        Item { Layout.fillWidth: true }
                        Button { text: "Remove"; flat: true; enabled: page.backend.connected && page.targetCanChange(modelData); onClicked: page.targetChange(modelData, { action: "remove" }) }
                    }
                }
                readonly property string figureUnit: modelData.figure === "up" ? "min down" : modelData.figure === "writeSpeed" ? "tok/s" : modelData.figure === "success" ? "" : "s"
            }
        }
        Label {
            visible: page.tab === "targets" && page.targetRows.length === 0
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; opacity: Look.dim(0.6); topPadding: 8
            text: "No targets yet. Add one below: Start From Normal fills in what the last week's requests suggest."
        }
        // Add Target: server, model, figure, value and share; Start From Normal and Check Against Last Week only read.
        Card {
            id: addTarget
            Layout.fillWidth: true
            visible: page.tab === "targets"
            readonly property var choices: page.targetChoices
            readonly property var choice: choices[serverBox.currentIndex] || ({})
            readonly property var figure: page.figures[figureBox.currentIndex] || page.figures[0]
            function input() {
                var change = { server: choice.server || "", figure: figure.id, percent: parseFloat(percentField.text), days: [1, 7, 30][daysBox.currentIndex] }
                if (choice.machine) change.machine = choice.machine
                if (figure.id !== "up" && modelBox.currentIndex > 0) change.model = modelBox.currentText
                if (figure.unit !== "") change.threshold = parseFloat(valueField.text)
                return change
            }
            ColumnLayout {
                width: parent.width
                spacing: 8
                Label { text: "Add Target"; font.bold: true }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    ComboBox {
                        id: serverBox
                        Layout.fillWidth: true; Layout.preferredWidth: 1
                        model: addTarget.choices.map(function (c) { return c.label })
                    }
                    ComboBox {
                        id: modelBox
                        Layout.fillWidth: true; Layout.preferredWidth: 1
                        enabled: addTarget.figure.id !== "up"
                        model: ["Every Model"].concat(addTarget.choice.models || [])
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    ComboBox {
                        id: figureBox
                        Layout.preferredWidth: 210
                        model: page.figures.map(function (f) { return f.title })
                        onActivated: { percentField.text = String(page.figures[currentIndex].percent); page.targetNormal = ""; page.targetCheck = "" }
                    }
                    Label { text: addTarget.figure.under ? "Under" : "At Least"; visible: addTarget.figure.unit !== "" }
                    TextField { id: valueField; implicitWidth: 70; visible: addTarget.figure.unit !== ""; text: "2"; inputMethodHints: Qt.ImhFormattedNumbersOnly }
                    Label { text: addTarget.figure.unit; visible: addTarget.figure.unit !== "" }
                    Label { text: "For" }
                    TextField { id: percentField; implicitWidth: 60; text: "95"; inputMethodHints: Qt.ImhFormattedNumbersOnly }
                    Label { text: addTarget.figure.id === "up" ? "% of the Time, Over" : "% of Requests, Over" }
                    ComboBox { id: daysBox; model: ["1 Day", "7 Days", "30 Days"]; currentIndex: 1 }
                    Item { Layout.fillWidth: true }
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Button {
                        text: "Start From Normal"
                        visible: addTarget.figure.unit !== ""
                        enabled: page.backend.connected && serverBox.count > 0
                        onClicked: {
                            var change = addTarget.input()
                            page.backend.get("/targets/normal?server=" + encodeURIComponent(change.server) + "&figure=" + change.figure
                                             + (change.model ? "&model=" + encodeURIComponent(change.model) : "")
                                             + (change.machine ? "&machine=" + encodeURIComponent(change.machine) : ""), function (answer) {
                                if (!answer) return
                                if (answer.value !== null && answer.value !== undefined) valueField.text = String(answer.value)
                                page.targetNormal = answer.why
                            })
                        }
                    }
                    Button {
                        text: "Check Against Last Week"
                        enabled: page.backend.connected && serverBox.count > 0
                        onClicked: page.backend.send("POST", "/targets/check", addTarget.input(), function (error, answer) {
                            page.targetCheck = error !== "" ? error : answer.sentence
                        })
                    }
                    Item { Layout.fillWidth: true }
                    Button {
                        text: "Add Target"
                        highlighted: true
                        enabled: page.backend.connected && serverBox.count > 0
                        onClicked: {
                            var change = addTarget.input()
                            change.action = "add"
                            page.changeTarget(change)
                            page.targetCheck = ""; page.targetNormal = ""
                        }
                    }
                }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.75); text: page.targetNormal; visible: text !== "" }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: page.targetCheck; visible: text !== "" }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.red; text: page.targetProblem; visible: text !== "" }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: (page.targetsAnswer.results || []).join("\n"); visible: text !== "" }
                Repeater {
                    model: page.targetNotes
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: modelData }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    visible: addTarget.choices.length <= 1
                    text: "No server has been seen on this machine or the machines of its mesh yet. Targets are judged on the machine that serves the model."
                }
            }
        }

        // MARK: Visibility: how much of each engine Tokenmeter can see, and what would show more.
        Label {
            visible: page.tab === "visibility"
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
            text: "How much of each engine Tokenmeter can actually see, and what would let it see more."
        }
        Card {
            Layout.fillWidth: true
            visible: page.tab === "visibility"
            ColumnLayout {
                width: parent.width
                spacing: 10
                Label { text: "Telemetry Coverage Across the Fleet"; font.bold: true }
                Label {
                    text: (page.visibilityReport.engines || 0) + " engine" + (page.visibilityReport.engines === 1 ? "" : "s") + " on " + (page.visibilityReport.machines || 0) + " machine" + (page.visibilityReport.machines === 1 ? "" : "s")
                    font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                }
                Label {
                    visible: (page.visibilityReport.rows || []).length === 0
                    text: "No engine is running. Each one shows here once it answers."
                    font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                }
                // The header, laid out like the rows below so the columns line up.
                RowLayout {
                    visible: (page.visibilityReport.rows || []).length > 0
                    Layout.fillWidth: true
                    spacing: 12
                    Label { text: "Engine"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.fillWidth: true }
                    Repeater {
                        model: ["Request activity", "Throughput", "Latency", "Queue", "Memory", "Cache", "Hardware"]
                        Label { text: modelData; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.preferredWidth: 78; wrapMode: Text.Wrap }
                    }
                    Label { text: "Visible"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.preferredWidth: 60; horizontalAlignment: Text.AlignRight }
                }
                Repeater {
                    model: page.visibilityReport.rows || []
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            Label { text: modelData.engine; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                            Label { text: modelData.place; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); elide: Text.ElideRight; Layout.fillWidth: true }
                        }
                        Repeater {
                            model: modelData.cells
                            Label {
                                Layout.preferredWidth: 78
                                text: modelData.label
                                font.pixelSize: Look.px(11)
                                font.weight: modelData.state === "none" || modelData.state === "notApplicable" ? Font.Normal : Font.DemiBold
                                font.underline: modelData.state === "switchable"
                                color: page.cellColor(modelData.state)
                                opacity: modelData.state === "notApplicable" ? 0.6 : 1
                                wrapMode: Text.Wrap
                                HoverHandler { id: cellHover }
                                ToolTip.visible: cellHover.hovered; ToolTip.delay: 300
                                ToolTip.text: modelData.group + ": " + modelData.detail
                            }
                        }
                        Label { text: modelData.visible + " of " + modelData.applicable; font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 60; horizontalAlignment: Text.AlignRight }
                    }
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 16
                    Repeater {
                        model: [{ s: "good", t: "Good", d: "every figure in the group is reported" }, { s: "partial", t: "Partial", d: "some figures, or averaged ones" },
                                { s: "timed", t: "Timed", d: "by the Engine Proxy, from outside the engine" }, { s: "switchable", t: "Can switch on", d: "the engine could report it" },
                                { s: "none", t: "Not visible", d: "nothing reports it" }]
                        Label {
                            text: "<b>" + modelData.t + "</b> " + modelData.d
                            textFormat: Text.StyledText
                            font.pixelSize: Look.px(10); color: page.cellColor(modelData.s)
                        }
                    }
                }
            }
        }
        Card {
            Layout.fillWidth: true
            visible: page.tab === "visibility" && (page.visibilityReport.unlocks || []).length > 0
            ColumnLayout {
                width: parent.width
                spacing: 8
                Label { text: "Unlock More"; font.bold: true }
                Label { text: "A step for each engine in the table, on every machine, ordered by how much each one shows. Tokenmeter does not take them for you."; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); wrapMode: Text.Wrap; Layout.fillWidth: true }
                Repeater {
                    model: page.visibilityReport.unlocks || []
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Label { visible: !!modelData.engine; text: (modelData.engine || "") + " · " + (modelData.place || ""); font.pixelSize: Look.px(11); opacity: Look.dim(0.6); elide: Text.ElideRight; Layout.fillWidth: true }
                            Label { text: modelData.step; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; wrapMode: Text.Wrap; Layout.fillWidth: true }
                            Label { text: modelData.gain; font.pixelSize: Look.px(11); opacity: Look.dim(0.7); wrapMode: Text.Wrap; Layout.fillWidth: true }
                        }
                        Label { text: modelData.enables; font.pixelSize: Look.px(11); color: modelData.weight > 0 || !modelData.engine ? page.tones.blue : page.tones.grey; Layout.alignment: Qt.AlignTop }
                    }
                }
            }
        }
        Card {
            Layout.fillWidth: true
            visible: page.tab === "visibility" && (page.visibilityReport.never || []).length > 0
            ColumnLayout {
                width: parent.width
                spacing: 6
                Label { text: "Never Visible"; font.bold: true }
                Repeater {
                    model: page.visibilityReport.never || []
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); text: "•  " + modelData + "." }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "No setting changes that. Findings that need them stay off for those engines and are never shown as zero."
                }
            }
        }

        // MARK: History: every finding's moments and every change, by day.
        RowLayout {
            Layout.fillWidth: true
            visible: page.tab === "history"
            spacing: 0
            Repeater {
                model: [{ id: "all", title: "All" }, { id: "findings", title: "Findings" }, { id: "changes", title: "Changes" }]
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.historyFilter === modelData.id
                    flat: !checked
                    onClicked: page.historyFilter = modelData.id
                }
            }
            Item { Layout.fillWidth: true }
            Label { text: "Keep"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); rightPadding: 8 }
            ComboBox {
                readonly property var choices: page.history.choices || [30, 90, 180, 365]
                model: choices.map(function (d) { return d === 365 ? "1 year" : d + " days" })
                currentIndex: Math.max(0, choices.indexOf(page.history.days || 90))
                onActivated: function (index) { page.backend.setRetention(choices[index]) }
                ToolTip.visible: hovered; ToolTip.delay: 600
                ToolTip.text: "How long findings and changes are kept on this computer. A shorter time forgets what is older at once. Each connected machine keeps its own for as long as it is set to."
            }
        }
        Card {
            Layout.fillWidth: true
            visible: page.tab === "history" && page.historyEvents.length === 0
            Column {
                width: parent.width; spacing: 6; topPadding: 18; bottomPadding: 18
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: "Nothing Yet"; font.pixelSize: Look.px(16); font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "Findings and changes (restarts, new versions and context sizes, models loaded for the first time, machines that stop answering) show here as they happen."
                }
            }
        }
        Repeater {
            model: page.tab === "history" ? page.historyDays : []
            Card {
                Layout.fillWidth: true
                ColumnLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.title; font.bold: true }
                    Repeater {
                        model: modelData.events
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Label {
                                text: new Date(modelData.time).toLocaleTimeString(Qt.locale(), "HH:mm")
                                font.pixelSize: Look.px(11); font.family: "monospace"; opacity: Look.dim(0.6)
                                Layout.alignment: Qt.AlignTop; Layout.topMargin: 2
                            }
                            // The tag never wraps: its box is as wide as its words.
                            Item {
                                Layout.preferredWidth: 104; Layout.alignment: Qt.AlignTop
                                implicitHeight: pill.height
                                Rectangle {
                                    id: pill
                                    readonly property color tint: page.toneColor(modelData.tone)
                                    radius: 9; color: Qt.rgba(tint.r, tint.g, tint.b, 0.18)
                                    width: Math.min(104, tag.implicitWidth + 14); height: tag.implicitHeight + 4
                                    Label { id: tag; anchors.centerIn: parent; text: modelData.tag; color: pill.tint; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; elide: Text.ElideRight; width: Math.min(implicitWidth, 90) }
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                // The title keeps its words; the subject after it takes what is left.
                                Item {
                                    id: line
                                    Layout.fillWidth: true
                                    implicitHeight: title.implicitHeight
                                    Label { id: title; text: modelData.title; font.pixelSize: Look.px(12); font.weight: Font.Medium; elide: Text.ElideRight; width: Math.min(implicitWidth, line.width * 0.7) }
                                    Label {
                                        x: title.width + 8; width: Math.max(0, line.width - x); anchors.baseline: title.baseline
                                        text: modelData.subject; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); elide: Text.ElideRight
                                    }
                                }
                                Label { text: modelData.detail; font.pixelSize: Look.px(11); opacity: Look.dim(0.75); wrapMode: Text.Wrap; Layout.fillWidth: true; visible: text !== "" }
                            }
                            // How the change is known, as everywhere: the grade's dot, its meaning on hover.
                            GradeMark {
                                visible: !!modelData.grade
                                grade: modelData.grade || "unknown"
                                size: 7
                                Layout.alignment: Qt.AlignTop; Layout.topMargin: 4
                                HoverHandler { id: gradeHover }
                                ToolTip.visible: gradeHover.hovered
                                ToolTip.text: modelData.grade ? (Format.grades(palette.window)[modelData.grade] || {}).label + ". " + Format.gradeMeaning[modelData.grade] : ""
                            }
                        }
                    }
                }
            }
        }
    }
}
