import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// What the window shows in place of its pages while the tokenmeter service isn't running: every page shows what the
// service reports, so without it they are empty. It says so, offers to start it (with Start It When I Log In), and
// shows the end of its log, which says why it stopped.
//
// Starting needs the compiled window (Linux/flatpak/window, which install.sh builds when it can, and which the
// Flatpak always has): it hands this `control`, its ServiceControl (service.cpp). Opened with Qt's `qml` tool,
// there is no control, and the screen gives the commands to copy instead.
Rectangle {
    id: stopped
    property var backend
    // The window's ServiceControl, or null.
    property var control: null

    // Starting: from the click until the service answers, or until it is clear it won't.
    property bool starting: false
    // It was started but hasn't answered within a while: the log says why.
    property bool stalled: false
    property string problem: ""
    property var log: []
    property bool showLog: false
    property string holder: ""

    readonly property var tones: Format.tones(palette.window)
    readonly property string lastLine: {
        for (var i = log.length - 1; i >= 0; i--) {
            var text = log[i].slice(10)
            if (text.trim() !== "" && text.indexOf("--- Started from the Tokenmeter window") !== 0) return text
        }
        return ""
    }
    readonly property string lastTime: {
        for (var i = log.length - 1; i >= 0; i--) if (log[i].slice(10).trim() !== "") return log[i].slice(0, 5).trim()
        return ""
    }
    // "Port 7733 can't be opened: …" is the service's own words when another program holds its port (it names
    // the program itself since 0.6.22, and this asks again for one it couldn't see).
    readonly property int busyPort: {
        var match = /Port (\d+) can't be opened/.exec(log.join("\n"))
        return match ? parseInt(match[1]) : 0
    }

    color: palette.window

    function readLog() {
        if (!control) return
        log = control.recentLog(showLog ? 40 : 6)
        holder = busyPort > 0 ? control.portHolder(busyPort) : ""
    }
    function copy(text) { clipboard.text = text; clipboard.selectAll(); clipboard.copy() }
    function start() {
        if (!control || control.busy) return
        problem = ""
        stalled = false
        starting = true
        control.start(atLogin.checked)
        patience.restart()
    }

    onVisibleChanged: if (visible) { starting = false; stalled = false; problem = ""; if (control) control.reload(); readLog() }
    Component.onCompleted: if (visible) readLog()

    Connections {
        target: stopped.control
        ignoreUnknownSignals: true
        function onFinished(error) {
            if (error === "") return
            stopped.starting = false
            stopped.problem = error
            stopped.readLog()
        }
    }
    // A service starts in a second or two; one that hasn't answered after twelve has most likely stopped again.
    Timer {
        id: patience
        interval: 12000
        onTriggered: { stopped.starting = false; stopped.stalled = true; stopped.readLog() }
    }

    TextEdit { id: clipboard; visible: false }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width - 56, 560)
        height: content.implicitHeight + 56
        radius: 12
        color: Format.room.surface
        border.color: Format.room.line

        ColumnLayout {
            id: content
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: 28
            spacing: 12

            // Gizmo, worried: with the service stopped he has nothing to watch.
            GizmoAvatar {
                objectName: "gizmoStopped"
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 72; Layout.preferredHeight: 88
                stage: 1; mood: "concerned"; animated: false
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: "The Tokenmeter service isn't running"
                font.pixelSize: Look.px(20); font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: Format.room.muted
                text: "It watches your servers in the background and keeps the history, so this window has nothing to show without it."
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: stopped.tones.amber
                font.italic: true
                text: "Gizmo: I can't see a thing while the service is stopped."
            }

            // Started from here: the compiled window.
            Button {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 6
                visible: stopped.control !== null && stopped.control.method !== ""
                enabled: !stopped.starting
                highlighted: true
                text: stopped.starting ? "Starting…" : stopped.stalled || stopped.problem !== "" ? "Try Again" : "Start the Service"
                onClicked: stopped.start()
            }
            CheckBox {
                id: atLogin
                Layout.alignment: Qt.AlignHCenter
                visible: stopped.control !== null && stopped.control.canStartAtLogin
                text: "Start it when I log in"
                checked: stopped.control ? (stopped.control.startsAtLogin || stopped.control.method !== "direct") : false
            }
            Waiting { Layout.alignment: Qt.AlignHCenter; visible: stopped.starting; ink: Format.room.muted }
            Label {
                Layout.fillWidth: true
                visible: stopped.problem !== "" || stopped.stalled
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: stopped.tones.amber
                text: stopped.problem !== "" ? stopped.problem
                    : "It was started, but it isn't answering. The end of its log, below, says why."
            }
            // No service to start (the window opened from a checkout, say), or no compiled window to start it.
            Label {
                Layout.fillWidth: true
                visible: stopped.control === null || stopped.control.method === ""
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: Format.room.muted
                text: stopped.control === null
                    ? "Start it from a terminal with one of these. (The window Linux/install.sh compiles, when CMake and Qt's development files are there, has a Start button here.)"
                    : "No tokenmeter service was found on this computer. Install Tokenmeter again with Linux/install.sh, which puts it in ~/.local/bin."
            }
            Repeater {
                model: stopped.control === null ? ["systemctl --user start tokenmeter", "tokenmeter serve"] : []
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: command.implicitHeight + 16
                        radius: 6; color: Format.room.field; border.color: Format.room.line
                        Label { id: command; anchors.verticalCenter: parent.verticalCenter; x: 10; text: modelData; font.family: "monospace" }
                    }
                    Button { text: "Copy"; onClicked: stopped.copy(modelData) }
                }
            }

            // Why it stopped: the end of its log.
            Rectangle { Layout.fillWidth: true; Layout.topMargin: 8; height: 1; color: Format.room.line; visible: why.visible }
            ColumnLayout {
                id: why
                Layout.fillWidth: true
                visible: stopped.control !== null && stopped.control.method !== ""
                spacing: 8
                Label {
                    Layout.fillWidth: true
                    font.pixelSize: Look.px(11); color: Format.room.muted
                    text: stopped.lastLine === "" ? "ITS LOG"
                        : "WHY IT STOPPED · the last line of its log" + (stopped.lastTime ? ", " + stopped.lastTime : "")
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Math.min(logText.implicitHeight, stopped.showLog ? 260 : 120) + 20
                    radius: 6; color: Format.room.field; border.color: Format.room.line
                    Flickable {
                        anchors.fill: parent; anchors.margins: 10
                        clip: true
                        contentHeight: logText.implicitHeight
                        contentY: Math.max(0, contentHeight - height)
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar { policy: stopped.showLog ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
                        Label {
                            id: logText
                            width: parent.width
                            wrapMode: Text.WrapAnywhere
                            font.family: "monospace"; font.pixelSize: Look.px(12)
                            color: stopped.lastLine === "" ? Format.room.muted : Format.room.ink
                            text: stopped.lastLine === ""
                                ? "Nothing in it yet: it hasn't run since " + (stopped.control && stopped.control.method === "direct" ? "it was installed." : "you logged in.")
                                : (stopped.showLog ? stopped.log.map(function (line) { return line.slice(0, 8).trim() ? line : line.slice(10) }).join("\n")
                                                   : stopped.lastLine)
                                  + (stopped.holder !== "" ? "\nPort " + stopped.busyPort + " is held by " + stopped.holder + "." : "")
                        }
                    }
                }
                RowLayout {
                    spacing: 8
                    Button {
                        text: stopped.showLog ? "Show Less" : "Show the Log"
                        enabled: stopped.lastLine !== ""
                        onClicked: { stopped.showLog = !stopped.showLog; stopped.readLog() }
                    }
                    Button {
                        text: "Copy the Start Command"
                        onClicked: stopped.copy(stopped.control.startCommand)
                    }
                }
            }
        }
    }
}
