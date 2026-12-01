import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// Bars over time. `bars` is [{ label, value, tick }]: `tick` is the text under the bar, "" for none.
Item {
    id: chart
    property var bars: []
    property color tint: palette.highlight
    // What a bar's value is, for its tooltip; values that aren't token counts say `plain` and are shown as they are.
    property string unit: " tokens"
    property bool plain: false
    property real barWidth: 28
    function shown(value) { return plain ? (value >= 100 ? value.toFixed(0) : value.toFixed(1)) : Format.compactTokens(value) }
    implicitHeight: 190
    // What the bars show ("Tokens by day"), said before their summary to a screen reader.
    property string about: ""
    Accessible.role: Accessible.Chart
    Accessible.name: {
        var said = about !== "" ? about + ". " : "Chart. "
        if (bars.length === 0) return said + "No data yet."
        var top = bars[0], last = bars[bars.length - 1], sum = 0
        for (var i = 0; i < bars.length; i++) { sum += bars[i].value; if (bars[i].value > top.value) top = bars[i] }
        return said + bars.length + " bars, " + shown(sum) + unit + " in all. Highest: " + top.label + ", " + shown(top.value) + unit
            + ". Latest: " + last.label + ", " + shown(last.value) + unit + "."
    }
    readonly property real peak: Math.max(1, Math.max.apply(null, bars.map(function (b) { return b.value })))
    readonly property real gutter: 44
    readonly property real slot: bars.length > 0 ? (width - gutter) / bars.length : 0

    Repeater {
        model: 5
        Item {
            y: (chart.height - 22) * (1 - index / 4)
            width: chart.width
            Rectangle { x: chart.gutter; width: parent.width - chart.gutter; height: 1; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.1) }
            Label { width: chart.gutter - 6; y: -7; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(10); opacity: Look.dim(0.55); text: chart.shown(chart.peak * index / 4) }
        }
    }
    Repeater {
        model: chart.bars
        Item {
            x: chart.gutter + index * chart.slot
            width: chart.slot; height: chart.height
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(1, Math.min(chart.barWidth, chart.slot * 0.72))
                height: modelData.value > 0 ? Math.max(2, (chart.height - 22) * modelData.value / chart.peak) : 0
                y: chart.height - 22 - height
                radius: Math.min(3, width / 2)
                color: chart.tint
                opacity: hover.hovered ? 1 : 0.85
            }
            Label {
                visible: modelData.tick !== ""
                anchors.horizontalCenter: parent.horizontalCenter
                y: chart.height - 15; font.pixelSize: Look.px(10); opacity: Look.dim(0.55); text: modelData.tick
            }
            HoverHandler { id: hover }
            ToolTip.visible: hover.hovered
            ToolTip.text: modelData.label + ": " + chart.shown(modelData.value) + chart.unit
        }
    }
}
