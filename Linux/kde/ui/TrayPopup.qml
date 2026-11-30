import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// What the tray widget shows when opened: the speed now, GPU and memory, a row per model (with an API address
// to copy), Gizmo's line and missions, and today's tokens. With connected machines (the mesh) everything is
// added up across them: the speed, a row per machine instead of the two meters, the models of every machine
// (the same model on several machines as one row), and today's tokens.
Item {
    id: popup
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    readonly property bool wide: backend.meshMachines.length > 0
    // Asks for the app's window, on the page named ("" for the Monitor).
    signal openRequested(string page)
    // The widget's own version (the Plasma widget sets it), and its ask to restart Plasma, which loads a widget
    // only when it starts: after an update the old one keeps running until then.
    property string widgetVersion: ""
    signal restartPlasmaRequested()
    readonly property string serviceVersion: backend.snapshot && backend.snapshot.version ? backend.snapshot.version : ""
    readonly property bool behind: widgetVersion !== "" && serviceVersion !== "" && Format.versionBefore(widgetVersion, serviceVersion)

    // Gizmo's latest line and today's missions, read while the popup shows; null when the service doesn't say.
    property var gizmo: null
    function loadGizmo() { backend.get("/gizmo", function (answer) { popup.gizmo = answer }) }
    Timer { interval: 30000; running: popup.visible && backend.connected; repeat: true; triggeredOnStart: true; onTriggered: popup.loadGizmo() }
    // "http://127.0.0.1:8080/v1": where clients send a server their requests.
    function apiURL(server, host) {
        host = host || server.host || "127.0.0.1"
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
            Gauge { implicitWidth: 30; implicitHeight: 30; ink: palette.text; level: backend.meshLevel; active: backend.meshOnline.length > 0 }
            ColumnLayout {
                spacing: 0
                Layout.fillWidth: true
                Label { text: "Tokenmeter"; font.bold: true }
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: !backend.connected ? "Service not running"
                        : backend.meshOnline.length + " of " + backend.meshServers.length + (backend.meshServers.length === 1 ? " server online" : " servers online")
                          + (popup.wide ? " on " + (backend.meshMachines.length + 1) + " machines" : "")
                }
            }
            Row {
                spacing: 4
                Label { id: speed; text: backend.meshThroughput.toFixed(1); font.pixelSize: Look.px(24); font.weight: Font.DemiBold; font.family: "monospace" }
                Label { text: "tok/s"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); anchors.baseline: speed.baseline }
            }
        }

        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; visible: !backend.connected; opacity: 0.8
            text: "Start the service with `systemctl --user start tokenmeter`, or run `tokenmeter serve` in a terminal."
        }

        // An old widget still running after an update: it doesn't know what came since.
        Label {
            Layout.fillWidth: true
            visible: backend.connected && popup.behind
            text: "This widget is " + popup.widgetVersion + " and the service " + popup.serviceVersion
                  + ". <a href=\"restart\">Restart Plasma</a> to load the new widget (or log out and back in)."
            textFormat: Text.StyledText; wrapMode: Text.Wrap; font.pixelSize: Look.px(11)
            color: popup.tones.amber; linkColor: palette.highlight
            onLinkActivated: popup.restartPlasmaRequested()
            HoverHandler { cursorShape: Qt.PointingHandCursor }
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
            // Across machines, one line for all of them together, sampled since the widget started.
            series: popup.wide ? [{ name: "", color: palette.highlight,
                                    points: backend.meshSamples.map(function (p) { return { t: p.t, v: p.v } }) }]
                : backend.seenIds.map(function (id) {
                return { name: "", color: Format.serverColor(id, backend.seenIds, palette.window),
                         points: backend.history.filter(function (s) { return id in s.throughput }).map(function (s) { return { t: s.time, v: s.throughput[id] } }) }
            })
        }

        RowLayout {
            Layout.fillWidth: true
            visible: backend.connected && !popup.wide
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

        // A row per machine, this one first: its GPU, its free memory and its speed.
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            visible: backend.connected && popup.wide
            Repeater {
                model: popup.wide ? [{ name: backend.machineName, here: true, system: backend.system, speed: backend.totalThroughput }]
                    .concat(backend.meshMachines.map(function (m) {
                        var speed = 0
                        for (var i = 0; i < (m.report.servers || []).length; i++) speed += m.report.servers[i].generationTPS || 0
                        return { name: m.name, here: false, system: m.report.system || {}, speed: speed }
                    })) : []
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight
                        text: modelData.name + (modelData.here ? "  (this one)" : "")
                    }
                    Label {
                        font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
                        readonly property var sys: modelData.system
                        text: [Format.has(sys.gpuPercent) ? "GPU " + sys.gpuPercent.toFixed(0) + "%" : "",
                               sys.memoryTotalGB ? (sys.memoryAvailableGB || 0).toFixed(0) + " GB free" : ""].filter(function (t) { return t !== "" }).join("  ·  ")
                    }
                    Label {
                        Layout.minimumWidth: 70; horizontalAlignment: Text.AlignRight
                        font.family: "monospace"; font.pixelSize: Look.px(12)
                        text: modelData.speed.toFixed(1) + " tok/s"
                        opacity: modelData.speed > 0 ? 1 : 0.6
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: backend.meshServers.length > 0
            Repeater {
                model: backend.meshModels
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    // The first server is the one to copy: online ones come first.
                    readonly property var first: modelData.servers[0]
                    readonly property var lead: first.server
                    readonly property string url: popup.apiURL(lead, first.address)
                    // "studio, mini": the machines the model runs on, when it isn't only this one.
                    readonly property var places: {
                        var names = []
                        for (var i = 0; i < modelData.servers.length; i++) {
                            var e = modelData.servers[i]
                            if (e.machine !== "" && names.indexOf(e.machineName) < 0) names.push(e.machineName)
                        }
                        if (names.length > 0 && modelData.servers.some(function (e) { return e.machine === "" })) names.unshift(backend.machineName)
                        return names
                    }
                    Rectangle { width: 8; height: 8; radius: 4; color: Format.statusColor(lead.status, palette.window) }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { Layout.fillWidth: true; text: modelData.model || "No model"; elide: Text.ElideMiddle }
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
                            text: (modelData.servers.length === 1 ? lead.engine + " :" + lead.port : modelData.servers.length + " servers")
                                  + (places.length > 0 ? "  ·  " + places.join(", ") : "")
                                  + (modelData.active ? "  ·  " + modelData.active + (modelData.active === 1 ? " request" : " requests") : "")
                                  + (modelData.written !== null ? "  ·  " + Format.compactTokens(modelData.written) + " written" : "")
                        }
                    }
                    Label {
                        font.family: "monospace"; font.pixelSize: Look.px(12)
                        text: modelData.online === 0 ? Format.statusLabel(lead.status)
                            : modelData.servers.some(function (e) { return Format.has(e.server.generationTPS) }) ? modelData.throughput.toFixed(1) + " tok/s" : "Online"
                        opacity: modelData.online > 0 ? 1 : 0.6
                    }
                    ToolButton {
                        text: "Copy"; font.pixelSize: Look.px(10)
                        enabled: lead.status === "online"
                        onClicked: { clipboard.text = url; clipboard.selectAll(); clipboard.copy() }
                        ToolTip.visible: hovered; ToolTip.delay: 500
                        ToolTip.text: "Copy " + url + (modelData.servers.length > 1 ? "\nAlso on " + modelData.servers.slice(1).map(function (e) {
                            return e.machineName + " " + popup.apiURL(e.server, e.address) }).join(", ") : "")
                    }
                }
            }
        }

        Label {
            visible: backend.connected && backend.meshServers.length === 0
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
                text: "Today: " + Format.compactTokens(backend.meshToday.tokens) + " tokens in " + backend.meshToday.requests + " requests"

            }
            Button { text: "Open Tokenmeter"; onClicked: popup.openRequested("") }
        }
    }
}
