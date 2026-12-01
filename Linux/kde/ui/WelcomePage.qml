import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Welcome: the page a new install opens on. What Tokenmeter is for (a service on every machine that runs models or
// agents, a mesh of them, and this window showing them all), then the five things that make it useful, each
// ticking itself off once it is true, with a button to where it is done and Gizmo's line under them (see
// App/SetupChecklist.swift and `GET /setup`). Close puts it away until Settings brings it back; its row also
// leaves the sidebar once all five are done. It took over the Getting set up card of the Monitor.
Flickable {
    id: page
    property Backend backend
    // Whether this page is the one showing: it is read again every few seconds only then.
    property bool active: false
    // The window's way to start the service at login and whether it does (null where the window can't).
    property var control: null
    // A button was pressed: its action, as in the command palette ("connect-agent", "settings:alerts"…).
    signal actionRequested(string action)
    // Welcome was closed, or left for the Monitor.
    signal closed()

    readonly property var tones: Format.tones(palette.window)
    readonly property var room: Format.room
    property var answer: null
    readonly property var steps: answer ? answer.steps : []
    // Gizmo's tour (SetupTourCard.qml), from `GET /setup/map`. Skipped or finished, it stays away until Replay the
    // Tour on the Setup page asks for it again (`tourAsked`, bumped by the window).
    property var map: null
    property int tourAsked: 0
    readonly property var tourKept: backend && backend.mock === "" ? backend.keptSettings("Welcome", "tour") : null
    readonly property bool touring: map !== null && !!map.tour && (!tourKept || tourKept.tour === "")
    onTourAskedChanged: { if (tourKept) tourKept.tour = ""; tourCard.step = 0; loadMap() }
    function loadMap() { backend.get("/setup/map", function (got) { if (got) page.map = got }) }

    // The window knows from systemd itself whether the service starts at login; the service reads the files.
    function query() { return control && control.method !== "" ? "?login=" + (control.startsAtLogin ? 1 : 0) : "" }
    function load() { backend.get("/setup" + query(), function (got) { page.answer = got }); loadMap() }
    function show(on, done) {
        backend.send("POST", "/setup" + query(), { shown: on }, function (error, got) {
            if (got) page.answer = got
            if (done) done()
        })
    }
    Connections { target: page.backend; function onConnectedChanged() { if (page.backend.connected) page.load() } }
    Connections { target: page.control; ignoreUnknownSignals: true; function onChanged() { page.load() } }
    Timer { interval: 5000; repeat: true; triggeredOnStart: true; running: page.active && page.backend.running; onTriggered: page.load() }
    Component.onCompleted: load()

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(touring ? 1180 : 820, width - 48)

    // One of the three things said at the top: a number in a ring, a title and a line under it.
    component Idea: Item {
        id: idea
        property string number
        property string title
        property string line
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        implicitHeight: ideaTitle.height + 6 + ideaLine.height
        Rectangle {
            id: ring
            width: 20; height: 20; radius: 10
            color: "transparent"; border.color: page.room.accent; border.width: 1.4
            Label { anchors.centerIn: parent; text: idea.number; color: page.room.accent; font.pixelSize: Look.px(11); font.weight: Font.DemiBold }
        }
        Label {
            id: ideaTitle
            x: 28; width: idea.width - 28
            height: Math.max(20, implicitHeight); verticalAlignment: Text.AlignVCenter
            text: idea.title; font.weight: Font.DemiBold; font.pixelSize: Look.px(13); wrapMode: Text.Wrap
        }
        Label {
            id: ideaLine
            x: 28; y: ideaTitle.height + 6; width: idea.width - 28
            text: idea.line; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: page.room.muted
        }
    }

    ColumnLayout {
        id: column
        x: (page.width - page.columnWidth) / 2
        y: 24
        width: page.columnWidth
        spacing: 16

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6
            Label { text: "Welcome to Tokenmeter"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: page.answer ? page.answer.headline : ""
                font.pixelSize: Look.px(15); color: page.room.accent
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: page.answer ? page.answer.intro : ""
                font.pixelSize: Look.px(13); color: page.room.soft; lineHeight: 1.25
            }
        }

        SetupTourCard {
            id: tourCard
            objectName: "welcomeTour"
            Layout.fillWidth: true
            visible: page.touring
            tour: page.map ? page.map.tour : null
            onActionRequested: function (action) { page.actionRequested(action) }
            onSkipped: if (page.tourKept) page.tourKept.tour = "skipped"
            onFinished: {
                if (page.tourKept) page.tourKept.tour = "done"
                page.actionRequested("page:setup")
            }
        }

        Card {
            Layout.fillWidth: true
            padding: 18
            RowLayout {
                width: parent.width
                spacing: 22
                Idea { number: "1"; title: "A service on each machine"; line: "On every inference server and wherever coding agents run. It needs no window and no desktop." }
                Idea { number: "2"; title: "The machines form a mesh"; line: "They find each other on the same network, or you add one by its address. You allow a new one once." }
                Idea { number: "3"; title: "One window shows them all"; line: "Open it on any machine of the mesh: every server, every machine and who is calling them." }
            }
        }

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
                        text: "Getting set up" + (page.answer ? "  ·  " + page.answer.done + " of " + page.answer.total : "")
                        font.bold: true; font.pixelSize: Look.px(14)
                    }
                    Item { Layout.fillWidth: true }
                }
                // How far along: a thin bar in the Room's blue.
                Rectangle {
                    width: parent.width; height: 4; radius: 2
                    color: Qt.rgba(1, 1, 1, 0.07)
                    Rectangle {
                        width: page.answer && page.answer.total > 0 ? parent.width * page.answer.done / page.answer.total : 0
                        height: parent.height; radius: 2; color: page.room.accent
                    }
                }
                Repeater {
                    model: page.steps
                    Column {
                        width: parent.width
                        spacing: 8
                        // The part of Welcome the step stands under, said once above its first step.
                        Label {
                            visible: index === 0 || page.steps[index - 1].section !== modelData.section
                            topPadding: index === 0 ? 2 : 8
                            text: modelData.section.toUpperCase()
                            color: page.room.muted; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.8
                        }
                        RowLayout {
                            width: parent.width
                            spacing: 12
                            // A tick once done, an amber ring for the step to do next, a grey ring for the rest.
                            Canvas {
                                Layout.preferredWidth: 16; Layout.preferredHeight: 16
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 2
                                readonly property bool done: modelData.done
                                readonly property color ink: done ? page.tones.green : modelData.primary ? page.tones.amber : page.room.faint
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
                                    wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: page.room.muted
                                }
                            }
                            Button {
                                visible: modelData.button !== "" && (modelData.action !== "login" || (page.control && page.control.canStartAtLogin))
                                text: modelData.button
                                highlighted: modelData.primary
                                // The next thing to press, filled in the Room's blue.
                                palette.button: modelData.primary ? page.room.accent : page.room.raised
                                palette.buttonText: modelData.primary ? page.room.onAccent : page.room.ink
                                font.weight: modelData.primary ? Font.DemiBold : Font.Normal
                                Layout.preferredWidth: Math.max(implicitWidth, 190)
                                Layout.alignment: Qt.AlignTop
                                onClicked: page.actionRequested(modelData.action)
                            }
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
            color: page.room.surface
            border.color: page.room.line
            visible: page.answer !== null && page.answer.gizmo !== ""
            GizmoAvatar {
                id: avatar
                x: 9; y: 9; width: 34; height: 34
                stage: 0; mood: "content"
                // Still: a moving Gizmo would redraw the window nonstop while the page shows.
                animated: false
            }
            Column {
                id: said
                anchors { left: avatar.right; leftMargin: 10; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                spacing: 2
                Label { text: "GIZMO"; color: page.tones.green; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.8 }
                Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(13); text: page.answer ? page.answer.gizmo : "" }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Button {
                text: "Go to the Monitor"
                highlighted: page.answer !== null && page.answer.complete
                palette.button: highlighted ? page.room.accent : page.room.raised
                palette.buttonText: highlighted ? page.room.onAccent : page.room.ink
                onClicked: page.closed()
            }
            Button {
                visible: page.answer !== null && page.answer.shown
                text: "Close Welcome"
                onClicked: page.show(false, function () { page.closed() })
                ToolTip.visible: hovered
                ToolTip.delay: 400
                ToolTip.text: "Takes Welcome out of the sidebar. It comes back under Settings, General."
            }
            Item { Layout.fillWidth: true }
            Label {
                visible: page.answer !== null && !page.answer.shown
                text: page.answer && page.answer.complete ? "All five are done, so Welcome has left the sidebar." : "Welcome is closed. Settings, General brings it back."
                font.pixelSize: Look.px(11); color: page.room.muted
            }
        }

        // A demo that needs no hardware: one of Gizmo's incident drills (App/Drills.swift), the same list as on
        // Gizmo's page.
        Card {
            objectName: "welcomeDrills"
            Layout.fillWidth: true
            visible: page.backend !== null && page.backend.drills.length > 0
            Component.onCompleted: if (page.backend) page.backend.loadDrills()
            Column {
                width: parent.width; spacing: 10
                Label { text: "Try an Incident Drill"; font.bold: true; color: page.room.ink }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: page.room.soft
                    text: "No hardware needed: Gizmo replays a slow agent task on made-up machines and asks where the time went. Nothing of a drill touches your own figures."
                }
                Repeater {
                    model: page.backend ? page.backend.drills : []
                    RowLayout {
                        width: parent.width; spacing: 10
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; color: page.room.ink
                            text: "Drill " + modelData.number + ": " + modelData.title
                        }
                        Button { text: "Start"; onClicked: page.actionRequested("drill:" + modelData.id) }
                    }
                }
            }
        }
    }
}
