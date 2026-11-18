import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// The Insights section: what Tokenmeter noticed on its own. Overview leads with what needs attention and the
// models still learning their normal; Anomalies lists every drift from normal and engine-reported fact with its
// evidence. Insights notice; the Doctor, on the machine's page, investigates.
Flickable {
    id: page
    property Backend backend
    property string tab: "overview"
    signal doctorRequested()
    readonly property var tones: Format.tones(palette.window)
    readonly property var report: backend.insights || ({})
    readonly property var open: report.open || []
    readonly property var recent: report.recent || []
    readonly property var learning: report.learning || []
    readonly property var levels: [
        { id: "conservative", title: "Conservative" }, { id: "normal", title: "Normal" }, { id: "aggressive", title: "Aggressive" }
    ]
    readonly property real columnWidth: Math.min(1100, width - 48)
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    // The Doctor's finding about the same model or server, if it has one now.
    function hasDoctor(insight) {
        var found = report.doctor || []
        for (var i = 0; i < found.length; i++) {
            var subject = found[i].subject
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
            Label { text: "Insights"; font.pixelSize: 26; font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.6
                text: "What Tokenmeter noticed on its own: each model against its own normal, and what the engines report. Insights notice; the Doctor investigates."
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 0
            Repeater {
                model: [{ id: "overview", title: "Overview" }, { id: "anomalies", title: "Anomalies" + (page.open.length > 0 ? " · " + page.open.length : "") }]
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.tab === modelData.id
                    flat: !checked
                    onClicked: page.tab = modelData.id
                }
            }
            Item { Layout.fillWidth: true }
            Label { text: "Sensitivity"; font.pixelSize: 11; opacity: 0.6; rightPadding: 8 }
            ComboBox {
                id: level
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
                Stat { title: "Need Attention"; valueSize: 22; value: String(page.open.length); tint: page.open.length > 0 ? page.tones.amber : page.tones.green }
                Stat { title: "High Priority"; valueSize: 22; value: String(page.open.filter(function (i) { return i.priority >= 2 }).length) }
                Stat { title: "Still Learning"; valueSize: 22; value: String(page.learning.length) }
                Stat { title: "Resolved Today"; valueSize: 22; value: String(page.recent.filter(function (i) { return i.state === "resolved" }).length) }
            }
        }
        Card {
            Layout.fillWidth: true
            visible: page.open.length === 0
            Column {
                width: parent.width; spacing: 6; topPadding: 18; bottomPadding: 18
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: page.tab === "overview" ? "Nothing Needs Attention" : "No Anomalies"; font.pixelSize: 16; font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: 0.6
                    text: "Every model with enough history is within its normal, and no engine reports trouble."
                }
            }
        }
        Repeater {
            model: page.open
            InsightCard {
                Layout.fillWidth: true
                insight: modelData
                expanded: page.tab === "anomalies"
                doctor: page.hasDoctor(modelData)
                backend: page.backend
                onDoctorRequested: page.doctorRequested()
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
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                    text: "A model is judged only against its own history. Until it has enough, nothing about it is called unusual."
                }
                Repeater {
                    model: page.learning
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Label { text: modelData.model; font.pixelSize: 12; elide: Text.ElideMiddle; Layout.preferredWidth: 260 }
                        Label { text: modelData.engine + " · " + modelData.server; font.pixelSize: 11; opacity: 0.6; Layout.fillWidth: true; elide: Text.ElideRight }
                        Label {
                            text: modelData.requests + " of " + modelData.needRequests + " requests · " + modelData.days.toFixed(1) + " of " + modelData.needDays.toFixed(0) + " days"
                            font.pixelSize: 11; font.family: "monospace"; opacity: 0.7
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
                            font.pixelSize: 11; font.weight: Font.DemiBold; Layout.preferredWidth: 100
                        }
                        Label { text: modelData.title; font.pixelSize: 12 }
                        Label { text: [modelData.model, modelData.engine, modelData.server].join(" · "); font.pixelSize: 11; opacity: 0.6; Layout.fillWidth: true; elide: Text.ElideRight }
                        Label { text: page.lasted(modelData); font.pixelSize: 11; opacity: 0.6 }
                    }
                }
            }
        }
    }
}
