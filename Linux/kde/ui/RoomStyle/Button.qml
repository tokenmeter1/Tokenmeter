import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room button: an outlined pill, lit in ink when checked, filled with the Room's blue when it is the
// one to press (highlighted), like the Room's "Go inside" button.
F.Button {
    id: control
    readonly property var room: Format.room
    padding: 6; leftPadding: 14; rightPadding: 14
    font.weight: highlighted ? Font.DemiBold : Font.Normal
    readonly property color ink: highlighted ? room.onAccent : checked || hovered ? room.ink : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.85)
    palette.buttonText: ink
    palette.windowText: ink
    background: Rectangle {
        implicitWidth: 64; implicitHeight: 30
        radius: 8
        opacity: control.enabled ? 1 : 0.45
        color: control.highlighted ? (control.down ? Qt.darker(control.room.accent, 1.1) : control.hovered ? Qt.lighter(control.room.accent, 1.12) : control.room.accent)
             : control.down || control.checked ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
             : control.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.07)
             : control.flat ? "transparent" : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.03)
        border.width: control.highlighted || (control.flat && !control.hovered && !control.checked) ? 0 : 1
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, control.checked ? 0.22 : 0.16)
        // The focus ring: plain to see when the control is reached with Tab.
        Rectangle {
            visible: control.visualFocus
            anchors.fill: parent; anchors.margins: -3
            radius: parent.radius + 3
            color: "transparent"; border.width: 2; border.color: control.room.accent
        }
    }
}
