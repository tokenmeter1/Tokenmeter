import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// Lines over time on a canvas. `series` is [{ name, color, points: [{ t, v }] }], t in Unix seconds. With
// `checkable`, each line also has an `id`, `shown` and an optional `note`, the legend gets a check box per line,
// and ticking one sends `toggled`; a line not shown isn't drawn.
Item {
    id: chart
    property var series: []
    property real maximum: 0          // 0 scales to the data
    property string suffix: ""
    property bool axes: true
    property string placeholder: ""
    // The time axis reads as days ("Nov 12") rather than times of day, and each point gets a dot.
    property bool days: false
    // Times of day to the minute rather than the second, for an hour or a day of points.
    property bool coarse: false
    property bool checkable: false
    signal toggled(string id, bool shown)
    readonly property var drawn: series.filter(function (s) { return s.shown !== false })
    // What the chart shows ("GPU load over time"), said before its summary to a screen reader.
    property string about: ""
    Accessible.role: Accessible.Chart
    Accessible.name: (about !== "" ? about + ". " : "Chart. ") + Format.saidLines(drawn, suffix)
    // The legend wraps onto more rows as lines are added, and the chart grows by them rather than shrinking.
    implicitHeight: 180 + (legend.visible ? Math.max(0, legend.height - 14) : 0)

    onDrawnChanged: canvas.requestPaint()
    onWidthChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        anchors.bottomMargin: legend.visible ? legend.height + 6 : 0
        property color ink: palette.text

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            var left = chart.axes ? 40 : 0, bottom = chart.axes ? 18 : 0
            var w = width - left, h = height - bottom - 4, top = 4
            var t0 = Infinity, t1 = -Infinity, peak = chart.maximum
            for (var i = 0; i < chart.drawn.length; i++) {
                var points = chart.drawn[i].points
                for (var j = 0; j < points.length; j++) {
                    t0 = Math.min(t0, points[j].t); t1 = Math.max(t1, points[j].t)
                    if (chart.maximum === 0) peak = Math.max(peak, points[j].v)
                }
            }
            if (peak <= 0) peak = 1
            if (chart.maximum === 0) peak *= 1.1
            if (t1 <= t0) t1 = t0 + 1

            if (chart.axes) {
                ctx.font = "10px sans-serif"
                ctx.lineWidth = 1
                for (var g = 0; g <= 4; g++) {
                    var y = top + h - h * g / 4
                    ctx.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.1)
                    ctx.beginPath(); ctx.moveTo(left, y + 0.5); ctx.lineTo(left + w, y + 0.5); ctx.stroke()
                    ctx.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.55)
                    ctx.textAlign = "right"
                    var mark = peak * g / 4
                    ctx.fillText((mark >= 10 || mark === 0 ? mark.toFixed(0) : mark.toFixed(1)) + chart.suffix, left - 6, y + 3)
                }
                if (isFinite(t0)) {
                    for (var x = 0; x <= 3; x++) {
                        ctx.textAlign = x === 0 ? "left" : x === 3 ? "right" : "center"
                        var at = t0 + (t1 - t0) * x / 3
                        ctx.fillText(chart.days ? Format.day(at) : chart.coarse ? Format.clock(at).slice(0, 5) : Format.clock(at), left + w * x / 3, height - 3)
                    }
                }
            }
            for (var s = 0; s < chart.drawn.length; s++) {
                var line = chart.drawn[s].points
                if (line.length === 0) continue
                ctx.strokeStyle = chart.drawn[s].color
                ctx.lineWidth = 2
                ctx.lineJoin = "round"
                ctx.beginPath()
                for (var p = 0; p < line.length; p++) {
                    var px = left + (line[p].t - t0) / (t1 - t0) * w
                    var py = top + h - Math.min(1, line[p].v / peak) * h
                    if (p === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py)
                }
                ctx.stroke()
                if (!chart.days) continue
                ctx.fillStyle = chart.drawn[s].color
                for (var d = 0; d < line.length; d++) {
                    ctx.beginPath()
                    ctx.arc(left + (line[d].t - t0) / (t1 - t0) * w, top + h - Math.min(1, line[d].v / peak) * h, 3, 0, Math.PI * 2)
                    ctx.fill()
                }
            }
        }
    }

    Label {
        anchors.centerIn: canvas
        text: chart.placeholder; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
        visible: chart.drawn.every(function (s) { return s.points.length === 0 })
    }

    Flow {
        id: legend
        visible: chart.axes && chart.series.length > 0
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 40 }
        spacing: 14
        Repeater {
            model: chart.series
            Row {
                id: entry
                spacing: 5
                opacity: modelData.shown === false ? 0.5 : 1
                readonly property string text: modelData.name + (modelData.note ? "  ·  " + modelData.note : "")
                CheckBox {
                    id: tick
                    visible: chart.checkable
                    anchors.verticalCenter: parent.verticalCenter
                    padding: 0
                    checked: modelData.shown !== false
                    onToggled: chart.toggled(modelData.id, checked)
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: (checked ? "Hide " : "Show ") + modelData.name + " in this chart"
                }
                Rectangle { width: 8; height: 8; radius: 4; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                Label {
                    id: entryName
                    anchors.verticalCenter: parent.verticalCenter
                    // A name longer than the legend is wide is cut in the middle, so it stays inside the card; the
                    // full name shows on hover.
                    width: Math.min(implicitWidth, legend.width - (tick.visible ? tick.width + entry.spacing : 0) - 8 - entry.spacing)
                    elide: Text.ElideMiddle
                    text: entry.text; font.pixelSize: Look.px(11); opacity: Look.dim(0.75)
                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: chart.checkable ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (chart.checkable) chart.toggled(modelData.id, modelData.shown === false)
                    }
                    ToolTip.visible: hover.containsMouse && entryName.truncated
                    ToolTip.delay: 400
                    ToolTip.text: entry.text
                }
            }
        }
    }
}
