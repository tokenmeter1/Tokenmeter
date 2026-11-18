import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room pop-up panel.
F.Popup {
    background: Rectangle {
        radius: 12
        color: Format.room.raised
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
    }
}
