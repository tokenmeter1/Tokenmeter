import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room dialog: a raised panel over the navy window.
F.Dialog {
    id: control
    background: Rectangle {
        radius: 14
        color: Format.room.surface
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
    }
}
