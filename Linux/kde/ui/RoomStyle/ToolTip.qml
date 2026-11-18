import QtQuick
import QtQuick.Controls.Fusion as F
import "../Format.js" as Format

// A Machine Room hover card: a dark panel with a faint edge, as the Room's own.
F.ToolTip {
    id: control
    padding: 8; leftPadding: 10; rightPadding: 10
    palette.toolTipText: Format.room.ink
    background: Rectangle {
        radius: 8
        color: Qt.rgba(12 / 255, 17 / 255, 29 / 255, 0.96)
        border.color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.12)
    }
}
