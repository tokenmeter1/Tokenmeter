import QtQuick
import QtQuick.Controls
import "Look"

// A titled progress bar with its value at the right.
Column {
    id: meter
    property string title
    property real fraction: 0
    property string value: ""
    property color tint: palette.highlight
    spacing: 5
    Accessible.role: Accessible.ProgressBar
    Accessible.name: title + (value !== "" ? ": " + value : ": " + Math.round(Math.max(0, Math.min(1, fraction)) * 100) + "%")
    // The share drawn, which glides to a new value. It is the share and not the bar's width that moves, so
    // a layout change (the window resized, a card added beside) redraws the bar at once rather than sliding,
    // and a meter shows its first value without growing from zero.
    property real shown: Math.max(0, Math.min(1, fraction))
    property bool ready: false
    Behavior on shown { enabled: meter.ready; NumberAnimation { duration: 250 } }
    Component.onCompleted: ready = true

    Label { text: meter.title; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
    Row {
        width: meter.width
        spacing: 10
        Rectangle {
            id: track
            width: meter.width - (detail.visible ? detail.width + parent.spacing : 0)
            height: 6; radius: 3
            anchors.verticalCenter: parent.verticalCenter
            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
            Rectangle {
                width: meter.shown * parent.width
                height: parent.height; radius: 3; color: meter.tint
            }
        }
        Label { id: detail; text: meter.value; visible: text !== ""; font.pixelSize: Look.px(11); font.family: "monospace" }
    }
}
