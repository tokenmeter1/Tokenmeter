import QtQuick

// A horizontal bar split into coloured parts by size. `parts` is [{ value, color }].
Row {
    id: bar
    property var parts: []
    property int barHeight: 14
    spacing: 2
    readonly property var shown: parts.filter(function (p) { return p.value > 0 })
    readonly property real total: shown.reduce(function (sum, p) { return sum + p.value }, 0)
    height: barHeight

    Repeater {
        model: bar.shown
        Rectangle {
            width: bar.total > 0 ? Math.max(2, (bar.width - bar.spacing * (bar.shown.length - 1)) * modelData.value / bar.total) : 0
            height: bar.barHeight; radius: 3; color: modelData.color
        }
    }
}
