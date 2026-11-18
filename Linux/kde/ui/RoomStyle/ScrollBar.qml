import QtQuick
import QtQuick.Controls.Fusion as F

// A thin Machine Room scroll bar: a quiet ink thumb with no track, wider while used.
F.ScrollBar {
    id: control
    background: null
    contentItem: Rectangle {
        implicitWidth: control.interactive ? 6 : 2
        implicitHeight: control.interactive ? 6 : 2
        radius: 3
        color: Qt.rgba(232 / 255, 237 / 255, 247 / 255, control.pressed ? 0.45 : control.hovered ? 0.32 : 0.18)
        opacity: control.policy === F.ScrollBar.AlwaysOn || (control.active && control.size < 1.0) ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
    }
}
