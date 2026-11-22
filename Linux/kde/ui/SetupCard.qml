import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Getting set up: the five things that make Tokenmeter useful, at the top of the Monitor, each ticking itself off
// once it is true, with a button to where it is done and Gizmo's line under it (see App/SetupChecklist.swift and
// `GET /setup`). Hide puts it away until Settings brings it back; it also goes by itself once all five are done.
ColumnLayout {
    id: setup
    property Backend backend
    // Whether the Monitor is showing: it is read again every few seconds only then.
    property bool active: true
    // The window's way to start the service at login and whether it does (null where the window can't).
    property var control: null
    // A button was pressed: its action, as in the command palette ("connect-agent", "settings:alerts"…).
    signal actionRequested(string action)

    readonly property var tones: Format.tones(palette.window)
    readonly property var room: Format.room
    property var answer: null
    visible: answer !== null && answer.shown === true
    spacing: 12

    // The window knows from systemd itself whether the service starts at login; the service reads the files.
    function query() { return control && control.method !== "" ? "?login=" + (control.startsAtLogin ? 1 : 0) : "" }
    function load() { backend.get("/setup" + query(), function (got) { setup.answer = got }) }
    function show(on) {
        backend.send("POST", "/setup" + query(), { shown: on }, function (error, got) { if (got) setup.answer = got })
    }
    Connections { target: setup.backend; function onConnectedChanged() { if (setup.backend.connected) setup.load() } }
    Connections { target: setup.control; ignoreUnknownSignals: true; function onChanged() { setup.load() } }
    Timer { interval: 5000; repeat: true; triggeredOnStart: true; running: setup.active && setup.backend.running; onTriggered: setup.load() }

    Card {
        Layout.fillWidth: true
        padding: 18
        border.color: Qt.rgba(72 / 255, 184 / 255, 255 / 255, 0.35)
        Column {
            width: parent.width
            spacing: 10
            RowLayout {
                width: parent.width
                Label {
                    text: "Getting set up  ·  " + (setup.answer ? setup.answer.done + " of " + setup.answer.total : "")
                    font.bold: true; font.pixelSize: Look.px(14)
                }
                Item { Layout.fillWidth: true }
                Button {
                    flat: true
                    text: "Hide"
                    font.pixelSize: Look.px(11)
                    onClicked: setup.show(false)
                    ToolTip.visible: hovered
                    ToolTip.delay: 400
                    ToolTip.text: "It comes back under Settings, Monitor."
                }
            }
            // How far along, as in the mockup: a thin bar in the Room's blue.
            Rectangle {
                width: parent.width; height: 4; radius: 2
                color: Qt.rgba(1, 1, 1, 0.07)
                Rectangle {
                    width: setup.answer && setup.answer.total > 0 ? parent.width * setup.answer.done / setup.answer.total : 0
                    height: parent.height; radius: 2; color: setup.room.accent
                    Behavior on width { NumberAnimation { duration: 250 } }
                }
            }
            Repeater {
                model: setup.answer ? setup.answer.steps : []
                RowLayout {
                    width: parent.width
                    spacing: 12
                    // A tick once done, an amber ring for the step to do next, a grey ring for the rest.
                    Canvas {
                        Layout.preferredWidth: 16; Layout.preferredHeight: 16
                        Layout.alignment: Qt.AlignTop
                        Layout.topMargin: 2
                        readonly property bool done: modelData.done
                        readonly property color ink: done ? setup.tones.green : modelData.primary ? setup.tones.amber : setup.room.faint
                        onInkChanged: requestPaint()
                        onDoneChanged: requestPaint()
                        onPaint: {
                            var c = getContext("2d")
                            c.reset()
                            c.strokeStyle = ink
                            c.lineWidth = 1.6
                            c.lineCap = "round"; c.lineJoin = "round"
                            c.beginPath()
                            if (done) { c.moveTo(3, 8.5); c.lineTo(6.5, 12); c.lineTo(13, 4.5) }
                            else c.arc(8, 8, 5.5, 0, 2 * Math.PI)
                            c.stroke()
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { Layout.fillWidth: true; text: modelData.title; wrapMode: Text.Wrap; font.pixelSize: Look.px(13) }
                        Label {
                            Layout.fillWidth: true; text: modelData.detail; visible: text !== ""
                            wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: setup.room.muted
                        }
                    }
                    Button {
                        visible: modelData.button !== "" && (modelData.action !== "login" || (setup.control && setup.control.canStartAtLogin))
                        text: modelData.button
                        highlighted: modelData.primary
                        // The next thing to press, filled in the Room's blue as in the mockup.
                        palette.button: modelData.primary ? setup.room.accent : setup.room.raised
                        palette.buttonText: modelData.primary ? setup.room.onAccent : setup.room.ink
                        font.weight: modelData.primary ? Font.DemiBold : Font.Normal
                        Layout.preferredWidth: Math.max(implicitWidth, 190)
                        onClicked: setup.actionRequested(modelData.action)
                    }
                }
            }
        }
    }

    // Gizmo voices the next step, as in the Machine Room.
    Rectangle {
        Layout.maximumWidth: 640
        Layout.preferredWidth: said.implicitWidth + 74
        Layout.fillWidth: true
        implicitHeight: Math.max(52, said.implicitHeight + 22)
        radius: 12
        color: setup.room.surface
        border.color: setup.room.line
        visible: setup.answer !== null && setup.answer.gizmo !== ""
        GizmoAvatar {
            id: avatar
            x: 9; y: 9; width: 34; height: 34
            stage: 0; mood: "content"
            // Still: a moving Gizmo would redraw the window nonstop while the Monitor shows.
            animated: false
        }
        Column {
            id: said
            anchors { left: avatar.right; leftMargin: 10; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            spacing: 2
            Label { text: "GIZMO"; color: setup.tones.green; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.8 }
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(13); text: setup.answer ? setup.answer.gizmo : "" }
        }
    }
}
