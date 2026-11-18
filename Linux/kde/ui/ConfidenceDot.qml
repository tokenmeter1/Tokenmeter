import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// The mark beside a figure: the grade's dot when the figure is known, nothing when nothing says how it is
// known (a server on an older Tokenmeter). Clicking it opens the provenance card: the grade, where the figure
// came from and how Tokenmeter got to it. `figure` is a `Provenance` from the status JSON; `name` titles the card.
Item {
    id: mark
    property var figure: null
    property string name: ""
    property real size: 8
    readonly property var grades: Format.grades(palette.window)
    readonly property string grade: figure && figure.grade ? figure.grade : "unknown"
    readonly property var style: grades[grade] || grades.unknown
    readonly property bool known: figure !== null && figure !== undefined && grade !== "unknown"
    visible: known
    implicitWidth: size
    implicitHeight: size

    GradeMark { anchors.fill: parent; grade: mark.grade; size: mark.size }

    // A larger target than the dot itself, so it can be clicked. Pointer handlers rather than a MouseArea,
    // so the Monitor's drag-to-reorder area over the cards doesn't take the click.
    Item {
        anchors.centerIn: parent
        width: 20; height: 20
        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: card.open() }
        ToolTip.visible: hover.hovered && !card.visible
        ToolTip.delay: 500
        ToolTip.text: mark.style.label + ". " + (Format.gradeMeaning[mark.grade] || "")
    }

    ProvenanceCard { id: card; figure: mark.figure; name: mark.name }
}
