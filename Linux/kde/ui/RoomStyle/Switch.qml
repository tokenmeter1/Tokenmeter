import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room switch: a track that turns the Room's blue when on.
F.Switch {
    id: control
    readonly property var room: Format.room
    indicator: Rectangle {
        implicitWidth: 34; implicitHeight: 18
        x: control.text ? (control.mirrored ? control.width - width - control.rightPadding : control.leftPadding) : control.leftPadding + (control.availableWidth - width) / 2
        y: control.topPadding + (control.availableHeight - height) / 2
        radius: 9
        opacity: control.enabled ? 1 : 0.45
        color: control.checked ? control.room.accent : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.14)
        // The focus ring: plain to see when the control is reached with Tab.
        Rectangle {
            visible: control.visualFocus
            anchors.fill: parent; anchors.margins: -3
            radius: parent.radius + 3
            color: "transparent"; border.width: 2; border.color: control.room.accent
        }
        Rectangle {
            width: 14; height: 14; radius: 7; y: 2
            x: control.checked ? parent.width - width - 2 : 2
            color: control.checked ? control.room.onAccent : control.room.ink
            Behavior on x { NumberAnimation { duration: 120 } }
        }
    }
}
