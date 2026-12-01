import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A borderless Machine Room button: only lit while the pointer is on it or it is checked.
F.ToolButton {
    id: control
    readonly property var room: Format.room
    readonly property color ink: checked || hovered ? room.ink : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.8)
    palette.buttonText: ink
    palette.windowText: ink
    background: Rectangle {
        implicitWidth: 28; implicitHeight: 28
        radius: 7
        opacity: control.enabled ? 1 : 0.45
        color: control.down || control.checked ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
             : control.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.07) : "transparent"
        // The focus ring: plain to see when the control is reached with Tab.
        Rectangle {
            visible: control.visualFocus
            anchors.fill: parent; anchors.margins: -3
            radius: parent.radius + 3
            color: "transparent"; border.width: 2; border.color: control.room.accent
        }
    }
}
