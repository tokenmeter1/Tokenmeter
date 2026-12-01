import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format
import "../Look"

// A Machine Room check box: a rounded square that fills with the Room's blue when ticked.
F.CheckBox {
    id: control
    readonly property var room: Format.room
    indicator: Rectangle {
        implicitWidth: 16; implicitHeight: 16
        x: control.leftPadding; y: control.topPadding + (control.availableHeight - height) / 2
        radius: 4
        opacity: control.enabled ? 1 : 0.45
        color: control.checkState !== Qt.Unchecked ? control.room.accent : control.room.field
        border.width: control.checkState !== Qt.Unchecked ? 0 : 1
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.28)
        // The focus ring: plain to see when the control is reached with Tab.
        Rectangle {
            visible: control.visualFocus
            anchors.fill: parent; anchors.margins: -3
            radius: parent.radius + 3
            color: "transparent"; border.width: 2; border.color: control.room.accent
        }
        Text {
            anchors.centerIn: parent
            visible: control.checkState !== Qt.Unchecked
            text: control.checkState === Qt.PartiallyChecked ? "–" : "✓"
            color: control.room.onAccent; font.pixelSize: Look.px(11); font.bold: true
        }
    }
}
