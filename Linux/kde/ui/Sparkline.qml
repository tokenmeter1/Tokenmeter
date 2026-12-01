import QtQuick
import "Format.js" as Format

// A small filled line of values, oldest first, with a dot on the newest. `maximum` 0 scales to the data.
Canvas {
    id: line
    property var values: []
    property color tint: Format.tones(palette.window).blue
    property real maximum: 0
    implicitHeight: 44
    // What the line shows, said before its summary to a screen reader.
    property string about: ""
    Accessible.role: Accessible.Chart
    Accessible.name: (about !== "" ? about + ". " : "Trend. ") + Format.saidLines([{ points: values.map(function (v) { return { v: v } }) }], "")

    onValuesChanged: requestPaint()
    onWidthChanged: requestPaint()

    onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        if (values.length < 2) return
        var peak = maximum > 0 ? maximum : Math.max.apply(null, values) * 1.1
        if (peak <= 0) peak = 1
        var top = 4, h = height - 8
        function x(i) { return 3 + (width - 6) * i / (values.length - 1) }
        function y(v) { return top + h - h * Math.max(0, Math.min(1, v / peak)) }
        ctx.beginPath()
        ctx.moveTo(x(0), top + h)
        for (var i = 0; i < values.length; i++) ctx.lineTo(x(i), y(values[i]))
        ctx.lineTo(x(values.length - 1), top + h)
        ctx.closePath()
        ctx.fillStyle = Qt.rgba(tint.r, tint.g, tint.b, 0.12)
        ctx.fill()
        ctx.beginPath()
        for (var j = 0; j < values.length; j++) j === 0 ? ctx.moveTo(x(j), y(values[j])) : ctx.lineTo(x(j), y(values[j]))
        ctx.strokeStyle = tint
        ctx.lineWidth = 1.5
        ctx.stroke()
        ctx.beginPath()
        ctx.arc(x(values.length - 1), y(values[values.length - 1]), 3, 0, Math.PI * 2)
        ctx.fillStyle = tint
        ctx.fill()
    }
}
