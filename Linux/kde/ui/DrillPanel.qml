import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Gizmo's card while an incident drill is played: the question ("Where did the time go?"), a hint when the player
// has been looking for a while with nothing pinned, the figure pinned as the evidence, the three verdicts, and after
// one of them the reveal: whether it was right, the figures that prove it, the red herring and why it misled, what
// the Doctor would have said live, and where to look on your own machines. A wrong verdict gets one "look again"
// before the answer. It folds to its header so it never hides what is being investigated.
Rectangle {
    id: panel
    property Backend backend
    readonly property var drill: backend ? backend.drill : null
    readonly property var reveal: backend ? backend.drillReveal : null
    readonly property var tones: Format.darkTones
    readonly property var room: Format.room
    visible: drill !== null
    width: 300
    height: folded ? header.height + 20 : Math.min(body.implicitHeight + header.height + 30, parent ? parent.height - 24 : 600)
    radius: 12
    color: room.raised
    border.color: tones.violet
    border.width: 2

    property bool folded: false
    // Seconds since the drill started, for the hint.
    property int elapsed: 0
    Timer {
        interval: 1000; repeat: true; running: panel.visible && panel.reveal === null
        onTriggered: panel.elapsed = Math.round((Date.now() - panel.backend.drillStarted) / 1000)
    }
    onDrillChanged: { folded = false; elapsed = 0 }
    readonly property bool hintOffered: drill !== null && reveal === null && backend.drillPin === null
        && elapsed >= drill.hintAfter && backend.drillHints < drill.hints.length

    RowLayout {
        id: header
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
        spacing: 8
        GizmoAvatar {
            Layout.preferredWidth: 30; Layout.preferredHeight: 30
            stage: 1; mood: panel.reveal ? (panel.reveal.right ? "content" : "concerned") : "busy"; animated: false
        }
        Label {
            Layout.fillWidth: true
            text: panel.drill ? "Drill " + panel.drill.number + ": Where did the time go?" : ""
            color: panel.room.ink; font.pixelSize: Look.px(13); font.weight: Font.Bold; elide: Text.ElideRight
        }
        ToolButton {
            text: panel.folded ? "+" : "−"
            onClicked: panel.folded = !panel.folded
            ToolTip.visible: hovered; ToolTip.text: panel.folded ? "Show Gizmo's question" : "Fold it away while you look"
        }
    }

    Flickable {
        anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: parent.bottom; margins: 12; topMargin: 6 }
        visible: !panel.folded
        clip: true
        contentHeight: body.implicitHeight
        ColumnLayout {
            id: body
            width: parent.width
            spacing: 10

            // The question, until it is answered.
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.reveal === null
                text: panel.drill ? panel.drill.question : ""
                color: panel.room.ink; font.pixelSize: Look.px(12)
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.backend !== null && panel.backend.drillLookAgain && panel.reveal === null
                text: "Not quite. Look again: open the figures around the slow task and ask what it was waiting for."
                color: panel.tones.amber; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
            }
            // Hints already shown, and the offer of the next one.
            Repeater {
                model: panel.drill && panel.reveal === null ? panel.drill.hints.slice(0, panel.backend.drillHints) : []
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: "Hint: " + modelData
                    color: panel.tones.sky; font.pixelSize: Look.px(11)
                }
            }
            Button {
                visible: panel.hintOffered
                text: "Stuck? A hint"
                onClicked: panel.backend.drillHints += 1
            }

            // The evidence pinned.
            Rectangle {
                Layout.fillWidth: true
                visible: panel.reveal === null
                implicitHeight: evidence.implicitHeight + 16; radius: 8
                color: Qt.rgba(150 / 255, 117 / 255, 1, 0.12)
                Label {
                    id: evidence
                    objectName: "drillPinned"
                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 8 }
                    wrapMode: Text.Wrap
                    text: panel.backend && panel.backend.drillPin
                        ? "Your evidence: " + panel.backend.drillPin.label + ". Click it again to unpin."
                        : "Pin your evidence: click a figure in a Machine Room drawer, a part of a task's wait strip, or a reply's first token in Sessions."
                    color: panel.room.ink; font.pixelSize: Look.px(11)
                }
            }

            // The three verdicts, the same in every drill.
            Label {
                visible: panel.reveal === null
                text: "The time went to…"
                color: panel.room.soft; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
            }
            Repeater {
                model: panel.drill && panel.reveal === null ? panel.drill.verdicts : []
                Button {
                    objectName: "verdict_" + modelData.key
                    Layout.fillWidth: true
                    text: modelData.label
                    onClicked: panel.backend.answerDrill(modelData.key)
                }
            }

            // The reveal.
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.reveal !== null
                text: panel.reveal ? panel.reveal.gizmo : ""
                color: panel.reveal && panel.reveal.right ? panel.tones.green : panel.room.ink
                font.pixelSize: Look.px(12); font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.reveal !== null
                text: panel.reveal ? panel.reveal.pinNote : ""
                color: panel.reveal && panel.reveal.pinRight ? panel.tones.green : panel.room.soft; font.pixelSize: Look.px(11)
            }
            Label {
                visible: panel.reveal !== null
                text: "WHAT PROVES IT"; color: panel.room.muted; font.pixelSize: Look.px(10); font.weight: Font.Bold
            }
            Repeater {
                model: panel.reveal ? panel.reveal.proofs : []
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: "✓ " + modelData.label + (modelData.page === "room" ? " (Machine Room)" : " (Sessions)")
                    color: panel.room.ink; font.pixelSize: Look.px(11)
                }
            }
            Label {
                visible: panel.reveal !== null
                text: "THE RED HERRING"; color: panel.room.muted; font.pixelSize: Look.px(10); font.weight: Font.Bold
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.reveal !== null
                text: panel.reveal ? panel.reveal.herring : ""
                color: panel.room.soft; font.pixelSize: Look.px(11)
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.reveal !== null
                text: panel.reveal ? (panel.reveal.doctor !== "" ? "Live, the Doctor would have said: “" + panel.reveal.doctor + "”."
                                                                  : "Live, the Doctor would have said nothing: it can't see inside this engine.")
                    + " " + panel.reveal.fix : ""
                color: panel.room.soft; font.pixelSize: Look.px(11)
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: panel.reveal !== null
                text: panel.reveal ? panel.reveal.lookHere : ""
                color: panel.tones.sky; font.pixelSize: Look.px(11)
            }
            RowLayout {
                visible: panel.reveal !== null
                spacing: 8
                Button { text: "Play It Again"; onClicked: panel.backend.startDrill(panel.drill.id) }
                Button { text: "Leave Drill"; highlighted: true; onClicked: panel.backend.leaveDrill() }
            }
        }
    }
}
