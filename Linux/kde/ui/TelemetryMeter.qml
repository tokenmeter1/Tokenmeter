import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// How much of a server Tokenmeter can see, as a row of segments: one per figure that applies, in its grade's
// colour when known and its reason's colour when not, with "11 of 14 visible" beside it. Clicking it lists the
// figures (`TelemetryList`, compact) when `details` is on.
ColumnLayout {
    id: meter
    property var rows: []
    property bool details: true
    property string title: "Telemetry"
    readonly property var shown: rows.filter(function (row) { return !(row.provenance && row.provenance.availability && row.provenance.availability.state === "notApplicable") })
    readonly property var counts: Format.coverage(rows)
    visible: shown.length > 0
    spacing: 5
    Accessible.role: Accessible.StaticText
    Accessible.name: title + ": " + counts.visible + " of " + counts.applicable + " figures visible"

    RowLayout {
        Layout.fillWidth: true
        Label { text: meter.title; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
        Item { Layout.fillWidth: true }
        Label {
            text: meter.counts.visible + " of " + meter.counts.applicable + " visible"
                  + (meter.counts.switchable > 0 ? "  ·  " + meter.counts.switchable + " can be switched on" : "")
            font.pixelSize: Look.px(11); font.family: "monospace"; opacity: 0.8
        }
    }
    Row {
        id: bar
        Layout.fillWidth: true
        spacing: 2
        // Lets a click here open the list instead of starting the Monitor card drag.
        readonly property bool clickInCard: meter.details
        readonly property real segment: meter.shown.length > 0 ? (width - spacing * (meter.shown.length - 1)) / meter.shown.length : 0
        Repeater {
            model: meter.shown
            Rectangle {
                width: bar.segment; height: 6; radius: 2
                readonly property var p: modelData.provenance || ({})
                readonly property bool known: p.grade && p.grade !== "unknown" && p.availability && (p.availability.state === "reported" || p.availability.state === "stale")
                color: Format.segmentColor(p, palette.window)
                opacity: known ? 0.9 : 0.55
            }
        }
        HoverHandler { id: hover; enabled: meter.details; cursorShape: Qt.PointingHandCursor }
        TapHandler { enabled: meter.details; onTapped: list.open() }
        ToolTip.visible: hover.hovered && !list.visible
        ToolTip.delay: 500
        ToolTip.text: "What Tokenmeter can see of this server. Click for each figure."
    }

    Popup {
        id: list
        parent: bar
        y: bar.height + 6
        padding: 8
        margins: 8
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle { radius: 10; color: palette.window; border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.18) }
        // Short lines that stay inside the popover: each figure's explanation is a tooltip on hovering it.
        ColumnLayout {
            spacing: 4
            TelemetryList { Layout.preferredWidth: 360; rows: meter.rows; compact: true }
            Label {
                Layout.leftMargin: 6; Layout.topMargin: 4
                text: "Hover a figure for why it's missing or where it comes from."
                font.pixelSize: Look.px(10); opacity: Look.dim(0.5)
            }
        }
    }
}
