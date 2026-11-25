import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The bar across the top of the window while one of Gizmo's incident drills is played (App/Drills.swift): striped
// violet, so it can't be taken for the orange replay bar or for live figures, saying it is a sample recording on
// made-up machines, the drill's name and its clock, with Leave Drill always there. Height 0 when no drill is.
Rectangle {
    id: bar
    property Backend backend
    readonly property var drill: backend ? backend.drill : null
    readonly property var tones: Format.darkTones
    visible: drill !== null
    height: visible ? 40 : 0
    color: tones.violet
    clip: true

    // The stripes: a drill is a drill at a glance.
    Canvas {
        anchors.fill: parent
        opacity: 0.18
        onWidthChanged: requestPaint()
        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            ctx.fillStyle = "#101522"
            for (var x = -height; x < width + height; x += 22) {
                ctx.beginPath()
                ctx.moveTo(x, height); ctx.lineTo(x + 10, height); ctx.lineTo(x + 10 + height, 0); ctx.lineTo(x + height, 0)
                ctx.closePath(); ctx.fill()
            }
        }
    }

    // Seconds since the drill started, for the clock on the right; it measures, it doesn't fail anyone.
    property int elapsed: 0
    Timer {
        interval: 1000; repeat: true; running: bar.visible && bar.backend.drillReveal === null
        onTriggered: bar.elapsed = Math.round((Date.now() - bar.backend.drillStarted) / 1000)
    }
    onDrillChanged: elapsed = 0

    RowLayout {
        anchors { fill: parent; leftMargin: 14; rightMargin: 8 }
        spacing: 10
        Label {
            objectName: "drillBanner"
            text: "DRILL"
            color: bar.tones.onTone; font.pixelSize: Look.px(13); font.weight: Font.Black; font.letterSpacing: 1.4
        }
        Label {
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: bar.drill ? "A sample recording on made-up machines (" + bar.drill.machines.join(", ") + "), not yours · Drill "
                              + bar.drill.number + ": " + bar.drill.title : ""
            color: bar.tones.onTone; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
        }
        Label {
            readonly property int shown: bar.backend && bar.backend.drillReveal ? bar.backend.drillReveal.seconds : bar.elapsed
            text: Math.floor(shown / 60) + ":" + (shown % 60 < 10 ? "0" : "") + (shown % 60)
            color: bar.tones.onTone; font.pixelSize: Look.px(12); font.family: "monospace"
            ToolTip.visible: clockArea.containsMouse; ToolTip.text: "Time since the drill started. The question is meant to take about a minute."
            MouseArea { id: clockArea; anchors.fill: parent; hoverEnabled: true }
        }
        Rectangle {
            objectName: "leaveDrill"
            implicitWidth: leaveLabel.implicitWidth + 24; implicitHeight: 28; radius: 8
            color: leaveArea.containsMouse ? Qt.rgba(16 / 255, 21 / 255, 34 / 255, 0.85) : bar.tones.onTone
            Label { id: leaveLabel; anchors.centerIn: parent; text: "Leave Drill"; color: bar.tones.violet; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
            MouseArea { id: leaveArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: bar.backend.leaveDrill() }
        }
    }
}
