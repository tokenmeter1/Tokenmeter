import QtQuick
import QtQuick.Controls

// A titled progress bar with its value at the right.
Column {
    id: meter
    property string title
    property real fraction: 0
    property string value: ""
    property color tint: palette.highlight
    spacing: 5

    Label { text: meter.title; font.pixelSize: 11; opacity: 0.6 }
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
                width: Math.max(0, Math.min(1, meter.fraction)) * parent.width
                height: parent.height; radius: 3; color: meter.tint
                Behavior on width { NumberAnimation { duration: 250 } }
            }
        }
        Label { id: detail; text: meter.value; visible: text !== ""; font.pixelSize: 11; font.family: "monospace" }
    }
}
