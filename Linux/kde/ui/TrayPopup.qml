import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// What the tray widget shows when opened: the speed now, GPU and memory, a row per server (with its API
// address to copy), Gizmo's line and missions, and today's tokens.
Item {
    id: popup
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    // Asks for the app's window, on the page named ("" for the Monitor).
    signal openRequested(string page)

    // Gizmo's latest line and today's missions, read while the popup shows; null when the service doesn't say.
    property var gizmo: null
    function loadGizmo() { backend.get("/gizmo", function (answer) { popup.gizmo = answer }) }
    Timer { interval: 30000; running: popup.visible && backend.connected; repeat: true; triggeredOnStart: true; onTriggered: popup.loadGizmo() }
    // "http://127.0.0.1:8080/v1": where clients send a server their requests.
    function apiURL(server) {
        var host = server.host || "127.0.0.1"
        return "http://" + (host.indexOf(":") >= 0 && host.charAt(0) !== "[" ? "[" + host + "]" : host) + ":" + server.port + "/v1"
    }
    // Copies text: QML has no clipboard of its own, but a text field does.
    TextEdit { id: clipboard; visible: false }
    implicitWidth: 380
    implicitHeight: content.implicitHeight + 28

    ColumnLayout {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            Gauge { implicitWidth: 30; implicitHeight: 30; ink: palette.text; level: backend.level; active: backend.online.length > 0 }
            ColumnLayout {
                spacing: 0
                Layout.fillWidth: true
                Label { text: "Tokenmeter"; font.bold: true }
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: !backend.connected ? "Service not running"
                        : backend.online.length + " of " + backend.servers.length + (backend.servers.length === 1 ? " server online" : " servers online")
                }
            }
            Row {
                spacing: 4
                Label { id: speed; text: backend.totalThroughput.toFixed(1); font.pixelSize: Look.px(24); font.weight: Font.DemiBold; font.family: "monospace" }
                Label { text: "tok/s"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); anchors.baseline: speed.baseline }
            }
        }

        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; visible: !backend.connected; opacity: 0.8
            text: "Start the service with `systemctl --user start tokenmeter`, or run `tokenmeter serve` in a terminal."
        }

        // What Insights noticed, in one line; a click opens it in the app.
        Label {
            Layout.fillWidth: true
            visible: backend.connected && !!(backend.insights || {}).headline
            text: "<a href=\"insights\">" + ((backend.insights || {}).headline || "") + "</a>"
            textFormat: Text.StyledText; wrapMode: Text.Wrap; font.pixelSize: Look.px(11)
            linkColor: popup.tones.amber
            onLinkActivated: popup.openRequested("insights")
        }

        LineChart {
            Layout.fillWidth: true
            implicitHeight: 54
            visible: backend.connected
            axes: false
            series: backend.seenIds.map(function (id) {
                return { name: "", color: Format.serverColor(id, backend.seenIds, palette.window),
                         points: backend.history.filter(function (s) { return id in s.throughput }).map(function (s) { return { t: s.time, v: s.throughput[id] } }) }
            })
        }

        RowLayout {
            Layout.fillWidth: true
            visible: backend.connected
            spacing: 16
            Meter {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                title: "GPU"; fraction: (backend.system.gpuPercent || 0) / 100; tint: popup.tones.violet
                value: (Format.has(backend.system.gpuPercent) ? backend.system.gpuPercent.toFixed(0) + "%" : "—")
                       + (Format.has(backend.system.gpuMemoryGB) ? " · " + backend.system.gpuMemoryGB.toFixed(1) + " GB" : "")
            }
            Meter {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                property real total: backend.system.memoryTotalGB || 0
                property real free: backend.system.memoryAvailableGB || 0
                title: "Memory"; fraction: total > 0 ? (total - free) / total : 0
                tint: backend.system.memoryPressure >= 4 ? popup.tones.red : backend.system.memoryPressure >= 2 ? popup.tones.amber : popup.tones.pink
                value: free.toFixed(0) + " GB free"
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: backend.servers.length > 0
            Repeater {
                model: backend.servers
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle { width: 8; height: 8; radius: 4; color: Format.statusColor(modelData.status, palette.window) }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { Layout.fillWidth: true; text: modelData.model || "No model"; elide: Text.ElideMiddle }
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
                            text: modelData.engine + " :" + modelData.port
                                  + (modelData.activeRequests ? "  ·  " + modelData.activeRequests + (modelData.activeRequests === 1 ? " request" : " requests") : "")
                                  + (Format.has(modelData.tokensGenerated) ? "  ·  " + Format.compactTokens(modelData.tokensGenerated) + " written" : "")
                        }
                    }
                    Label {
                        font.family: "monospace"; font.pixelSize: Look.px(12)
                        text: modelData.status !== "online" ? Format.statusLabel(modelData.status)
                            : Format.has(modelData.generationTPS) ? modelData.generationTPS.toFixed(1) + " tok/s" : "Online"
                        opacity: modelData.status === "online" ? 1 : 0.6
                    }
                    ToolButton {
                        text: "Copy"; font.pixelSize: Look.px(10)
                        enabled: modelData.status === "online"
                        onClicked: { clipboard.text = popup.apiURL(modelData); clipboard.selectAll(); clipboard.copy() }
                        ToolTip.visible: hovered; ToolTip.delay: 500; ToolTip.text: "Copy " + popup.apiURL(modelData)
                    }
                }
            }
        }

        Label {
            visible: backend.connected && backend.servers.length === 0
            Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
            text: "No server running. llama.cpp, Ollama, vLLM, LM Studio and Lemonade show here when they start."
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12); visible: gizmoLines.visible }
        ColumnLayout {
            id: gizmoLines
            Layout.fillWidth: true
            spacing: 3
            visible: popup.gizmo !== null && backend.connected
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                visible: popup.gizmo !== null && !!popup.gizmo.speech
                text: popup.gizmo && popup.gizmo.speech ? "Gizmo: “" + popup.gizmo.speech + "”" : ""
            }
            Repeater {
                model: popup.gizmo && popup.gizmo.board ? popup.gizmo.board.missions : []
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    text: modelData.done ? "✓ " + modelData.title : modelData.title + ": " + Math.floor((modelData.fraction || 0) * 100) + "%"
                }
            }
            Label {
                text: "<a href='gizmo'>Open Gizmo</a>"; font.pixelSize: Look.px(11); linkColor: palette.highlight
                onLinkActivated: popup.openRequested("gizmo")
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12) }

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                text: "Today: " + Format.compactTokens(backend.todayTokens) + " tokens in " + (backend.today.requests || 0) + " requests"
            }
            Button { text: "Open Tokenmeter"; onClicked: popup.openRequested("") }
        }
    }
}
