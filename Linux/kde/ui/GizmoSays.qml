import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// Gizmo standing under a speech bubble, as on the Setup page and in Welcome's tour. Still: a moving Gizmo would
// redraw the window nonstop while the page shows.
Item {
    id: says
    property string text
    property string mood: "content"
    readonly property var room: Format.room

    implicitWidth: 220
    implicitHeight: bubble.height + 14 + figure.height

    Rectangle {
        id: bubble
        width: parent.width
        height: said.implicitHeight + 34
        radius: 12
        color: "#f2f4fb"
        Label {
            x: 13; y: 10
            text: "GIZMO"; color: "#5d6a84"; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.6
        }
        Label {
            id: said
            x: 13; y: 26; width: parent.width - 26
            text: says.text; wrapMode: Text.Wrap; color: "#1b2336"; font.pixelSize: Look.px(13); lineHeight: 1.15
            textFormat: Text.StyledText
        }
        // The bubble's tail, toward Gizmo.
        Canvas {
            x: parent.width / 2 - 9; y: parent.height - 1; width: 18; height: 10
            onPaint: {
                var c = getContext("2d"); c.reset()
                c.fillStyle = "#f2f4fb"; c.beginPath(); c.moveTo(0, 0); c.lineTo(18, 0); c.lineTo(9, 9); c.closePath(); c.fill()
            }
        }
    }
    GizmoAvatar {
        id: figure
        anchors.horizontalCenter: parent.horizontalCenter
        y: bubble.height + 14
        width: 130; height: 130
        stage: 0
        mood: says.mood
        accessories: ["Hi-Vis Vest"]
        animated: false
    }
}
