import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Welcome's tour (App/SetupMap.swift, `SetupTour`): Gizmo builds the picture in three steps, the agent's reporter,
// the Engine Proxy on the line to the model, the MCP Proxy on the line to a tool server. Each step says why it is
// done this way, the ports in and out, and what Tokenmeter keeps and never keeps; its button does the step here.
// The last step's button opens the Setup page, which shows the real picture from then on.
Card {
    id: card
    property var tour: null
    property int step: 0
    signal actionRequested(string action)
    signal skipped()
    signal finished()

    readonly property var steps: tour ? tour.steps : []
    readonly property var current: steps.length > step ? steps[step] : null
    readonly property var tones: Format.tones(palette.window)
    readonly property var room: Format.room
    padding: 16

    function chipColor(on, colour) { return Qt.rgba(colour.r, colour.g, colour.b, on ? 0.14 : 0.11) }

    ColumnLayout {
        width: parent.width
        spacing: 12

        // The three steps, as tabs: a tick once a step is done here.
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Repeater {
                model: card.steps
                RowLayout {
                    spacing: 8
                    Rectangle {
                        objectName: "tourTab:" + modelData.id
                        readonly property bool on: index === card.step
                        height: 32; radius: 16; width: tabRow.implicitWidth + 22
                        color: card.room.raised
                        border.color: on ? card.room.accent : card.room.line
                        Row {
                            id: tabRow
                            x: 7; anchors.verticalCenter: parent.verticalCenter; spacing: 8
                            Rectangle {
                                width: 22; height: 22; radius: 11
                                color: modelData.done && index !== card.step ? card.tones.green : "transparent"
                                border.color: modelData.done && index !== card.step ? card.tones.green : index === card.step ? card.room.accent : card.room.faint
                                border.width: 1.4
                                Label {
                                    anchors.centerIn: parent
                                    text: modelData.done && index !== card.step ? "✓" : modelData.number
                                    color: modelData.done && index !== card.step ? card.tones.onTone : index === card.step ? card.room.accent : card.room.muted
                                    font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                                }
                            }
                            Label { anchors.verticalCenter: parent.verticalCenter; text: modelData.name; color: index === card.step ? card.room.ink : card.room.muted; font.pixelSize: Look.px(13) }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: card.step = index }
                    }
                    Rectangle { visible: index < card.steps.length - 1; width: 22; height: 1; color: card.room.line }
                }
            }
            Item { Layout.fillWidth: true }
            Label { text: card.steps.length ? "Step " + (card.step + 1) + " of " + card.steps.length : ""; color: card.room.muted; font.pixelSize: Look.px(11) }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 14
            GizmoSays {
                Layout.preferredWidth: 220
                Layout.alignment: Qt.AlignTop
                text: card.current ? card.current.bubble : ""
                mood: card.current ? card.current.mood : "content"
            }
            SetupSheetView {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                Layout.alignment: Qt.AlignTop
                sheet: card.current ? card.current.sheet : null
            }
        }

        // Why this way, the ports, and what is kept.
        GridLayout {
            Layout.fillWidth: true
            columns: card.width > 860 ? 3 : 1
            columnSpacing: 12; rowSpacing: 12
            Rectangle {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                implicitHeight: whyColumn.implicitHeight + 26
                radius: 12; color: card.room.raised; border.color: card.room.line
                Column {
                    id: whyColumn
                    x: 13; y: 13; width: parent.width - 26; spacing: 7
                    Label { text: "WHY THIS WAY"; color: card.room.muted; font.pixelSize: Look.px(11); font.weight: Font.Bold; font.letterSpacing: 0.7 }
                    Label { width: parent.width; wrapMode: Text.Wrap; text: card.current ? card.current.why : ""; color: card.room.soft; font.pixelSize: Look.px(13) }
                }
            }
            Rectangle {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                implicitHeight: portsColumn.implicitHeight + 26
                radius: 12; color: card.room.raised; border.color: card.room.line
                Column {
                    id: portsColumn
                    x: 13; y: 13; width: parent.width - 26; spacing: 5
                    Label { text: "PORTS IN / OUT"; color: card.room.muted; font.pixelSize: Look.px(11); font.weight: Font.Bold; font.letterSpacing: 0.7 }
                    Repeater {
                        model: card.current ? card.current.ports : []
                        Row {
                            width: portsColumn.width
                            spacing: 8
                            Label { width: parent.width * 0.36; wrapMode: Text.Wrap; text: modelData.what; color: card.room.muted; font.pixelSize: Look.px(12) }
                            Label {
                                width: parent.width * 0.64 - 8; wrapMode: Text.Wrap; textFormat: Text.StyledText; font.pixelSize: Look.px(12); color: card.room.soft
                                text: (modelData.direction === "in" ? "<b><font color='" + card.tones.green + "'>IN</font></b> "
                                       : modelData.direction === "out" ? "<b><font color='" + card.tones.violet + "'>OUT</font></b> " : "")
                                      + (modelData.value !== "" ? "<font face='DejaVu Sans Mono' color='" + card.room.ink + "'>" + modelData.value.replace(/</g, "&lt;").replace(/>/g, "&gt;") + "</font> " : "")
                                      + modelData.note
                            }
                        }
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                implicitHeight: keptColumn.implicitHeight + 26
                radius: 12; color: card.room.raised; border.color: card.room.line
                Column {
                    id: keptColumn
                    x: 13; y: 13; width: parent.width - 26; spacing: 7
                    Label { text: "WHAT TOKENMETER KEEPS"; color: card.room.muted; font.pixelSize: Look.px(11); font.weight: Font.Bold; font.letterSpacing: 0.7 }
                    Flow {
                        width: parent.width; spacing: 5
                        Repeater {
                            model: card.current ? card.current.keep : []
                            Rectangle {
                                height: 20; radius: 10; width: keepText.implicitWidth + 16
                                color: card.chipColor(true, card.tones.blue)
                                Label { id: keepText; anchors.centerIn: parent; text: modelData; color: card.tones.sky; font.pixelSize: Look.px(11) }
                            }
                        }
                    }
                    Label { text: "NEVER KEPT"; color: card.room.muted; font.pixelSize: Look.px(11); font.weight: Font.Bold; font.letterSpacing: 0.7 }
                    Flow {
                        width: parent.width; spacing: 5
                        Repeater {
                            model: card.current ? card.current.never : []
                            Rectangle {
                                height: 20; radius: 10; width: neverText.implicitWidth + 16
                                color: card.chipColor(false, card.tones.red)
                                Label { id: neverText; anchors.centerIn: parent; text: modelData; color: card.tones.rose; font.pixelSize: Look.px(11); font.strikeout: true }
                            }
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Button {
                text: card.step > 0 ? "Back" : "Skip the Tour"
                onClicked: card.step > 0 ? card.step-- : card.skipped()
            }
            Item { Layout.fillWidth: true }
            Label {
                Layout.maximumWidth: 360; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignRight
                text: card.current ? card.current.note : ""; color: card.current && card.current.done ? card.tones.green : card.room.muted; font.pixelSize: Look.px(11)
            }
            Button {
                objectName: "tourStepButton"
                visible: card.current !== null && card.current.button !== ""
                text: card.current ? card.current.button : ""
                onClicked: card.actionRequested(card.current.action)
            }
            Button {
                objectName: "tourNext"
                text: card.step < card.steps.length - 1 ? "Next" : "Show Me My Setup"
                highlighted: true
                palette.button: card.room.accent
                palette.buttonText: card.room.onAccent
                font.weight: Font.DemiBold
                onClicked: card.step < card.steps.length - 1 ? card.step++ : card.finished()
            }
        }
    }
}
