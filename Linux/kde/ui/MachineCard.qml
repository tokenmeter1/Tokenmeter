import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// Another machine running Tokenmeter, from the status report it last sent: its speed, GPU, memory and servers.
// `machine` is one entry of `GET /machines`: { address, online, seen, report }.
Card {
    id: card
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property var machine
    readonly property var report: machine.report || null
    readonly property bool online: machine.online === true && report !== null

    ColumnLayout {
        width: parent.width
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label { Layout.fillWidth: true; text: card.report ? card.report.host : card.machine.address; font.bold: true; font.pixelSize: 14; elide: Text.ElideRight }
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 11; opacity: 0.6
                    text: card.report ? (card.report.chip ? card.report.chip + "  ·  " : "") + card.machine.address : "Not heard from yet"
                }
            }
            Rectangle {
                radius: height / 2; color: card.online ? card.tones.green : card.tones.grey
                implicitWidth: state.implicitWidth + 18; implicitHeight: state.implicitHeight + 6
                Label { id: state; anchors.centerIn: parent; text: card.online ? "Online" : "No Answer"; color: card.tones.onTone; font.pixelSize: 11; font.weight: Font.DemiBold }
            }
        }

        Label {
            Layout.fillWidth: true; visible: !card.online
            wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.7
            text: (card.machine.seen
                ? "No answer from " + card.machine.address + " since " + Format.clock(Date.parse(card.machine.seen) / 1000) + "."
                : "Nothing from " + card.machine.address + " yet. On that machine, switch on \"Let Other Machines Read It\" in Tokenmeter's settings (on a Mac, the status endpoint too).")
              + (card.machine.problem ? "\n" + card.machine.problem + "." : "")
        }

        RowLayout {
            Layout.fillWidth: true; visible: card.online
            Row {
                spacing: 4
                Label { id: speed; text: card.online ? card.report.totals.throughput.toFixed(1) : ""; font.pixelSize: 22; font.weight: Font.DemiBold; font.family: "monospace" }
                Label { text: "tok/s"; font.pixelSize: 11; opacity: 0.6; anchors.baseline: speed.baseline }
            }
            Item { Layout.fillWidth: true }
            Label { text: card.online ? card.report.totals.online + "/" + card.report.totals.servers + " servers" : ""; font.pixelSize: 11; opacity: 0.6 }
        }
        Meter {
            Layout.fillWidth: true
            visible: card.online && Format.has(card.report.system.gpuPercent)
            title: "GPU"; tint: card.tones.violet
            fraction: card.online ? (card.report.system.gpuPercent || 0) / 100 : 0
            value: card.online && Format.has(card.report.system.gpuPercent) ? card.report.system.gpuPercent.toFixed(0) + "%" : ""
        }
        Meter {
            id: memory
            Layout.fillWidth: true
            readonly property real total: card.online ? card.report.system.memoryTotalGB || 0 : 0
            readonly property real used: card.online ? total - (card.report.system.memoryAvailableGB || 0) : 0
            readonly property int pressure: card.online ? card.report.system.memoryPressure || 0 : 0
            visible: total > 0
            title: "Memory"; tint: pressure >= 4 ? card.tones.red : pressure >= 2 ? card.tones.amber : card.tones.pink
            fraction: total > 0 ? used / total : 0
            value: used.toFixed(0) + " of " + total.toFixed(0) + " GB"
        }
        ColumnLayout {
            Layout.fillWidth: true; visible: card.online
            spacing: 5
            Repeater {
                model: card.online ? card.report.servers.slice(0, 6) : []
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Rectangle { width: 7; height: 7; radius: 3.5; color: modelData.status === "online" ? card.tones.green : card.tones.grey }
                    Label { Layout.fillWidth: true; text: modelData.model || "No model"; font.pixelSize: 11; elide: Text.ElideMiddle }
                    Label {
                        font.pixelSize: 11; font.family: "monospace"; opacity: 0.7
                        text: modelData.status !== "online" ? Format.statusLabel(modelData.status)
                            : Format.has(modelData.generationTPS) ? modelData.generationTPS.toFixed(0) + " tok/s" : modelData.engine
                    }
                }
            }
            Label {
                visible: card.online && card.report.servers.length > 6
                text: card.online ? "and " + (card.report.servers.length - 6) + " more" : ""; font.pixelSize: 10; opacity: 0.6
            }
        }
        Label {
            Layout.fillWidth: true; visible: card.online; font.pixelSize: 10; opacity: 0.5; elide: Text.ElideRight
            text: card.online ? "Today: " + Format.compactTokens((card.report.today.prompt || 0) + (card.report.today.output || 0)) + " tokens in " + (card.report.today.requests || 0) + " requests" : ""
        }
    }
}
