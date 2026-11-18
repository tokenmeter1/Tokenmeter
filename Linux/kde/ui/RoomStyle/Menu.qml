import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room menu: a raised panel with rounded corners.
F.Menu {
    background: Rectangle {
        implicitWidth: 200
        radius: 10
        color: Format.room.raised
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
    }
}
