import QtQuick

// A sign that something is under way: three dots taking turns, drawn three times a second. A BusyIndicator turns
// smoothly, and anything that moves smoothly has the whole window drawn again at the screen's rate for as long
// as it shows, which for a request an agent waits on can be minutes.
Row {
    id: waiting
    property color ink: palette.text
    property int step: 0
    spacing: 3
    Timer { interval: 320; repeat: true; running: waiting.visible; onTriggered: waiting.step = (waiting.step + 1) % 3 }
    Repeater {
        model: 3
        Rectangle {
            width: 4; height: 4; radius: 2
            anchors.verticalCenter: parent.verticalCenter
            color: waiting.ink
            opacity: index === waiting.step ? 0.95 : 0.3
        }
    }
}
