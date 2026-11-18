import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// An engine's figures one per line: the grade's dot or the reason's dash, the figure, the grade or reason in its
// colour, and where it comes from or what to switch on. Figures with nothing to report are left out.
ColumnLayout {
    id: list
    property var rows: []
    readonly property var grades: Format.grades(palette.window)
    spacing: 0

    Repeater {
        model: list.rows.filter(function (row) { return !(row.provenance && row.provenance.availability && row.provenance.availability.state === "notApplicable") })
        RowLayout {
            readonly property var p: modelData.provenance || ({})
            readonly property string availabilityState: p.availability ? p.availability.state : "notSupported"
            readonly property bool known: (availabilityState === "reported" || availabilityState === "stale") && !!p.grade && p.grade !== "unknown"
            readonly property var reason: Format.availability(availabilityState, palette.window)
            Layout.fillWidth: true
            Layout.topMargin: 6; Layout.bottomMargin: 6
            spacing: 10
            Item {
                Layout.preferredWidth: 12; Layout.preferredHeight: 12
                ConfidenceDot { anchors.centerIn: parent; figure: parent.parent.p; name: modelData.label; size: 9; visible: parent.parent.known }
                Rectangle { anchors.centerIn: parent; visible: !parent.parent.known; width: 10; height: 2.5; radius: 1.25; color: parent.parent.reason.color }
            }
            Label { text: modelData.label; font.pixelSize: 12; Layout.preferredWidth: 150; elide: Text.ElideRight }
            Label {
                Layout.preferredWidth: 130
                text: known ? (list.grades[p.grade] || list.grades.unknown).label : reason.label
                color: known ? (list.grades[p.grade] || list.grades.unknown).word : reason.color
                font.pixelSize: 12; font.weight: Font.DemiBold
                font.underline: !known && !!reason.link
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.7
                text: known ? (p.source || "") : (p.availability && p.availability.hint ? p.availability.hint : (p.method || ""))
            }
        }
    }
}
