import QtQuick

// A horizontal bar split into coloured parts by size. `parts` is [{ value, color }].
// An Item rather than a Row: a Row's implicit width is its parts' widths, which follow the bar's own width, so in a
// layout every refresh resized the bar from inside its polish (a "polish() loop"). Give it a width, or fill a layout.
Item {
    id: bar
    property var parts: []
    property int barHeight: 14
    property int spacing: 2
    readonly property var shown: parts.filter(function (p) { return p.value > 0 })
    readonly property real total: shown.reduce(function (sum, p) { return sum + p.value }, 0)
    // Each part's width: at least 2 px so a sliver still shows, the rest shared by size, never wider than the bar.
    readonly property var widths: {
        var room = Math.max(0, width - spacing * Math.max(0, shown.length - 1))
        if (total <= 0 || room <= 0) return shown.map(function () { return 0 })
        var least = Math.min(2, room / shown.length)
        var spare = room - least * shown.length
        return shown.map(function (p) { return least + spare * p.value / total })
    }
    implicitWidth: 120
    implicitHeight: barHeight
    height: barHeight

    Row {
        spacing: bar.spacing
        Repeater {
            model: bar.shown
            Rectangle {
                width: bar.widths[index] || 0
                height: bar.barHeight; radius: 3; color: modelData.color
            }
        }
    }
}
