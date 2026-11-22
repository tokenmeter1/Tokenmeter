import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// A saved engine's Telemetry tab: what Tokenmeter can and cannot see of it, figure by figure. Each server the
// engine runs gets its coverage and its figures with their grades; while none answers, the engine kind's own
// table says what it can report at all.
Flickable {
    id: page
    property Backend backend
    property var engine: null
    readonly property var grades: Format.grades(palette.window)
    readonly property var kind: engine ? (backend.kinds.find(function (k) { return k.id === engine.kind }) || null) : null
    function loopback(host) { return host === "127.0.0.1" || host === "localhost" || host === "::1" }
    // The servers this engine runs now: the same port on the same host, where every name for this machine is one.
    readonly property var servers: engine ? backend.servers.filter(function (s) {
        return s.port === engine.port && (s.host === engine.server || (loopback(s.host) && loopback(engine.server)))
    }) : []
    readonly property var answering: servers.filter(function (s) { return s.status === "online" && !!s.figures })
    readonly property real columnWidth: Math.min(1100, width - 48)
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            spacing: 2
            Layout.fillWidth: true
            Label { text: engine ? engine.name : "Telemetry"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: engine ? (kind ? kind.name + " · " : "") + engine.server + ":" + engine.port + ". What Tokenmeter can and cannot see of this engine." : ""
            }
        }

        Repeater {
            model: page.answering
            Card {
                Layout.fillWidth: true
                ColumnLayout {
                    width: parent.width
                    spacing: 12
                    Label { text: modelData.model || "No model"; font.bold: true; font.pixelSize: Look.px(14); elide: Text.ElideMiddle; Layout.fillWidth: true }
                    TelemetryMeter { Layout.fillWidth: true; title: "Telemetry coverage"; details: false; rows: Format.telemetryRows(modelData, page.kind ? page.kind.telemetry : null) }
                    TelemetryList { Layout.fillWidth: true; rows: Format.telemetryRows(modelData, page.kind ? page.kind.telemetry : null) }
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.answering.length === 0
            ColumnLayout {
                width: parent.width
                spacing: 12
                Label { text: "Not answering now"; font.bold: true; font.pixelSize: Look.px(14) }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                    text: "Nothing answers at " + (engine ? engine.server + ":" + engine.port : "this address") + " right now, so no figure is known. "
                          + "Below is what " + (page.kind ? page.kind.name : "this engine") + " can report once it does, and what it never can."
                }
                TelemetryList { Layout.fillWidth: true; rows: page.kind && page.kind.telemetry ? page.kind.telemetry : [] }
            }
        }

        Card {
            Layout.fillWidth: true
            ColumnLayout {
                width: parent.width
                spacing: 8
                Label { text: "The Dots"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    text: "A dot says how a figure is known; a dash says it isn't known, and its colour says why. A dash is never zero. White stands for the engine or the machine, blue for Tokenmeter itself, violet for a judgment."
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 18
                    Repeater {
                        model: ["measured", "timed", "averaged", "calculated", "declared", "inferred"]
                        Row {
                            spacing: 6
                            GradeMark { grade: modelData; size: 9; anchors.verticalCenter: parent.verticalCenter }
                            Label { text: page.grades[modelData].label; color: page.grades[modelData].word; font.pixelSize: Look.px(11); font.weight: Font.DemiBold }
                            Label { text: Format.gradeMeaning[modelData]; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        }
                    }
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 18
                    Repeater {
                        model: ["unavailable", "notEnabled", "notSupported"]
                        Row {
                            readonly property var reason: Format.availability(modelData, palette.window)
                            spacing: 6
                            Rectangle { width: 10; height: 2.5; radius: 1.25; color: parent.reason.color; anchors.verticalCenter: parent.verticalCenter }
                            Label { text: parent.reason.label; color: parent.reason.color; font.pixelSize: Look.px(11); font.weight: Font.DemiBold }
                        }
                    }
                }
            }
        }
    }
}
