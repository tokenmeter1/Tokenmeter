import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// The Token river (`GET /river`): tokens written a second stacked above the axis, tokens read below it, each
// band's cached reads hatched in a lighter shade. `river` is the answer; `colorOf(band, index)` gives a band's
// colour. The canvas paints only when the river changes, and while nothing flows at most every ten seconds, so
// an idle page stays still. Hovering moves a line and a readout over the canvas without repainting it.
Item {
    id: chart
    property var river: null
    property var colorOf: function (band, index) { return "gray" }
    property bool coarse: false
    property string placeholder: ""

    readonly property var bands: river && river.bands ? river.bands : []
    readonly property var times: river && river.times ? river.times : []
    readonly property bool empty: bands.length === 0 || times.length < 2
    Accessible.role: Accessible.Chart
    Accessible.name: empty ? "Token river. No data yet."
        : "Token river: tokens written a second above the line and tokens read below it, for " + bands.length + (bands.length === 1 ? " model: " : " models: ")
          + bands.map(function (band) { return band.name || band.model || band.id || "" }).filter(function (name) { return name !== "" }).join(", ") + "."
    implicitHeight: 230 + (legend.visible ? Math.max(0, legend.height - 14) : 0)

    // The river last painted, and when, for the quiet-time limit.
    property var painted: null
    property real paintedAt: 0
    onRiverChanged: {
        var now = Date.now()
        if (river && river.quiet && painted && painted.quiet && now - paintedAt < 10000) return
        painted = river; paintedAt = now
        canvas.requestPaint()
    }
    onWidthChanged: canvas.requestPaint()

    readonly property int plotLeft: 46
    readonly property int plotBottom: 18
    readonly property real plotHeight: canvas.height - plotBottom - 4
    // The axis sits a little above the middle: reads are usually the bigger flow and get the room.
    readonly property real axisY: 4 + plotHeight * 0.45
    function niceMax(value) {
        if (!(value > 0)) return 1
        var step = Math.pow(10, Math.floor(Math.log(value) / Math.LN10))
        var steps = [1, 2, 2.5, 5, 10]
        for (var i = 0; i < steps.length; i++) if (steps[i] * step >= value * 1.05) return steps[i] * step
        return 10 * step
    }
    function brief(v) { return v >= 1000 ? (v / 1000).toFixed(v >= 10000 ? 0 : 1) + "k" : v >= 10 || v === 0 ? v.toFixed(0) : v.toFixed(1) }

    Canvas {
        id: canvas
        anchors.fill: parent
        anchors.bottomMargin: legend.visible ? legend.height + 8 : 0
        property color ink: palette.text
        // The legend settles the canvas's height after the first paint; a new size is a repaint.
        onHeightChanged: requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            var r = chart.painted
            var left = chart.plotLeft, w = width - left, top = 4, axis = chart.axisY
            var upH = axis - top, downH = top + chart.plotHeight - axis
            ctx.font = "10px sans-serif"
            ctx.lineWidth = 1
            ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.25)
            ctx.beginPath(); ctx.moveTo(left, axis + 0.5); ctx.lineTo(left + w, axis + 0.5); ctx.stroke()
            if (!r || !r.bands || r.bands.length === 0 || !r.times || r.times.length < 2) return
            var times = r.times, n = times.length, t0 = times[0], t1 = times[n - 1]
            var outMax = chart.niceMax(r.peakOutput), inMax = chart.niceMax(r.peakInput)
            function x(i) { return left + (times[i] - t0) / Math.max(1, t1 - t0) * w }

            // Grid and scales: written above, read below.
            ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
            ctx.textAlign = "right"
            for (var g = 1; g <= 2; g++) {
                var yu = axis - upH * g / 2, yd = axis + downH * g / 2
                ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.08)
                ctx.beginPath(); ctx.moveTo(left, yu + 0.5); ctx.lineTo(left + w, yu + 0.5); ctx.stroke()
                ctx.beginPath(); ctx.moveTo(left, yd + 0.5); ctx.lineTo(left + w, yd + 0.5); ctx.stroke()
                ctx.fillText(chart.brief(outMax * g / 2), left - 6, yu + 3)
                if (r.inputKnown) ctx.fillText(chart.brief(inMax * g / 2), left - 6, yd + 3)
            }
            ctx.textAlign = "left"
            ctx.fillText("Written tok/s", left + 4, top + 10)
            ctx.fillText(r.inputKnown ? "Read tok/s (cached hatched)" : "Read tok/s: no server here counts prompt tokens", left + 4, top + chart.plotHeight - 3)
            for (var k = 0; k <= 3; k++) {
                ctx.textAlign = k === 0 ? "left" : k === 3 ? "right" : "center"
                var at = t0 + (t1 - t0) * k / 3
                ctx.fillText(chart.coarse ? Format.clock(at).slice(0, 5) : Format.clock(at), left + w * k / 3, height - 3)
            }

            // One layer between two running totals.
            function layer(base, values, sign, scale, height, fill) {
                ctx.beginPath()
                for (var i = 0; i < n; i++) {
                    var y = axis - sign * Math.min(1, (base[i] + values[i]) / scale) * height
                    if (i === 0) ctx.moveTo(x(i), y); else ctx.lineTo(x(i), y)
                }
                for (var j = n - 1; j >= 0; j--) ctx.lineTo(x(j), axis - sign * Math.min(1, base[j] / scale) * height)
                ctx.closePath()
                ctx.fillStyle = fill
                ctx.fill()
                for (var m = 0; m < n; m++) base[m] += values[m]
            }
            var up = [], down = []
            for (var z = 0; z < n; z++) { up.push(0); down.push(0) }
            for (var b = 0; b < r.bands.length; b++) {
                var band = r.bands[b], c = Qt.color(chart.colorOf(band, b))
                layer(up, band.output, 1, outMax, upH, Qt.rgba(c.r, c.g, c.b, 0.85))
                if (!r.inputKnown) continue
                layer(down, band.input, -1, inMax, downH, Qt.rgba(c.r, c.g, c.b, 0.6))
                layer(down, band.cached, -1, inMax, downH, Qt.rgba(c.r, c.g, c.b, 0.22))
                // The hatching over the cached layer: the same path again, as lines.
                var before = down.map(function (v, i) { return v - band.cached[i] })
                ctx.save()
                ctx.beginPath()
                for (var q = 0; q < n; q++) {
                    var yq = axis + Math.min(1, down[q] / inMax) * downH
                    if (q === 0) ctx.moveTo(x(q), yq); else ctx.lineTo(x(q), yq)
                }
                for (var p = n - 1; p >= 0; p--) ctx.lineTo(x(p), axis + Math.min(1, before[p] / inMax) * downH)
                ctx.closePath()
                ctx.clip()
                ctx.strokeStyle = Qt.rgba(c.r, c.g, c.b, 0.7)
                for (var hx = left - downH; hx < left + w; hx += 6) {
                    ctx.beginPath(); ctx.moveTo(hx, axis + downH); ctx.lineTo(hx + downH, axis); ctx.stroke()
                }
                ctx.restore()
            }

            // Surges: a dashed amber line and how far over the usual level.
            var amber = Format.tones(palette.window).amber
            var marks = []
            for (var s = 0; s < (r.surges || []).length; s++) {
                var surge = r.surges[s], sx = left + (surge.time - t0) / Math.max(1, t1 - t0) * w
                ctx.strokeStyle = amber
                ctx.setLineDash([3, 3])
                ctx.beginPath(); ctx.moveTo(sx + 0.5, top + 26); ctx.lineTo(sx + 0.5, top + chart.plotHeight); ctx.stroke()
                ctx.setLineDash([])
                marks.push({ x: sx, ratio: surge.ratio })
            }
            // One line of labels that never overlap: surges close together share one ("3 surges, up to 12.5×").
            ctx.fillStyle = amber
            ctx.textAlign = "left"
            var labels = Format.surgeLabels(marks, left, left + w, function (text) { return ctx.measureText(text).width })
            for (var l = 0; l < labels.length; l++) ctx.fillText(labels[l].text, labels[l].start, top + 22)
        }
    }

    Label {
        anchors.centerIn: canvas
        text: chart.placeholder; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
        visible: chart.empty
    }

    // Hover: a line and the figures at that time, over the canvas.
    MouseArea {
        id: pointer
        x: chart.plotLeft; width: canvas.width - chart.plotLeft; height: canvas.height
        hoverEnabled: true
        enabled: !chart.empty
        property int index: -1
        onPositionChanged: function (mouse) {
            var n = chart.times.length
            if (n < 2) { index = -1; return }
            var t = chart.times[0] + mouse.x / width * (chart.times[n - 1] - chart.times[0]), best = 0
            for (var i = 1; i < n; i++) if (Math.abs(chart.times[i] - t) < Math.abs(chart.times[best] - t)) best = i
            index = best
        }
        onExited: index = -1
        Rectangle {
            visible: pointer.index >= 0
            x: pointer.index >= 0 && chart.times.length > 1 ? (chart.times[pointer.index] - chart.times[0]) / (chart.times[chart.times.length - 1] - chart.times[0]) * pointer.width : 0
            y: 4; width: 1; height: chart.plotHeight
            color: palette.text; opacity: 0.45
        }
        ToolTip.visible: index >= 0
        ToolTip.text: {
            if (index < 0) return ""
            var lines = [Format.clock(chart.times[index])]
            var written = 0, fresh = 0, cached = 0
            for (var b = 0; b < chart.bands.length; b++) {
                var band = chart.bands[b]
                written += band.output[index]; fresh += band.input[index]; cached += band.cached[index]
                if (band.output[index] + band.input[index] + band.cached[index] >= 0.05)
                    lines.push(band.name + ": " + chart.brief(band.output[index]) + " written, " + chart.brief(band.input[index] + band.cached[index]) + " read")
            }
 var surges = chart.river && chart.river.surges ? chart.river.surges : []
            for (var s = 0; s < surges.length; s++)
                if (Math.abs(surges[s].time - chart.times[index]) <= (chart.coarse ? 90 : 6))
                    lines.splice(1, 0, "Surge: " + surges[s].ratio.toFixed(1) + "× the usual flow of the 10 minutes before")
            lines.splice(1, 0, "All: " + chart.brief(written) + " written, " + chart.brief(fresh) + " new + " + chart.brief(cached) + " cached read")
            return lines.join("\n")
        }
    }

    Flow {
        id: legend
        visible: chart.bands.length > 0
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: chart.plotLeft }
        spacing: 14
        Repeater {
            model: chart.bands
            Row {
                spacing: 5
                Rectangle { width: 8; height: 8; radius: 2; color: chart.colorOf(modelData, index); anchors.verticalCenter: parent.verticalCenter }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, legend.width - 20)
                    elide: Text.ElideMiddle
                    font.pixelSize: Look.px(11); opacity: Look.dim(0.75)
                    readonly property real now: modelData.output.length ? modelData.output[modelData.output.length - 1] : 0
                    text: modelData.name + "  " + chart.brief(now) + " tok/s"
                }
            }
        }
    }
}
