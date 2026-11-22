import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// An engine's figures one per line: the grade's dot or the reason's dash, the figure, the grade or reason in its
// colour, and where it comes from or what to switch on. Figures with nothing to report are left out. `compact`
// (the Monitor card's popover) leaves the explanation out of the line and shows it as a tooltip on hovering it.
ColumnLayout {
    id: list
    property var rows: []
    property bool compact: false
    readonly property var grades: Format.grades(palette.window)
    spacing: 0

    Repeater {
        model: list.rows.filter(function (row) { return !(row.provenance && row.provenance.availability && row.provenance.availability.state === "notApplicable") })
        Item {
            id: line
            readonly property var p: modelData.provenance || ({})
            readonly property string availabilityState: p.availability ? p.availability.state : "notSupported"
            readonly property bool known: (availabilityState === "reported" || availabilityState === "stale") && !!p.grade && p.grade !== "unknown"
            readonly property var reason: Format.availability(availabilityState, palette.window)
            readonly property string note: known ? (p.source || "") : (p.availability && p.availability.hint ? p.availability.hint : (p.method || ""))
            readonly property bool hovered: hover.hovered
            Layout.fillWidth: true
            implicitHeight: row.implicitHeight + 12
            implicitWidth: row.implicitWidth + 12
            Rectangle {
                anchors.fill: parent; radius: 6
                visible: list.compact && line.hovered
                color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.07)
            }
            RowLayout {
                id: row
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: list.compact ? 6 : 0; rightMargin: list.compact ? 6 : 0 }
                spacing: 10
                Item {
                    Layout.preferredWidth: 12; Layout.preferredHeight: 12
                    ConfidenceDot { anchors.centerIn: parent; figure: line.p; name: modelData.label; size: 9; visible: line.known }
                    Rectangle { anchors.centerIn: parent; visible: !line.known; width: 10; height: 2.5; radius: 1.25; color: line.reason.color }
                }
                Label { text: modelData.label; font.pixelSize: Look.px(12); Layout.preferredWidth: 150; elide: Text.ElideRight }
                Label {
                    Layout.preferredWidth: 130; Layout.fillWidth: list.compact
                    text: line.known ? (list.grades[line.p.grade] || list.grades.unknown).label : line.reason.label
                    color: line.known ? (list.grades[line.p.grade] || list.grades.unknown).word : line.reason.color
                    font.pixelSize: Look.px(12); font.weight: Font.DemiBold
                    font.underline: !line.known && !!line.reason.link
                }
                Label {
                    visible: !list.compact
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    text: line.note
                }
            }
            // A pointer handler rather than a MouseArea, so the Monitor's drag-to-reorder area doesn't take it.
            HoverHandler { id: hover; enabled: list.compact && line.note !== "" }
            ToolTip {
                visible: list.compact && line.note !== "" && line.hovered
                delay: 300
                x: parent.width + 8
                y: (parent.height - height) / 2
                width: Math.min(implicitWidth, 300)
                contentItem: Label { text: line.note; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: palette.toolTipText }
            }
        }
    }
}
