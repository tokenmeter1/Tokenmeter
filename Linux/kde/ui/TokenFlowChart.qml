import QtQuick
import "Format.js" as Format
import "TokenFlow.js" as Flow
import "Look"

// Where a task's tokens went, drawn from TokenFlow.js's layout so it matches the Mac app and the web dashboard:
// what went in, how it was read (from the cache, read new, read again after the cache was lost), what came out.
// Estimated bands are hatched.
Canvas {
    id: chart
    property var flow: null
    readonly property var tones: Format.tones(palette.window)
    implicitHeight: 230

    onFlowChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function band(key) {
        var all = chart.flow.inputs.concat(chart.flow.reads, chart.flow.outputs, chart.flow.waste)
        return all.filter(function (b) { return b.key === key })[0]
    }
    function tint(key) { return chart.tones[Flow.colorKey(key)] || chart.tones.slate }

    onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        if (!chart.flow) return
        var top = 18, bar = 10
        var layout = Flow.layout(chart.flow, Math.max(20, height - top - 4))
        var xs = [width * 0.22, width * 0.55, width * 0.78]
        var text = palette.text
        ctx.font = Look.px(10) + "px sans-serif"
        ctx.textAlign = "center"
        ctx.fillStyle = Qt.rgba(text.r, text.g, text.b, 0.6)
        ctx.fillText("What went in", xs[0] + 5, 10)
        ctx.fillText("How it was read", xs[1] + 5, 10)
        ctx.fillText(layout.outScale > 1 ? "What came out (" + layout.outScale + "× scale)" : "What came out", xs[2] + 5, 10)
        layout.ribbons.forEach(function (r) {
            var x0 = xs[0] + bar, x1 = xs[1], mid = (x0 + x1) / 2
            var y0 = top + r.y0, y1 = top + r.y1, h = r.height
            ctx.beginPath()
            ctx.moveTo(x0, y0)
            ctx.bezierCurveTo(mid, y0, mid, y1, x1, y1)
            ctx.lineTo(x1, y1 + h)
            ctx.bezierCurveTo(mid, y1 + h, mid, y0 + h, x0, y0 + h)
            ctx.closePath()
            var c = chart.tint(r.to)
            ctx.fillStyle = Qt.rgba(c.r, c.g, c.b, r.to === "lost" ? 0.42 : 0.24)
            ctx.fill()
        })
        ctx.font = Look.px(12) + "px sans-serif"
        layout.nodes.forEach(function (n) {
            var b = chart.band(n.key)
            var x = xs[n.column], y = top + n.y
            ctx.fillStyle = chart.tint(n.key)
            ctx.fillRect(x, y, bar, n.height)
            if (b && b.estimated) {
                ctx.save()
                ctx.beginPath()
                ctx.rect(x, y, bar, n.height)
                ctx.clip()
                ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.45)
                ctx.lineWidth = 1
                for (var hx = x - n.height; hx < x + bar; hx += 4) {
                    ctx.beginPath()
                    ctx.moveTo(hx, y + n.height)
                    ctx.lineTo(hx + n.height, y)
                    ctx.stroke()
                }
                ctx.restore()
            }
            if (!b) return
            var left = n.column === 0
            ctx.textAlign = left ? "right" : "left"
            ctx.fillStyle = n.key === "lost" ? chart.tones.red : text
            ctx.font = (n.key === "lost" ? "bold " : "") + Look.px(12) + "px sans-serif"
            ctx.fillText(b.label + " " + Flow.tokens(b.tokens), left ? x - 6 : x + bar + 6, y + n.height / 2 + 4)
        })
    }
}
