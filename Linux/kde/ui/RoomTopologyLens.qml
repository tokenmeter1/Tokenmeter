import QtQuick
import QtQuick.Controls
import "CampusPainter.js" as Painter

// The Machine Room's Topology lens: who sends requests, the engines on each machine and the models they hold,
// as the service observed them and placed them on its sheet (RoomTopology in App/RoomLenses.swift). This only
// lays the sheet out: it is 860 wide there, and here it is stretched across the room there is, with the boxes
// growing a little less than the gaps between them so the words stay a readable size.
Rectangle {
    id: lens
    property var topology: null
    // A double-click on an engine goes inside its building.
    signal enterRequested(string id)

    readonly property var colors: Painter.C
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }
    readonly property bool empty: topology === null || topology.engines.length === 0

    implicitHeight: body.height + 32
    radius: 14
    color: colors.surface
    border.color: alpha(colors.ink, 0.08)

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        spacing: 0
        Label { text: "Topology"; color: lens.colors.ink; font.pixelSize: 16; font.weight: Font.Bold; bottomPadding: 6 }
        Label {
            width: Math.min(parent.width, 640); wrapMode: Text.Wrap; bottomPadding: 14
            color: lens.colors.muted; font.pixelSize: 13
            text: "Machines, endpoints, engines and models as observed. A solid blue line is traffic Tokenmeter has seen, through the proxy, an agent report or the engine's own list. A dashed line means the engine is reachable but its clients are not known. Hover any box for its figures, and double-click an engine to go inside it."
        }
        Label {
            visible: lens.empty
            text: "No engine is running yet."; color: lens.colors.muted; font.pixelSize: 12
        }

        Item {
            id: sheet
            visible: !lens.empty
            width: parent.width
            // Across: the sheet's 860 stretched over the width. Boxes and words: at most a third larger.
            readonly property real across: width / 860
            readonly property real k: Math.max(0.7, Math.min(1.3, across))
            height: lens.empty ? 0 : lens.topology.height * k
            readonly property real box: 44 * k
            readonly property real clientX: 20 * across
            readonly property real clientWidth: 190 * k
            readonly property real engineX: 420 * across - 100 * k
            readonly property real engineWidth: 200 * k
            readonly property real modelX: 840 * across - 200 * k
            readonly property real modelWidth: 200 * k
            onWidthChanged: lines.requestPaint()
            onHeightChanged: lines.requestPaint()

            function engine(id) {
                var engines = lens.topology ? lens.topology.engines : []
                for (var i = 0; i < engines.length; i++) if (engines[i].id === id) return engines[i]
                return null
            }
            // What stands at a point: { kind, id, tip }, or null.
            function at(x, y) {
                if (lens.empty) return null
                var t = lens.topology, i
                function inside(left, top, width) { return x >= left && x <= left + width && y >= top && y <= top + sheet.box }
                for (i = 0; i < t.clients.length; i++) {
                    if (inside(clientX, t.clients[i].y * k, clientWidth)) return { kind: "client", id: t.clients[i].id, tip: t.clients[i].tip }
                }
                for (i = 0; i < t.engines.length; i++) {
                    if (inside(engineX, t.engines[i].y * k, engineWidth)) return { kind: "engine", id: t.engines[i].id, tip: t.engines[i].tip }
                    if (inside(modelX, t.engines[i].y * k, modelWidth)) return { kind: "model", id: t.engines[i].id, tip: t.engines[i].modelTip }
                }
                return null
            }

            // The frames round each machine's engines and the lines between the boxes.
            Canvas {
                id: lines
                anchors.fill: parent
                Connections { target: lens; function onTopologyChanged() { lines.requestPaint() } }
                onPaint: {
                    var c = getContext("2d")
                    c.reset()
                    if (lens.empty) return
                    var t = lens.topology, k = sheet.k, i, j
                    // A dash pattern here is counted in line widths, so it is divided by the width to come
                    // out at the concept's lengths.
                    function dashed(on, off, width) { c.lineCap = "butt"; c.setLineDash([on * k / width, off * k / width]) }
                    function solid() { c.lineCap = "round"; c.setLineDash([]) }
                    for (i = 0; i < t.frames.length; i++) {
                        var frame = t.frames[i], x = sheet.engineX - 20 * k, y = frame.y * k, w = 250 * k, h = frame.height * k, r = 12 * k
                        c.beginPath()
                        c.moveTo(x + r, y); c.lineTo(x + w - r, y); c.arcTo(x + w, y, x + w, y + r, r)
                        c.lineTo(x + w, y + h - r); c.arcTo(x + w, y + h, x + w - r, y + h, r)
                        c.lineTo(x + r, y + h); c.arcTo(x, y + h, x, y + h - r, r)
                        c.lineTo(x, y + r); c.arcTo(x, y, x + r, y, r)
                        c.closePath()
                        c.strokeStyle = "#2B3751"; c.lineWidth = 1
                        if (frame.dashed) dashed(4, 4, 1); else solid()
                        c.stroke()
                    }
                    // From a client to each engine it asked: solid blue when seen, dashed grey when not known.
                    for (i = 0; i < t.clients.length; i++) {
                        var client = t.clients[i], from = sheet.clientX + sheet.clientWidth, to = sheet.engineX
                        var y1 = (client.y + 22) * k, bend = (to - from) / 2
                        for (j = 0; j < client.to.length; j++) {
                            var engine = sheet.engine(client.to[j])
                            if (!engine) continue
                            var y2 = (engine.y + 22) * k
                            c.beginPath()
                            c.moveTo(from, y1)
                            c.bezierCurveTo(from + bend, y1, from + bend, y2, to, y2)
                            c.strokeStyle = client.known ? lens.colors.blue : lens.colors.grey
                            c.lineWidth = client.known ? 2 : 1.5
                            if (client.known) solid(); else dashed(4, 5, 1.5)
                            c.stroke()
                        }
                    }
                    // From an engine to the model it holds.
                    for (i = 0; i < t.engines.length; i++) {
                        var held = t.engines[i], level = (held.y + 22) * k
                        c.beginPath()
                        c.moveTo(sheet.engineX + sheet.engineWidth, level)
                        c.lineTo(sheet.modelX, level)
                        c.strokeStyle = held.dim ? lens.colors.grey : lens.colors.violet
                        c.lineWidth = 2
                        if (held.dim) dashed(4, 5, 2); else solid()
                        c.stroke()
                    }
                    solid()
                }
            }

            // The three columns' headings.
            Repeater {
                model: [{ text: "CLIENTS", x: sheet.clientX }, { text: "ENGINES BY MACHINE", x: sheet.engineX + 10 * sheet.k },
                        { text: "MODELS", x: sheet.modelX + 10 * sheet.k }]
                Label {
                    x: modelData.x; y: 12 * sheet.k
                    text: modelData.text; color: lens.colors.muted
                    font.pixelSize: Math.round(11 * sheet.k); font.letterSpacing: 1
                }
            }
            // Each machine's name, under its frame.
            Repeater {
                model: lens.empty ? [] : lens.topology.frames
                Label {
                    x: sheet.engineX - 16 * sheet.k; y: (modelData.y + modelData.height + 4) * sheet.k
                    text: modelData.name; color: "#6C7892"
                    font.pixelSize: Math.max(9, Math.round(9.5 * sheet.k)); font.letterSpacing: 1
                }
            }

            component Node: Rectangle {
                property string title: ""
                property string sub: ""
                property bool dim: false
                property bool lit: false
                height: sheet.box; radius: 9 * sheet.k
                color: "#212C42"
                border.color: lit ? lens.alpha(lens.colors.ink, 0.35) : "#2B3751"
                opacity: dim ? 0.5 : 1
                Label {
                    x: 12 * sheet.k; y: 6 * sheet.k; width: parent.width - 24 * sheet.k
                    text: parent.title; elide: Text.ElideMiddle
                    color: lens.colors.ink; font.pixelSize: Math.round(13 * sheet.k); font.weight: Font.DemiBold
                }
                Label {
                    x: 12 * sheet.k; y: 24 * sheet.k; width: parent.width - 24 * sheet.k
                    text: parent.sub; elide: Text.ElideRight
                    color: lens.colors.muted; font.pixelSize: Math.round(11 * sheet.k)
                }
            }

            Repeater {
                model: lens.empty ? [] : lens.topology.clients
                Node {
                    x: sheet.clientX; y: modelData.y * sheet.k; width: sheet.clientWidth
                    title: modelData.name; sub: modelData.via; dim: !modelData.known
                    lit: pointer.over !== null && pointer.over.kind === "client" && pointer.over.id === modelData.id
                }
            }
            Repeater {
                model: lens.empty ? [] : lens.topology.engines
                Node {
                    x: sheet.engineX; y: modelData.y * sheet.k; width: sheet.engineWidth
                    title: modelData.name; sub: modelData.status; dim: modelData.dim
                    lit: pointer.over !== null && pointer.over.kind === "engine" && pointer.over.id === modelData.id
                }
            }
            Repeater {
                model: lens.empty ? [] : lens.topology.engines
                Node {
                    x: sheet.modelX; y: modelData.y * sheet.k; width: sheet.modelWidth
                    title: modelData.model; sub: modelData.holds; dim: modelData.dim
                    lit: pointer.over !== null && pointer.over.kind === "model" && pointer.over.id === modelData.id
                }
            }

            // The hover card. It stands under the pointer's area, where the pointer never reaches it, and
            // beside the pointer, never beneath it, so it cannot take the pointer from the box it describes.
            Rectangle {
                id: card
                readonly property var tip: pointer.over ? pointer.over.tip : null
                visible: tip !== null
                width: 290
                height: cardColumn.implicitHeight + 24
                radius: 12
                color: lens.alpha(lens.colors.surface, 0.98)
                border.color: lens.alpha(lens.colors.ink, 0.14)
                Column {
                    id: cardColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 5
                    Label {
                        width: parent.width; elide: Text.ElideMiddle
                        text: card.tip ? card.tip.title : ""
                        color: lens.colors.ink; font.pixelSize: 13; font.weight: Font.DemiBold
                    }
                    Row {
                        visible: card.tip !== null && card.tip.status !== ""
                        spacing: 6
                        Rectangle { width: 8; height: 8; radius: 4; y: 4; color: card.tip ? Painter.tone(card.tip.tone) : "transparent" }
                        Label { text: card.tip ? card.tip.status : ""; color: lens.colors.ink; font.pixelSize: 12 }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.tip ? card.tip.sub : ""
                        color: lens.alpha(lens.colors.ink, 0.7); font.pixelSize: 11
                    }
                    Rectangle {
                        width: parent.width; height: 1; color: lens.alpha(lens.colors.ink, 0.15)
                        visible: card.tip !== null && card.tip.rows.length > 0
                    }
                    Repeater {
                        model: card.tip ? card.tip.rows : []
                        Row {
                            width: cardColumn.width
                            spacing: 10
                            Label {
                                width: 62; horizontalAlignment: Text.AlignRight
                                text: modelData[0]; color: lens.colors.ink; font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width - 72; wrapMode: Text.Wrap
                                text: modelData[1]; color: lens.alpha(lens.colors.ink, 0.65); font.pixelSize: 11
                            }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.tip ? card.tip.foot : ""
                        color: lens.alpha(lens.colors.ink, 0.55); font.pixelSize: 11
                    }
                }
            }

            MouseArea {
                id: pointer
                anchors.fill: parent
                hoverEnabled: true
                property var over: null
                cursorShape: over !== null && over.kind === "engine" ? Qt.PointingHandCursor : Qt.ArrowCursor
                function follow(mouse) {
                    var found = sheet.at(mouse.x, mouse.y)
                    // The same box as before keeps its card, so the card isn't rebuilt at every move.
                    if (found === null || over === null || found.kind !== over.kind || found.id !== over.id
                            || JSON.stringify(found.tip) !== JSON.stringify(over.tip)) over = found
                    if (found === null) return
                    var right = mouse.x + 16, left = mouse.x - 16 - card.width
                    card.x = right + card.width + 8 <= sheet.width || left < 8 ? Math.max(8, right) : left
                    card.y = Math.max(0, Math.min(mouse.y - 30, sheet.height - card.height))
                }
                onPositionChanged: function (mouse) { follow(mouse) }
                onExited: over = null
                onDoubleClicked: function (mouse) {
                    var found = sheet.at(mouse.x, mouse.y)
                    if (found !== null && found.kind === "engine") lens.enterRequested(found.id)
                }
            }
            // A refresh while the pointer rests on a box brings that box's new figures to its card.
            Connections {
                target: lens
                function onTopologyChanged() {
                    if (pointer.over === null) return
                    pointer.over = pointer.containsMouse ? sheet.at(pointer.mouseX, pointer.mouseY) : null
                }
            }
        }
    }
}
