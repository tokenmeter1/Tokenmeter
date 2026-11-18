import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room text field: darker than the panel it sits on, outlined, the Room's blue while typing.
F.TextField {
    id: control
    readonly property var room: Format.room
    padding: 7; leftPadding: 10; rightPadding: 10
    color: room.ink
    placeholderTextColor: room.faint
    selectionColor: room.accent
    selectedTextColor: room.onAccent
    background: Rectangle {
        implicitWidth: 160; implicitHeight: 30
        radius: 8
        opacity: control.enabled ? 1 : 0.45
        color: control.room.field
        border.width: 1
        border.color: control.activeFocus ? control.room.accent : Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.16)
    }
}
