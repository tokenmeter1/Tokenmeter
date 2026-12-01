import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Setup: how the coding agents of this machine (or of another member of the mesh) reach their models and their
// tools, as Tokenmeter sees it right now, and what would let it see more (App/SetupMap.swift, `GET /setup/map`).
// The picture is read again every few seconds while the page shows, so a change (a reporter installed, a proxy
// made) shows up by itself. Each card's button does its fix (`setup-fix:` actions, `POST /setup/fix`).
Flickable {
    id: page
    property Backend backend
    property bool active: false
    // Bumped by the window after a fix, so the picture is read again at once.
    property int revision: 0
    onRevisionChanged: if (active) load()
    // A button was pressed: its action, as in the command palette.
    signal actionRequested(string action)
    signal tourRequested()

    readonly property var tones: Format.tones(palette.window)
    readonly property var room: Format.room
    property var answer: null
    property string machine: "here"

    function load() {
        backend.get("/setup/map" + (machine === "here" ? "" : "?machine=" + encodeURIComponent(machine)), function (got) { if (got) page.answer = got })
    }
    onMachineChanged: load()
    Connections { target: page.backend; function onConnectedChanged() { if (page.backend.connected && page.active) page.load() } }
    Timer { interval: 5000; repeat: true; triggeredOnStart: true; running: page.active && page.backend.running; onTriggered: page.load() }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1180, width - 48)

    function toneColor(name) { return name === "green" ? tones.green : name === "amber" ? tones.amber : tones.grey }

    ColumnLayout {
        id: column
        x: (page.width - page.columnWidth) / 2
        y: 24
        width: page.columnWidth
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Label { text: "Setup"; font.pixelSize: Look.px(26); font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: "What Tokenmeter sees on " + (page.answer ? page.answer.machine : "this computer") + " right now, and what would let it see more"
                    font.pixelSize: Look.px(15); color: page.room.accent
                }
            }
            ComboBox {
                id: picker
                objectName: "setupMachine"
                Layout.alignment: Qt.AlignBottom
                visible: page.answer !== null && page.answer.machines.length > 1
                model: page.answer ? page.answer.machines : []
                textRole: "name"
                implicitWidth: 190
                currentIndex: page.answer ? Math.max(0, page.answer.machines.findIndex(function (m) { return m.id === page.machine })) : 0
                onActivated: function (index) { page.machine = page.answer.machines[index].id }
            }
            Button {
                Layout.alignment: Qt.AlignBottom
                text: "Replay the Tour"
                onClicked: page.tourRequested()
            }
        }

        // How many lines are seen working, and how many things could be better.
        Row {
            spacing: 8
            visible: page.answer !== null && page.answer.lines > 0
            Rectangle {
                height: 20; radius: 10; width: seenText.implicitWidth + 16
                color: Qt.rgba(page.tones.green.r, page.tones.green.g, page.tones.green.b, 0.14)
                Label { id: seenText; anchors.centerIn: parent; text: page.answer ? page.answer.seen + " of " + page.answer.lines + " lines seen" : ""; color: page.tones.green; font.pixelSize: Look.px(11) }
            }
            Rectangle {
                visible: page.answer !== null && page.answer.improve > 0
                height: 20; radius: 10; width: improveText.implicitWidth + 16
                color: Qt.rgba(page.tones.amber.r, page.tones.amber.g, page.tones.amber.b, 0.14)
                Label { id: improveText; anchors.centerIn: parent; text: page.answer ? page.answer.improve + " to improve" : ""; color: page.tones.amber; font.pixelSize: Look.px(11) }
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: page.answer && page.answer.remote ? "read from " + page.answer.machine + " through the mesh" : "updates by itself"
                color: page.room.muted; font.pixelSize: Look.px(11)
            }
        }

        Card {
            Layout.fillWidth: true
            padding: 16
            RowLayout {
                width: parent.width
                spacing: 16
                GizmoSays {
                    Layout.preferredWidth: 220
                    Layout.alignment: Qt.AlignTop
                    text: page.answer ? page.answer.gizmo : ""
                    mood: page.answer ? page.answer.mood : "content"
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    SetupSheetView {
                        Layout.fillWidth: true
                        Layout.preferredHeight: implicitHeight
                        sheet: page.answer ? page.answer.sheet : null
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap
                        visible: page.answer !== null && !!page.answer.empty
                        text: page.answer && page.answer.empty ? page.answer.empty : ""
                        color: page.room.soft; font.pixelSize: Look.px(13)
                    }
                }
            }
        }

        // What to improve first, then what works.
        GridLayout {
            Layout.fillWidth: true
            columns: page.columnWidth > 900 ? 3 : page.columnWidth > 600 ? 2 : 1
            columnSpacing: 12; rowSpacing: 12
            Repeater {
                model: page.answer ? page.answer.cards : []
                Card {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    padding: 14
                    objectName: "setupCard:" + modelData.id
                    Column {
                        width: parent.width
                        spacing: 8
                        Row {
                            spacing: 7
                            Rectangle { width: 9; height: 9; radius: 4.5; color: page.toneColor(modelData.tone); anchors.verticalCenter: parent.verticalCenter }
                            Label { text: modelData.title.toUpperCase(); color: page.room.muted; font.pixelSize: Look.px(11); font.weight: Font.Bold; font.letterSpacing: 0.7 }
                        }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.detail; color: page.room.soft; font.pixelSize: Look.px(13) }
                        Rectangle {
                            visible: modelData.ports !== ""
                            height: 20; radius: 5; width: portsText.implicitWidth + 14
                            color: page.room.field; border.color: page.room.line
                            Label { id: portsText; anchors.centerIn: parent; text: modelData.ports; font.family: "DejaVu Sans Mono"; font.pixelSize: Look.px(11); color: page.room.ink }
                        }
                        // Its button, or that it works, on a line of its own so a long title never runs out of the card.
                        RowLayout {
                            width: parent.width
                            visible: modelData.button !== "" || modelData.tone === "green"
                            Item { Layout.fillWidth: true }
                            Label {
                                visible: modelData.button === "" && modelData.tone === "green"
                                text: "Seen working"; color: page.tones.green; font.pixelSize: Look.px(11)
                            }
                            Button {
                                visible: modelData.button !== ""
                                text: modelData.button
                                highlighted: modelData.tone === "amber"
                                palette.button: highlighted ? page.room.accent : page.room.raised
                                palette.buttonText: highlighted ? page.room.onAccent : page.room.ink
                                onClicked: page.actionRequested(modelData.action)
                            }
                        }
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            text: "Tokenmeter only reads what already passes by: nothing is sent to test a line. A proxy passes each request and its reply on unchanged and keeps the numbers; a reporter writes events, never what was said."
            color: page.room.faint; font.pixelSize: Look.px(11)
        }
    }
}
