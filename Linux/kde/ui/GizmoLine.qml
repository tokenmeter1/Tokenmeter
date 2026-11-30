import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// What Gizmo says by himself when a page opens, as one line above the page: the pages move down by its height, so
// it never lies over a figure. Show Me points at what it is about, More opens his bubble with the rest (the other
// notes, Not on This Page, Quiet Until Tomorrow), × waves it away. Nothing here moves or repeats.
Rectangle {
    id: strip
    property GizmoDock dock
    readonly property var room: Format.room
    readonly property var tones: Format.darkTones
    readonly property bool shown: dock !== null && dock.lineShown
    objectName: "gizmoLine"
    visible: shown
    implicitHeight: shown ? Math.max(34, row.implicitHeight + 8) : 0
    color: Qt.rgba(0x6A / 255, 0x55 / 255, 0xD8 / 255, 0.16)

    Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: strip.room.line }
    RowLayout {
        id: row
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 24; rightMargin: 14 }
        spacing: 8
        Label {
            text: "GIZMO"
            color: strip.tones.violet; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 1
        }
        Label {
            id: says
            objectName: "gizmoLineSays"
            Layout.fillWidth: true
            elide: Text.ElideRight; maximumLineCount: 1
            textFormat: Text.StyledText
            color: strip.room.ink; font.pixelSize: Look.px(13)
            text: strip.shown ? "<b>" + Format.escape(strip.dock.note.text) + "</b>"
                                + (strip.dock.note.flourish ? " <i>" + Format.escape(strip.dock.note.flourish) + "</i>" : "") : ""
            // Cut short at this width: the whole of it on hover (and under More).
            HoverHandler { id: over }
            ToolTip.visible: over.hovered && says.truncated
            ToolTip.text: strip.shown ? strip.dock.note.text + (strip.dock.note.flourish ? " " + strip.dock.note.flourish : "") : ""
        }
        component Act: Button {
            font.pixelSize: Look.px(11)
            topPadding: 3; bottomPadding: 3; leftPadding: 9; rightPadding: 9
            implicitHeight: 24
        }
        Act {
            objectName: "gizmoLineShowMe"
            text: "Show Me"; highlighted: true
            visible: strip.shown && !!strip.dock.note.figure
            onClicked: strip.dock.pointAt(strip.dock.note.figure)
        }
        Act {
            objectName: "gizmoLineMore"
            text: "More"
            onClicked: strip.dock.brief = false
        }
        Act {
            objectName: "gizmoLineClose"
            text: "×"
            Accessible.name: "Close Gizmo's note"
            onClicked: strip.dock.dismiss()
        }
    }
}
