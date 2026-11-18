import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// Topology: who talks to what, as observed in the last day. Clients, Tokenmeter's proxies, the engines on this
// machine and the connected ones, and the models they hold; each line says how it is known. The service lays the
// map out on a sheet 900 wide (TopologyMap in App/Topology.swift, `GET /topology`); this page stretches it across
// the room there is, the boxes growing a little less than the gaps so the words stay a readable size.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    property var map: null
    // A click on an engine opens its machine's page: "here", or the address the machine was added by.
    signal serverRequested(string machine)

    readonly property var tones: Format.tones(palette.window)
    readonly property bool empty: map === null || map.nodes.length === 0
    function alpha(c, amount) { var q = Qt.color(c); return Qt.rgba(q.r, q.g, q.b, amount) }
    function toneColor(name) {
        return name === "green" ? tones.green : name === "amber" ? tones.amber : name === "red" ? tones.red : tones.grey
    }
    // A line's colour: white for what an agent or engine reported, blue for what Tokenmeter's proxy timed,
    // the same white dashed for what you declared, as the grade dots are everywhere else.
    function gradeColor(grade) { return grade === "timed" ? tones.blue : palette.text }

    Timer {
        interval: 15000; repeat: true; triggeredOnStart: true
        running: page.active
        onTriggered: page.backend.get("/topology", function (answer) {
            if (JSON.stringify(answer) !== JSON.stringify(page.map)) page.map = answer
        })
    }

    readonly property real columnWidth: Math.min(1200, width - 48)
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    ColumnLayout {
        id: column
        x: 24; y: 24
        width: page.columnWidth
        spacing: 6

        Label { text: "Topology"; font.pixelSize: 22; font.weight: Font.Bold }
        Label {
            Layout.fillWidth: true; Layout.maximumWidth: 720; wrapMode: Text.Wrap; opacity: 0.7
            text: "Who sends requests, through what, to which engine and model, as observed in " + (page.map ? page.map.window : "the last 24 hours")
                + ". Each line says how Tokenmeter knows it. Click an engine to open its machine."
        }

        // The legend.
        Flow {
            Layout.fillWidth: true; Layout.topMargin: 8; spacing: 18
            Repeater {
                model: [{ grade: "reported", text: "Measured or reported" }, { grade: "timed", text: "Timed by the proxy" },
                        { grade: "declared", text: "Declared by you" }]
                Row {
                    spacing: 8
                    Canvas {
                        width: 28; height: 14
                        readonly property color ink: page.gradeColor(modelData.grade)
                        onInkChanged: requestPaint()
                        onPaint: {
                            var c = getContext("2d"); c.reset()
                            c.strokeStyle = ink; c.lineWidth = 2
                            if (modelData.grade === "declared") c.setLineDash([2, 2])
                            c.beginPath(); c.moveTo(1, 7); c.lineTo(27, 7); c.stroke()
                        }
                    }
                    Label { text: modelData.text; font.pixelSize: 12; opacity: 0.8 }
                }
            }
        }

        Label {
            visible: page.map !== null && page.empty
            Layout.topMargin: 20
            text: page.map && page.map.empty ? page.map.empty : ""; opacity: 0.6
        }
        Label { visible: page.map === null; Layout.topMargin: 20; text: "Waiting for the Tokenmeter service…"; opacity: 0.6 }

        Item {
            id: sheet
            visible: !page.empty
            Layout.fillWidth: true; Layout.topMargin: 10
            readonly property real across: width / 900
            readonly property real k: Math.max(0.75, Math.min(1.25, across))
            Layout.preferredHeight: page.empty ? 0 : page.map.height * k
            readonly property real box: 44 * k
            function columnX(node) { return node.x * across }
            function find(id) {
                var nodes = page.map ? page.map.nodes : []
                for (var i = 0; i < nodes.length; i++) if (nodes[i].id === id) return nodes[i]
                return null
            }
            onWidthChanged: lines.requestPaint()
            onHeightChanged: lines.requestPaint()

            // The machines' frames and the lines between the boxes.
            Canvas {
                id: lines
                anchors.fill: parent
                Connections { target: page; function onMapChanged() { lines.requestPaint() } }
                onPaint: {
                    var c = getContext("2d")
                    c.reset()
                    if (page.empty) return
                    var m = page.map, k = sheet.k, i
                    for (i = 0; i < m.frames.length; i++) {
                        var frame = m.frames[i]
                        var fx = 405 * sheet.across - 15 * k, fw = 675 * sheet.across + 215 * k - fx
                        var fy = frame.y * k, fh = frame.height * k, r = 12 * k
                        c.beginPath()
                        c.moveTo(fx + r, fy); c.lineTo(fx + fw - r, fy); c.arcTo(fx + fw, fy, fx + fw, fy + r, r)
                        c.lineTo(fx + fw, fy + fh - r); c.arcTo(fx + fw, fy + fh, fx + fw - r, fy + fh, r)
                        c.lineTo(fx + r, fy + fh); c.arcTo(fx, fy + fh, fx, fy + fh - r, r)
                        c.lineTo(fx, fy + r); c.arcTo(fx, fy, fx + r, fy, r)
                        c.closePath()
                        c.strokeStyle = page.alpha(palette.text, 0.18); c.lineWidth = 1
                        c.setLineDash(frame.dashed ? [4, 4] : [])
                        c.stroke()
                    }
                    for (i = 0; i < m.edges.length; i++) {
                        var edge = m.edges[i], a = sheet.find(edge.from), b = sheet.find(edge.to)
                        if (!a || !b) continue
                        var x1 = sheet.columnX(a) + a.width * k, y1 = (a.y + 22) * k
                        var x2 = sheet.columnX(b), y2 = (b.y + 22) * k, bend = (x2 - x1) / 2
                        c.beginPath()
                        c.moveTo(x1, y1)
                        c.bezierCurveTo(x1 + bend, y1, x1 + bend, y2, x2, y2)
                        var faint = a.dim || b.dim
                        c.strokeStyle = page.alpha(page.gradeColor(edge.grade), faint ? 0.35 : edge.label === "loaded" ? 0.45 : 0.85)
                        c.lineWidth = edge.grade === "declared" ? 1.5 : 2
                        c.setLineDash(edge.grade === "declared" ? [3, 3] : [])
                        c.stroke()
                    }
                }
            }

            // How each line to an engine is known, half way along it. A line to the proxy is short and its colour
            // says it; an engine's model needs no words.
            Repeater {
                model: page.empty ? [] : page.map.edges.filter(function (e) { return e.to.indexOf("engine|") === 0 })
                Label {
                    readonly property var a: sheet.find(modelData.from)
                    readonly property var b: sheet.find(modelData.to)
                    visible: a !== null && b !== null
                    x: visible ? (sheet.columnX(a) + a.width * sheet.k + sheet.columnX(b)) / 2 - width / 2 : 0
                    y: visible ? ((a.y + b.y) / 2 + 22) * sheet.k - height / 2 : 0
                    text: modelData.label + (modelData.requests > 0 ? " · " + modelData.requests : "")
                    font.pixelSize: Math.round(10 * sheet.k)
                    color: modelData.grade === "timed" ? page.tones.blue : palette.text
                    opacity: modelData.grade === "timed" ? 1 : 0.7
                    leftPadding: 4; rightPadding: 4
                    background: Rectangle { color: palette.window; radius: 3 }
                }
            }

            // The columns' headings.
            Repeater {
                model: [{ text: "CLIENTS", x: 10 }, { text: "PROXY", x: 225 }, { text: "ENGINES", x: 405 }, { text: "MODELS", x: 675 }]
                Label {
                    x: modelData.x * sheet.across; y: 2
                    text: modelData.text; opacity: 0.5
                    font.pixelSize: Math.round(10 * sheet.k); font.letterSpacing: 1; font.weight: Font.DemiBold
                }
            }
            // Each machine's name, at the top of its frame.
            Repeater {
                model: page.empty ? [] : page.map.frames
                Label {
                    x: 405 * sheet.across; y: (modelData.y + 6) * sheet.k
                    text: modelData.title; opacity: modelData.dashed ? 0.45 : 0.65
                    font.pixelSize: Math.round(11 * sheet.k); font.weight: Font.DemiBold
                }
            }

            // The boxes.
            Repeater {
                model: page.empty ? [] : page.map.nodes
                Rectangle {
                    id: node
                    readonly property bool engine: modelData.kind === "engine"
                    x: sheet.columnX(modelData); y: modelData.y * sheet.k
                    width: modelData.width * sheet.k; height: sheet.box
                    radius: 8
                    opacity: modelData.dim ? 0.55 : 1
                    color: page.alpha(modelData.kind === "proxy" ? page.tones.blue : palette.text, hover.hovered && engine ? 0.1 : 0.05)
                    border.color: modelData.kind === "proxy" ? page.alpha(page.tones.blue, 0.6) : page.alpha(palette.text, 0.16)
                    Rectangle {
                        visible: node.engine
                        x: 10 * sheet.k; anchors.verticalCenter: parent.verticalCenter
                        width: 8; height: 8; radius: 4
                        color: page.toneColor(modelData.tone)
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        x: (node.engine ? 24 : 10) * sheet.k
                        width: parent.width - x - 8
                        spacing: 1
                        Label {
                            width: parent.width; elide: Text.ElideRight
                            text: modelData.title; font.pixelSize: Math.round(12 * sheet.k); font.weight: Font.DemiBold
                        }
                        Label {
                            width: parent.width; elide: Text.ElideRight
                            text: modelData.detail; font.pixelSize: Math.round(10 * sheet.k); opacity: 0.65
                        }
                    }
                    HoverHandler { id: hover; cursorShape: node.engine ? Qt.PointingHandCursor : Qt.ArrowCursor }
                    TapHandler {
                        enabled: node.engine
                        onTapped: page.serverRequested(modelData.id.split("|")[1])
                    }
                    ToolTip.visible: hover.hovered && (titleMetrics.width > width - 30)
                    ToolTip.text: modelData.title + "\n" + modelData.detail
                    TextMetrics { id: titleMetrics; text: modelData.title; font.pixelSize: Math.round(12 * sheet.k) }
                }
            }
        }

        Label {
            Layout.fillWidth: true; Layout.topMargin: 14; wrapMode: Text.Wrap
            visible: !page.empty
            text: "No line means nothing was observed. Nothing is drawn only because two things share a machine."
            font.pixelSize: 12; opacity: 0.55
        }
    }
}
