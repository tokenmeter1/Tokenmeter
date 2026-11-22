import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// A forecast's chart: what was read (a line), the limit it is heading for (dashed), and the range it projects
// to (shaded between the fast and the slow end). `chart` is a `ForecastChart` from `GET /insights`.
Item {
    id: root
    property var chart: ({})
    readonly property var tones: Format.tones(palette.window)
    readonly property var points: chart.points || []
    readonly property var fast: chart.fast || []
    readonly property var slow: chart.slow || []
    implicitHeight: 150

    // The span of time and values the chart covers.
    readonly property var bounds: {
        var all = points.concat(fast).concat(slow)
        if (all.length === 0) return null
        var t0 = Infinity, t1 = -Infinity, lo = Infinity, hi = -Infinity
        for (var i = 0; i < all.length; i++) {
            var t = new Date(all[i].time).getTime()
            t0 = Math.min(t0, t); t1 = Math.max(t1, t)
            lo = Math.min(lo, all[i].value); hi = Math.max(hi, all[i].value)
        }
        if (chart.limit !== undefined && chart.limit !== null) hi = Math.max(hi, chart.limit)
        lo = Math.max(0, lo - (hi - lo) * 0.25)
        if (hi - lo < 1e-6) hi = lo + 1
        if (t1 - t0 < 1) t1 = t0 + 1
        return { t0: t0, t1: t1, lo: lo, hi: hi * 1.04 }
    }
    readonly property real plotLeft: 36
    readonly property real plotBottom: 18
    function px(time) { return plotLeft + (new Date(time).getTime() - bounds.t0) / (bounds.t1 - bounds.t0) * (width - plotLeft - 4) }
    function py(value) { return (height - plotBottom) * (1 - (value - bounds.lo) / (bounds.hi - bounds.lo)) }
    function minutesLabel(time) {
        var last = points.length ? new Date(points[points.length - 1].time).getTime() : 0
        var m = Math.round((new Date(time).getTime() - last) / 60000)
        return m === 0 ? "now" : m > 0 ? "+" + m + " min" : -m + " min ago"
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        property var watch: [root.chart, root.width, root.height, root.tones]
        onWatchChanged: requestPaint()
        onPaint: {
            var g = getContext("2d")
            g.reset()
            if (!root.bounds || root.points.length === 0) return
            var text = palette.text
            // The projected range.
            if (root.fast.length === 2 && root.slow.length === 2) {
                g.fillStyle = root.tones.violet
                g.globalAlpha = 0.2
                g.beginPath()
                g.moveTo(root.px(root.fast[0].time), root.py(root.fast[0].value))
                g.lineTo(root.px(root.fast[1].time), root.py(root.fast[1].value))
                g.lineTo(root.px(root.slow[1].time), root.py(root.slow[1].value))
                g.closePath(); g.fill()
                g.globalAlpha = 1
                g.strokeStyle = root.tones.violet; g.lineWidth = 1.2
                g.setLineDash([4, 3])
                for (var k = 0; k < 2; k++) {
                    var end = k === 0 ? root.fast : root.slow
                    g.beginPath(); g.moveTo(root.px(end[0].time), root.py(end[0].value)); g.lineTo(root.px(end[1].time), root.py(end[1].value)); g.stroke()
                }
                g.setLineDash([])
            }
            // The limit.
            if (root.chart.limit !== undefined && root.chart.limit !== null) {
                g.strokeStyle = root.tones.amber; g.lineWidth = 1
                g.setLineDash([2, 3])
                g.beginPath(); g.moveTo(root.plotLeft, root.py(root.chart.limit)); g.lineTo(width - 4, root.py(root.chart.limit)); g.stroke()
                g.setLineDash([])
            }
            // What was read.
            g.strokeStyle = root.tones.blue; g.lineWidth = 2
            g.beginPath()
            for (var i = 0; i < root.points.length; i++) {
                var px = root.px(root.points[i].time), py = root.py(root.points[i].value)
                if (i === 0) g.moveTo(px, py); else g.lineTo(px, py)
            }
            g.stroke()
            // Axis lines.
            g.strokeStyle = "rgba(" + Math.round(text.r * 255) + "," + Math.round(text.g * 255) + "," + Math.round(text.b * 255) + ",0.15)"; g.lineWidth = 1
            g.beginPath(); g.moveTo(root.plotLeft, height - root.plotBottom); g.lineTo(width - 4, height - root.plotBottom); g.stroke()
        }
    }
    Label {
        visible: !!root.bounds && root.chart.limit !== undefined && root.chart.limit !== null
        text: root.chart.limitLabel || ""
        x: root.plotLeft + 4; y: root.bounds ? root.py(root.chart.limit || 0) - height - 1 : 0
        font.pixelSize: Look.px(10); color: root.tones.amber
    }
    // The value now, and the lowest drawn.
    Label {
        visible: root.points.length > 0
        text: root.points.length ? Format.fixed(root.points[root.points.length - 1].value, 1) : ""
        width: root.plotLeft - 6; horizontalAlignment: Text.AlignRight
        y: root.points.length && root.bounds ? root.py(root.points[root.points.length - 1].value) - height / 2 : 0
        font.pixelSize: Look.px(10); opacity: Look.dim(0.7)
    }
    Label {
        visible: !!root.bounds
        text: root.bounds ? Format.fixed(root.bounds.lo, 0) : ""
        width: root.plotLeft - 6; horizontalAlignment: Text.AlignRight
        y: root.height - root.plotBottom - height / 2
        font.pixelSize: Look.px(10); opacity: Look.dim(0.5)
    }
    // Times along the bottom: the first reading, now, and each end of the range.
    Repeater {
        model: {
            var marks = []
            if (root.points.length) { marks.push(root.points[0].time); marks.push(root.points[root.points.length - 1].time) }
            if (root.fast.length === 2) marks.push(root.fast[1].time)
            if (root.slow.length === 2 && root.slow[1].time !== (root.fast[1] || {}).time) marks.push(root.slow[1].time)
            return root.bounds ? marks : []
        }
        Label {
            text: root.minutesLabel(modelData)
            x: Math.max(root.plotLeft, Math.min(root.width - width, root.px(modelData) - width / 2))
            y: root.height - root.plotBottom + 3
            font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
        }
    }
}
