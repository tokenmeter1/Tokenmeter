import QtQuick
import QtQuick.Controls

// A small caption over a monospaced value, with an optional unit.
Column {
    property string title
    property string value: "—"
    property string unit: ""
    property int valueSize: 14
    property color tint: palette.text
    spacing: 3

    Label { text: title; font.pixelSize: 11; opacity: 0.6 }
    Row {
        spacing: 4
        Label { id: number; text: value; font.family: "monospace"; font.pixelSize: valueSize; font.weight: Font.DemiBold; color: tint }
        Label {
            text: unit; visible: unit !== "" && value !== "—"
            font.family: "monospace"; font.pixelSize: 10; opacity: 0.6
            anchors.baseline: number.baseline
        }
    }
}
