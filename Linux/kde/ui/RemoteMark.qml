import QtQuick
import QtQuick.Controls

// The mark beside an engine that is saved on another machine's Tokenmeter: a small globe, drawn here so it
// looks the same under every icon theme. Pointing at it says which machine the engine comes from.
Item {
    id: mark
    property string from: ""
    property color tint: palette.text
    implicitWidth: 14; implicitHeight: 14
    opacity: 0.65

    Canvas {
        id: canvas
        anchors.fill: parent
        onPaint: {
            var c = getContext("2d"), w = width, h = height, r = Math.min(w, h) / 2 - 1
            c.reset()
            c.strokeStyle = mark.tint
            c.lineWidth = 1.1
            c.beginPath(); c.arc(w / 2, h / 2, r, 0, Math.PI * 2); c.stroke()
            // The meridian and the equator.
            c.beginPath(); c.ellipse(w / 2 - r * 0.45, h / 2 - r, r * 0.9, r * 2); c.stroke()
            c.beginPath(); c.moveTo(w / 2 - r, h / 2); c.lineTo(w / 2 + r, h / 2); c.stroke()
        }
        Connections { target: mark; function onTintChanged() { canvas.requestPaint() } }
    }
    HoverHandler { id: hover }
    ToolTip.visible: hover.hovered && mark.from !== ""
    ToolTip.delay: 400
    ToolTip.text: "From " + mark.from + "’s Tokenmeter. Edit or remove it there."
}
