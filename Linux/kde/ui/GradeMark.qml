import QtQuick
import "Format.js" as Format

// A grade's mark on its own: a dot, a ring, a dotted ring or a square ring, in the grade's colour (Format.grades).
Item {
    id: mark
    property string grade: "unknown"
    property real size: 8
    readonly property var style: Format.grades(palette.window)[grade] || Format.grades(palette.window).unknown
    implicitWidth: size
    implicitHeight: size

    Canvas {
        id: canvas
        anchors.fill: parent
        property string shape: mark.style.shape
        property color tint: mark.style.mark
        onShapeChanged: requestPaint()
        onTintChanged: requestPaint()
        onWidthChanged: requestPaint()
        onPaint: {
            var g = getContext("2d"), s = width, r = s / 2
            g.reset()
            g.strokeStyle = tint
            g.fillStyle = tint
            g.lineWidth = Math.max(1.2, s / 6)
            var inner = r - g.lineWidth / 2
            if (shape === "dot") {
                g.beginPath(); g.arc(r, r, r, 0, Math.PI * 2); g.fill()
            } else if (shape === "ring") {
                g.beginPath(); g.arc(r, r, inner, 0, Math.PI * 2); g.stroke()
            } else if (shape === "dotted") {
                for (var i = 0; i < 6; i++) {
                    var a = i / 6 * Math.PI * 2
                    g.beginPath(); g.arc(r + Math.cos(a) * inner, r + Math.sin(a) * inner, g.lineWidth * 0.6, 0, Math.PI * 2); g.fill()
                }
            } else if (shape === "square") {
                g.strokeRect(g.lineWidth / 2, g.lineWidth / 2, s - g.lineWidth, s - g.lineWidth)
            }
        }
    }
}
