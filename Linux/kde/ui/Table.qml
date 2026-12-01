import QtQuick
import QtQuick.Controls
import "Look"

// A plain table: a row of headings, then rows of text. `columns` is [{ title, weight, right, bold }], where
// `weight` shares out the width and `right` aligns numbers; `rows` is a list of rows, each a list of cells.
// A cell is text, or { text, color } for one in colour.
Column {
    id: table
    property var columns: []
    property var rows: []
    property int gap: 14
    spacing: 7
    // To a screen reader: a table, and each row said as "heading: cell" pairs.
    Accessible.role: Accessible.Table
    Accessible.name: columns.map(function (column) { return column.title }).filter(function (title) { return title !== "" }).join(", ")
    function saidRow(cells) {
        var said = []
        for (var i = 0; i < columns.length && i < cells.length; i++) {
            var cell = cells[i], text = cell !== null && typeof cell === "object" ? cell.text : String(cell)
            if (text !== "") said.push(columns[i].title !== "" ? columns[i].title + ": " + text : text)
        }
        return said.join(", ")
    }

    readonly property real weights: {
        var sum = 0
        for (var i = 0; i < columns.length; i++) sum += columns[i].weight || 1
        return Math.max(1, sum)
    }
    function cellWidth(index) {
        return Math.max(0, (width - gap * (columns.length - 1)) * (columns[index].weight || 1) / weights)
    }

    Row {
        spacing: table.gap
        Repeater {
            model: table.columns
            Label {
                width: table.cellWidth(index)
                text: modelData.title; font.pixelSize: Look.px(12); opacity: Look.dim(0.6); elide: Text.ElideRight
                horizontalAlignment: modelData.right ? Text.AlignRight : Text.AlignLeft
            }
        }
    }
    Repeater {
        model: table.rows
        Row {
            id: line
            spacing: table.gap
            property var cells: modelData
            Accessible.role: Accessible.Row
            Accessible.name: table.saidRow(cells)
            Repeater {
                model: table.columns
                Label {
                    property var cell: line.cells[index]
                    readonly property bool rich: cell !== null && typeof cell === "object"
                    width: table.cellWidth(index)
                    text: rich ? cell.text : String(cell)
                    color: rich && cell.color ? cell.color : palette.text
                    font.pixelSize: Look.px(12)
                    font.family: modelData.right ? "monospace" : Qt.application.font.family
                    font.weight: modelData.bold ? Font.DemiBold : Font.Normal
                    elide: modelData.right ? Text.ElideRight : Text.ElideMiddle
                    horizontalAlignment: modelData.right ? Text.AlignRight : Text.AlignLeft
                }
            }
        }
    }
}
