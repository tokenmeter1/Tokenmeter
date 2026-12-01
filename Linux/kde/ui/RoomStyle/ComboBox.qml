import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room drop-down: an outlined pill on the panel, its list on a raised Room panel.
F.ComboBox {
    id: control
    readonly property var room: Format.room
    palette.button: room.surface
    palette.base: room.field
    background: Rectangle {
        implicitWidth: 140; implicitHeight: 30
        radius: 8
        opacity: control.enabled ? 1 : 0.45
        color: control.editable ? control.room.field : control.down ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.1)
             : control.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.06) : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.03)
        border.width: 1
        border.color: control.activeFocus && control.editable ? control.room.accent : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.16)
        // The focus ring: plain to see when the control is reached with Tab.
        Rectangle {
            visible: control.visualFocus
            anchors.fill: parent; anchors.margins: -3
            radius: parent.radius + 3
            color: "transparent"; border.width: 2; border.color: control.room.accent
        }
    }
    popup.background: Rectangle {
        radius: 10
        color: control.room.raised
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
    }
}
