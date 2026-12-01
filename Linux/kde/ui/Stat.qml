import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// A small caption over a monospaced value, with an optional unit. Given a `figure` (a `Provenance` from the
// status JSON), a known value gets its grade's dot and a missing one a dash in the colour of why it is
// missing; either opens the provenance card.
Column {
    id: stat
    property string title
    property string value: "—"
    property string unit: ""
    property int valueSize: 14
    property color tint: palette.text
    property var figure: null
    readonly property bool missing: value === "—"
    readonly property string availabilityState: figure && figure.availability ? figure.availability.state : ""
    readonly property var reason: Format.availability(availabilityState, palette.window)
    // A figure with nothing to say (a queue on an engine that never queues) is left out rather than dashed.
    visible: !(missing && availabilityState === "notApplicable")
    spacing: 3
    // One thing to a screen reader: "Total throughput: 218.1 tok/s", or why the figure is missing.
    Accessible.role: Accessible.StaticText
    Accessible.name: title + ": " + (missing ? (availabilityState !== "" ? "not known, " + reason.label : "not known") : value + (unit !== "" ? " " + unit : ""))

    Label { text: title; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
    Row {
        spacing: 4
        ConfidenceDot {
            figure: stat.missing ? null : stat.figure
            name: stat.title
            size: Math.max(6, Math.round(stat.valueSize * 0.5))
            anchors.verticalCenter: number.verticalCenter
        }
        Label {
            id: number
            text: value
            font.family: "monospace"; font.pixelSize: Look.px(valueSize); font.weight: Font.DemiBold
            color: stat.missing && stat.availabilityState !== "" ? stat.reason.color : tint
            opacity: stat.availabilityState === "stale" ? 0.6 : 1
            HoverHandler { id: dashHover; enabled: stat.missing && stat.availabilityState !== ""; cursorShape: Qt.PointingHandCursor }
            TapHandler { enabled: stat.missing && stat.availabilityState !== ""; onTapped: why.open() }
            ToolTip.visible: dashHover.hovered && !why.visible
            ToolTip.delay: 400
            ToolTip.text: stat.reason.label
            ProvenanceCard { id: why; figure: stat.figure; name: stat.title }
        }
        Label {
            text: unit; visible: unit !== "" && value !== "—"
            font.family: "monospace"; font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
            anchors.baseline: number.baseline
        }
    }
}
