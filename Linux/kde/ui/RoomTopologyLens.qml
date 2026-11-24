import QtQuick
import QtQuick.Controls
import "CampusPainter.js" as Painter
import "Look"

// The Machine Room's Topology lens: who talks to what, as observed in the last day. Clients, Tokenmeter's proxies,
// the engines on this machine and the connected ones, and the models they hold; each line says how it is known.
// The service lays the map out on a sheet 900 wide (TopologyMap in App/Topology.swift, `GET /topology`); this
// stretches it across the room there is, the boxes growing a little less than the gaps so the words stay readable.
Rectangle {
    id: lens
    property Backend backend
    // Asks the service for the map while the lens is showing.
    property bool active: false
    property var map: null
    // A click on an engine opens its machine's page: "here", or the address the machine was added by.
    signal serverRequested(string machine)

    readonly property var colors: Painter.C
    readonly property bool empty: map === null || map.nodes.length === 0
    function alpha(c, amount) { var q = Qt.color(c); return Qt.rgba(q.r, q.g, q.b, amount) }
    function toneColor(name) { return Painter.tone(name) }
    // A line's colour: ink for what an agent or engine reported, blue for what Tokenmeter's proxy timed, the same
    // ink dashed for what you declared, as the grade dots are everywhere else.
    function gradeColor(grade) { return grade === "timed" ? colors.blue : colors.ink }

    Timer {
        interval: 15000; repeat: true; triggeredOnStart: true
        running: lens.active && lens.backend !== null
        onTriggered: lens.backend.get("/topology", function (answer) {
            if (JSON.stringify(answer) !== JSON.stringify(lens.map)) lens.map = answer
        })
    }

    implicitHeight: body.height + 32
    radius: 14
    color: colors.surface
    border.color: alpha(colors.ink, 0.08)

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        spacing: 0
        Label { text: "Topology"; color: lens.colors.ink; font.pixelSize: Look.px(16); font.weight: Font.Bold; bottomPadding: 6 }
        Label {
            width: Math.min(parent.width, 680); wrapMode: Text.Wrap; bottomPadding: 12
            color: lens.colors.muted; font.pixelSize: Look.px(13)
            text: "Who sends requests, through what, to which engine and model, as observed in " + (lens.map ? lens.map.window : "the last 24 hours")
                + ". Each line says how Tokenmeter knows it. Click an engine to open its machine."
        }
        // The legend.
        Row {
            spacing: 18; bottomPadding: 12
            Repeater {
                model: [{ grade: "reported", text: "Measured or reported" }, { grade: "timed", text: "Timed by the Engine Proxy" },
                        { grade: "declared", text: "Declared by you" }]
                Row {
                    spacing: 8
                    Canvas {
                        width: 28; height: 14
                        anchors.verticalCenter: parent.verticalCenter
                        onPaint: {
                            var c = getContext("2d"); c.reset()
                            c.strokeStyle = lens.gradeColor(modelData.grade); c.lineWidth = 2
                            if (modelData.grade === "declared") c.setLineDash([2, 2])
                            c.beginPath(); c.moveTo(1, 7); c.lineTo(27, 7); c.stroke()
                        }
                    }
                    Label { text: modelData.text; color: lens.colors.muted; font.pixelSize: Look.px(12) }
                }
            }
        }
        Label {
            visible: lens.map !== null && lens.empty
            text: lens.map && lens.map.empty ? lens.map.empty : ""; color: lens.colors.muted; font.pixelSize: Look.px(12)
        }
        Label { visible: lens.map === null; text: "Waiting for the Tokenmeter service…"; color: lens.colors.muted; font.pixelSize: Look.px(12) }

        Item {
            id: sheet
            visible: !lens.empty
            width: parent.width
            readonly property real across: width / 900
            readonly property real k: Math.max(0.75, Math.min(1.25, across))
            height: lens.empty ? 0 : lens.map.height * k
            readonly property real box: 44 * k
            function columnX(node) { return node.x * across }
            function find(id) {
                var nodes = lens.map ? lens.map.nodes : []
                for (var i = 0; i < nodes.length; i++) if (nodes[i].id === id) return nodes[i]
                return null
            }
            onWidthChanged: lines.requestPaint()
            onHeightChanged: lines.requestPaint()

            // The machines' frames and the lines between the boxes.
            Canvas {
                id: lines
                anchors.fill: parent
                Connections { target: lens; function onMapChanged() { lines.requestPaint() } }
                onPaint: {
                    var c = getContext("2d")
                    c.reset()
                    if (lens.empty) return
                    var m = lens.map, k = sheet.k, i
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
                        c.strokeStyle = lens.alpha(lens.colors.ink, 0.18); c.lineWidth = 1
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
                        c.strokeStyle = lens.alpha(lens.gradeColor(edge.grade), faint ? 0.35 : edge.label === "loaded" ? 0.45 : 0.85)
                        c.lineWidth = edge.grade === "declared" ? 1.5 : 2
                        c.setLineDash(edge.grade === "declared" ? [3, 3] : [])
                        c.stroke()
                    }
                }
            }

            // How each line to an engine is known, half way along it. A line to the proxy is short and its colour
            // says it; an engine's model needs no words.
            Repeater {
                model: lens.empty ? [] : lens.map.edges.filter(function (e) { return e.to.indexOf("engine|") === 0 })
                Label {
                    readonly property var a: sheet.find(modelData.from)
                    readonly property var b: sheet.find(modelData.to)
                    visible: a !== null && b !== null
                    x: visible ? (sheet.columnX(a) + a.width * sheet.k + sheet.columnX(b)) / 2 - width / 2 : 0
                    y: visible ? ((a.y + b.y) / 2 + 22) * sheet.k - height / 2 : 0
                    text: modelData.label + (modelData.requests > 0 ? " · " + modelData.requests : "")
                    font.pixelSize: Math.round(10 * sheet.k)
                    color: modelData.grade === "timed" ? lens.colors.blue : lens.colors.muted
                    leftPadding: 4; rightPadding: 4
                    background: Rectangle { color: lens.colors.surface; radius: 3 }
                }
            }

            // The columns' headings.
            Repeater {
                model: [{ text: "CLIENTS", x: 10 }, { text: "ENGINE PROXY", x: 225 }, { text: "ENGINES", x: 405 }, { text: "MODELS", x: 675 }]
                Label {
                    x: modelData.x * sheet.across; y: 2
                    text: modelData.text; color: lens.colors.muted
                    font.pixelSize: Math.round(10 * sheet.k); font.letterSpacing: 1; font.weight: Font.DemiBold
                }
            }
            // Each machine's name, at the top of its frame.
            Repeater {
                model: lens.empty ? [] : lens.map.frames
                Label {
                    x: 405 * sheet.across; y: (modelData.y + 6) * sheet.k
                    text: modelData.title; color: lens.colors.muted; opacity: modelData.dashed ? 0.7 : 1
                    font.pixelSize: Math.round(11 * sheet.k); font.weight: Font.DemiBold
                }
            }

            // The boxes.
            Repeater {
                model: lens.empty ? [] : lens.map.nodes
                Rectangle {
                    id: node
                    readonly property bool engine: modelData.kind === "engine"
                    x: sheet.columnX(modelData); y: modelData.y * sheet.k
                    width: modelData.width * sheet.k; height: sheet.box
                    radius: 8
                    opacity: modelData.dim ? 0.55 : 1
                    color: lens.alpha(modelData.kind === "proxy" ? lens.colors.blue : lens.colors.ink, hover.hovered && engine ? 0.1 : 0.05)
                    border.color: modelData.kind === "proxy" ? lens.alpha(lens.colors.blue, 0.6) : lens.alpha(lens.colors.ink, 0.16)
                    Rectangle {
                        visible: node.engine
                        x: 10 * sheet.k; anchors.verticalCenter: parent.verticalCenter
                        width: 8; height: 8; radius: 4
                        color: lens.toneColor(modelData.tone)
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        x: (node.engine ? 24 : 10) * sheet.k
                        width: parent.width - x - 8
                        spacing: 1
                        Label {
                            width: parent.width; elide: Text.ElideRight
                            text: modelData.title; color: lens.colors.ink; font.pixelSize: Math.round(12 * sheet.k); font.weight: Font.DemiBold
                        }
                        Label {
                            width: parent.width; elide: Text.ElideRight
                            text: modelData.detail; color: lens.colors.muted; font.pixelSize: Math.round(10 * sheet.k)
                        }
                    }
                    HoverHandler { id: hover; cursorShape: node.engine ? Qt.PointingHandCursor : Qt.ArrowCursor }
                    TapHandler {
                        enabled: node.engine
                        onTapped: lens.serverRequested(modelData.id.split("|")[1])
                    }
                    ToolTip.visible: hover.hovered && (titleMetrics.width > width - 30)
                    ToolTip.text: modelData.title + "\n" + modelData.detail
                    TextMetrics { id: titleMetrics; text: modelData.title; font.pixelSize: Math.round(12 * sheet.k) }
                }
            }
        }

        Label {
            width: parent.width; topPadding: 12; wrapMode: Text.Wrap
            visible: !lens.empty
            text: "No line means nothing was observed. Nothing is drawn only because two things share a machine."
            color: lens.colors.muted; font.pixelSize: Look.px(12)
        }
    }
}
