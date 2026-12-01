import QtQuick

// The Tokenmeter glyph: a dial whose needle follows the tokens per second, against the fastest seen lately.
Canvas {
    id: gauge
    // 0 to 1: how far round the dial the needle sits.
    property real level: 0
    property color ink: "white"
    property bool active: true
    implicitWidth: 22; implicitHeight: 22
    // An ornament: what it shows is said in words beside it.
    Accessible.ignored: true
    opacity: active ? 1 : 0.55

    onLevelChanged: requestPaint()
    onInkChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    Behavior on level { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }

    onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        var size = Math.min(width, height), cx = width / 2, cy = height / 2 + size * 0.08
        var radius = size * 0.42, stroke = Math.max(1.5, size * 0.09)
        // The dial: three quarters of a circle, open at the bottom.
        var from = Math.PI * 0.75, to = Math.PI * 2.25
        ctx.lineCap = "round"
        ctx.lineWidth = stroke
        ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.35)
        ctx.beginPath(); ctx.arc(cx, cy, radius, from, to); ctx.stroke()
        var angle = from + (to - from) * Math.max(0, Math.min(1, level))
        ctx.strokeStyle = ink
        ctx.beginPath(); ctx.arc(cx, cy, radius, from, Math.max(from + 0.01, angle)); ctx.stroke()
        // The needle.
        ctx.lineWidth = Math.max(1.5, size * 0.08)
        ctx.beginPath(); ctx.moveTo(cx, cy)
        ctx.lineTo(cx + Math.cos(angle) * radius * 0.62, cy + Math.sin(angle) * radius * 0.62); ctx.stroke()
        ctx.fillStyle = ink
        ctx.beginPath(); ctx.arc(cx, cy, stroke * 0.75, 0, Math.PI * 2); ctx.fill()
    }
}
