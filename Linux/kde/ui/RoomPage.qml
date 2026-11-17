import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// The Machine Room: an isometric campus. A plot is a machine, a building is an engine and the modules inside it
// are its models. The service says where everything stands and which parts of a building may be drawn
// (`GET /room/campus`, which the Mac app builds the same way); this page paints it, animates only what is
// really happening, and draws nothing while it isn't the page showing.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    // The service's answer: the laid-out scene, and Gizmo's looks for the banner. Null until they come.
    property var scene: null
    property var gizmo: null
    // Everything there is to say about each building and plot, and the activity feed, as the service built them.
    property var drawers: []
    property var entries: []
    // The building or plot whose drawer is open; "" for none.
    property string opened: ""
    readonly property var openedDrawer: {
        if (page.opened === "") return null
        for (var i = 0; i < page.drawers.length; i++) if (page.drawers[i].id === page.opened) return page.drawers[i]
        return null
    }
    // Seconds since the page opened, for everything that moves.
    property real clock: 0
    property bool motion: true
    readonly property bool moving: page.active && page.motion && page.scene !== null && page.scene.moving

    function load() {
        backend.get("/room/campus", function (answer) {
            page.scene = answer.scene
            page.drawers = answer.drawers !== undefined ? answer.drawers : []
            page.entries = answer.entries !== undefined ? answer.entries : []
            // A building that has gone leaves no drawer behind.
            if (page.opened !== "" && page.openedDrawer === null) page.opened = ""
        })
    }
    onActiveChanged: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Component.onCompleted: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Timer { interval: 2000; running: page.active; repeat: true; onTriggered: page.load() }
    Timer { interval: 40; running: page.moving; repeat: true; onTriggered: page.clock += 0.04 }

    // The room is always dark, whatever the desktop theme, because the campus is lit from inside. The same
    // colours as the Mac's RoomPalette: state, never engine kind.
    readonly property var colors: ({ background: "#101522", surface: "#1A2334", violet: "#9675FF", blue: "#48B8FF",
                                     green: "#42D6A4", amber: "#FFB45C", red: "#FF6378", grey: "#6C7A94", ink: "#E8EDF7" })
    function tone(name) { return page.colors[name] !== undefined ? page.colors[name] : page.colors.grey }
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 18

        // Gizmo the mechanic, and what it has found.
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.max(96, words.implicitHeight + 40)
            radius: 16
            color: page.colors.background
            GizmoAvatar {
                id: avatar
                x: 22; anchors.verticalCenter: parent.verticalCenter
                width: 72; height: 72
                stage: page.gizmo ? page.gizmo.stage : 0
                mood: page.gizmo ? page.gizmo.mood : "content"
                accessories: page.gizmo ? page.gizmo.wearing : []
                animated: page.active
            }
            Column {
                id: words
                anchors { left: avatar.right; leftMargin: 18; right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                spacing: 4
                Label { text: "MACHINE ROOM"; color: page.colors.amber; font.pixelSize: 11; font.weight: Font.Bold }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; color: "#ffffff"; font.pixelSize: 15
                    text: page.scene ? "“" + page.scene.mechanic + "”"
                        : backend.connected ? "Opening the doors…" : "The Tokenmeter service isn't running, so there is nothing to show."
                }
            }
        }

        // The campus itself.
        Rectangle {
            id: stage
            Layout.fillWidth: true
            implicitHeight: {
                if (!page.scene || width <= 0) return 300
                var wide = Math.max(1, page.scene.tilesWide), deep = Math.max(1, page.scene.tilesDeep)
                var tile = Math.max(16, Math.min(52, (width - 60) / Math.max(1, wide + deep)))
                return Math.min(640, Math.max(280, 60 + ((wide + deep) / 2 + 3.6) * tile))
            }
            radius: 18
            color: page.colors.background

            Canvas {
                id: canvas
                anchors.fill: parent
                readonly property real tick: page.moving ? page.clock : 0
                onTickChanged: if (page.active) requestPaint()
                Connections {
                    target: page
                    function onSceneChanged() { canvas.requestPaint() }
                    function onOpenedChanged() { canvas.requestPaint() }
                }

                // Tiles of the campus to points in the view: the same arithmetic as CampusProjection on the Mac,
                // so a building stands in the same place on both.
                readonly property real inset: 30
                readonly property real storey: 0.62
                readonly property real lift: 0.82
                readonly property real tile: {
                    if (!page.scene) return 30
                    var wide = Math.max(1, page.scene.tilesWide), deep = Math.max(1, page.scene.tilesDeep)
                    var byWidth = (width - inset * 2) / Math.max(1, wide + deep)
                    var byHeight = (height - inset * 2) / Math.max(1, (wide + deep) / 2 + 3.6)
                    return Math.max(16, Math.min(52, Math.min(byWidth, byHeight)))
                }
                readonly property real originX: {
                    if (!page.scene) return width / 2
                    return width / 2 + (Math.max(1, page.scene.tilesDeep) - Math.max(1, page.scene.tilesWide)) * tile / 2
                }
                readonly property real originY: inset + 1.8 * tile

                function px(x, y, z) { return originX + (x - y) * tile }
                function py(x, y, z) { return originY + (x + y) * tile / 2 - (z === undefined ? 0 : z) * tile * lift }

                function buildingAt(mx, my) {
                    if (!page.scene) return null
                    var sorted = page.scene.buildings.slice().sort(function (a, b) { return (b.x + b.y) - (a.x + a.y) })
                    for (var i = 0; i < sorted.length; i++) {
                        var b = sorted[i], bx = px(b.x, b.y, 0), by = py(b.x, b.y, 0)
                        var half = b.footprint * tile, top = b.storeys * storey * tile * lift
                        if (Math.abs(mx - bx) <= half && my <= by + half / 2 && my >= by - top - half / 2) return b
                    }
                    return null
                }

                function plotAt(mx, my) {
                    if (!page.scene) return null
                    for (var i = 0; i < page.scene.plots.length; i++) {
                        var p = page.scene.plots[i]
                        var xs = [px(p.x, p.y), px(p.x + p.width, p.y), px(p.x + p.width, p.y + p.depth), px(p.x, p.y + p.depth)]
                        var ys = [py(p.x, p.y), py(p.x + p.width, p.y), py(p.x + p.width, p.y + p.depth), py(p.x, p.y + p.depth)]
                        var inside = false
                        for (var a = 0, b = 3; a < 4; b = a++) {
                            if ((ys[a] > my) !== (ys[b] > my)) {
                                var across = (xs[b] - xs[a]) * (my - ys[a]) / (ys[b] - ys[a]) + xs[a]
                                if (mx < across) inside = !inside
                            }
                        }
                        if (inside) return p
                    }
                    return null
                }

                // A parcel: a small box with a band across it.
                function parcel(c, x, y, fill) {
                    c.fillStyle = fill
                    c.beginPath(); c.roundedRect(x - 5, y - 5, 10, 10, 2, 2); c.fill()
                    c.strokeStyle = page.alpha(page.colors.background, 0.5); c.lineWidth = 1
                    c.beginPath(); c.moveTo(x - 5, y); c.lineTo(x + 5, y); c.stroke()
                }

                function quad(c, points) {
                    c.beginPath()
                    c.moveTo(points[0][0], points[0][1])
                    for (var i = 1; i < points.length; i++) c.lineTo(points[i][0], points[i][1])
                    c.closePath()
                }

                // One machine's ground, with its name and figures beside it.
                function drawPlot(c, p, t) {
                    quad(c, [[px(p.x, p.y), py(p.x, p.y)], [px(p.x + p.width, p.y), py(p.x + p.width, p.y)],
                             [px(p.x + p.width, p.y + p.depth), py(p.x + p.width, p.y + p.depth)],
                             [px(p.x, p.y + p.depth), py(p.x, p.y + p.depth)]])
                    c.fillStyle = page.alpha(page.colors.surface, p.online ? 0.9 : 0.55); c.fill()
                    c.strokeStyle = page.alpha(page.tone(p.tone), p.online ? 0.55 : 0.3); c.lineWidth = 1.5
                    if (!p.online) c.setLineDash([5, 4])
                    c.stroke()
                    c.setLineDash([])
                    // The machine whose drawer is open.
                    if (p.id === page.opened) {
                        c.strokeStyle = page.alpha(page.colors.ink, 0.6); c.lineWidth = 2.5; c.stroke()
                    }
                }

                // A machine's name and figures, on the ground in front of its plot (or behind it, for a plot
                // in the far row), where no building stands.
                function drawPlotLabel(c, p) {
                    // Under the plot's lowest corner for a near plot, above its highest for a far one: the one
                    // piece of ground outside the plot where nothing is ever built.
                    var cxp = p.labelAhead ? px(p.x + p.width, p.y + p.depth) : px(p.x, p.y)
                    var cyp = p.labelAhead ? py(p.x + p.width, p.y + p.depth) : py(p.x, p.y)
                    var figures = []
                    for (var m = 0; m < p.meters.length; m++) if (p.meters[m].known) figures.push(p.meters[m].name + " " + p.meters[m].text)
                    var lines = [[p.name + (p.detail !== "" ? " · " + p.detail : ""), page.alpha(page.colors.ink, 0.85), "600 12px sans-serif"]]
                    var line = p.online ? figures.join("  ·  ") : "Not answering"
                    if (line !== "") lines.push([line, page.alpha(page.colors.ink, 0.5), "10px sans-serif"])
                    if (p.trouble !== "") lines.push([p.trouble, page.tone(p.tone), "600 10px sans-serif"])
                    if (!p.labelAhead) lines.reverse()
                    c.textAlign = "center"; c.textBaseline = p.labelAhead ? "top" : "bottom"
                    for (var i = 0; i < lines.length; i++) {
                        c.fillStyle = lines[i][1]; c.font = lines[i][2]
                        var step = i * 15 + 8
                        c.fillText(lines[i][0], cxp, p.labelAhead ? cyp + step : cyp - step)
                    }
                }

                // One engine's building: as tall as the requests it serves at once, its desks in front of it,
                // the queue at the gate and the tokens it writes leaving along the ground.
                function drawBuilding(c, b, t) {
                    var colour = page.tone(b.tone), half = b.footprint / 2
                    var height = b.storeys * storey
                    function cx(dx, dy, z) { return px(b.x + dx, b.y + dy, z) }
                    function cy(dx, dy, z) { return py(b.x + dx, b.y + dy, z) }

                    // The building whose drawer is open stands in a ring, so the drawer is clearly about it.
                    if (b.id === page.opened) {
                        var edge = half + 0.55
                        quad(c, [[cx(-edge, -edge), cy(-edge, -edge)], [cx(edge, -edge), cy(edge, -edge)],
                                 [cx(edge, edge), cy(edge, edge)], [cx(-edge, edge), cy(-edge, edge)]])
                        c.fillStyle = page.alpha(page.colors.ink, 0.07); c.fill()
                        c.strokeStyle = page.alpha(page.colors.ink, 0.55); c.lineWidth = 1.5
                        c.setLineDash([4, 3]); c.stroke(); c.setLineDash([])
                    }

                    var lit = (b.state === "loading" && t > 0) ? 0.4 + 0.35 * (0.5 + 0.5 * Math.sin(t * 3)) : b.lit
                    var left = [[cx(-half, half), cy(-half, half)], [cx(half, half), cy(half, half)],
                                [cx(half, half, height), cy(half, half, height)], [cx(-half, half, height), cy(-half, half, height)]]
                    var right = [[cx(half, -half), cy(half, -half)], [cx(half, half), cy(half, half)],
                                 [cx(half, half, height), cy(half, half, height)], [cx(half, -half, height), cy(half, -half, height)]]
                    var roof = [[cx(-half, -half, height), cy(-half, -half, height)], [cx(half, -half, height), cy(half, -half, height)],
                                [cx(half, half, height), cy(half, half, height)], [cx(-half, half, height), cy(-half, half, height)]]
                    quad(c, left); c.fillStyle = page.alpha(page.colors.surface, 0.95); c.fill()
                    c.strokeStyle = page.alpha(colour, b.state === "dark" ? 0.35 : 0.8); c.lineWidth = 1.2; c.stroke()
                    quad(c, right); c.fillStyle = page.alpha(page.colors.surface, 0.78); c.fill(); c.stroke()
                    quad(c, roof); c.fillStyle = page.alpha(colour, 0.18 + 0.5 * lit); c.fill()
                    c.strokeStyle = page.alpha(colour, 0.9); c.stroke()

                    // Windows: a row per storey, lit as much as the building is working.
                    c.fillStyle = page.alpha(colour, 0.25 + 0.6 * lit)
                    for (var s = 0; s < b.storeys; s++) {
                        var z = height * (s + 0.55) / b.storeys
                        for (var across = -half + 0.25; across <= half - 0.25; across += 0.45) {
                            c.beginPath(); c.roundedRect(cx(half, across, z) - 2, cy(half, across, z) - 3.4, 4, 5, 1, 1); c.fill()
                        }
                    }

                    // The desks: a filled pip for each request being answered, an outlined one for a desk
                    // standing empty. A building whose engine never says how many it serves at once has none.
                    if (b.desks > 0) {
                        var step = Math.min(0.34, (b.footprint - 0.2) / Math.max(1, b.desks))
                        for (var d = 0; d < b.desks; d++) {
                            var dx = -half + 0.1 + d * step
                            var ox = cx(dx, half + 0.45), oy = cy(dx, half + 0.45)
                            c.beginPath(); c.roundedRect(ox - 4, oy - 2.8, 8, 5.6, 1.5, 1.5)
                            if (d < b.busy) { c.fillStyle = page.colors.violet; c.fill() }
                            else {
                                c.fillStyle = page.alpha(page.colors.ink, 0.10); c.fill()
                                c.strokeStyle = page.alpha(page.colors.ink, 0.42); c.lineWidth = 1; c.stroke()
                            }
                        }
                    } else if (b.activityUnknown) {
                        // The engine says a model is loaded and nothing about the work on it. Saying so beats
                        // drawing empty desks, which would read as "nothing is happening".
                        c.fillStyle = page.colors.grey; c.font = "10px sans-serif"
                        c.textAlign = "center"; c.textBaseline = "top"
                        c.fillText("activity not reported", cx(0, half + 0.5), cy(0, half + 0.5))
                    }

                    // The queue at the gate, and a count when the parcels don't all fit.
                    if (b.queue > 0) {
                        var shown = Math.min(b.queue, 5)
                        for (var q = 0; q < shown; q++) {
                            var wobble = t > 0 ? Math.sin(t * 2.5 + q) * 0.02 : 0
                            var qx = -half - 0.35 - q * 0.3 + wobble
                            parcel(c, cx(qx, half + 0.1), cy(qx, half + 0.1), page.colors.amber)
                        }
                        if (b.queue > shown) {
                            var ex = -half - 0.35 - shown * 0.3
                            c.fillStyle = page.colors.amber; c.font = "bold 10px sans-serif"
                            c.textAlign = "right"; c.textBaseline = "middle"
                            c.fillText("+" + (b.queue - shown), cx(ex, half + 0.1) - 6, cy(ex, half + 0.1))
                        }
                    }

                    // The tokens being written, leaving along the ground.
                    if (b.streamDots > 0) {
                        var span = 1.9
                        c.fillStyle = page.colors.blue
                        for (var k = 0; k < b.streamDots; k++) {
                            var along = t > 0 ? (t * b.streamSpeed / span + k / b.streamDots) % 1 : k / b.streamDots
                            var sx = half + 0.25 + along * span
                            c.globalAlpha = Math.min(1, (1 - along) * 2.5)
                            c.beginPath(); c.arc(cx(sx, -half + 0.3), cy(sx, -half + 0.3), 2.2, 0, Math.PI * 2); c.fill()
                        }
                        c.globalAlpha = 1
                    }

                }

                // A building's name, its one line, its chips and the Doctor's mark, painted after every
                // building so a name is never hidden behind the roof in front of it.
                function drawBuildingLabel(c, b, t) {
                    var half = b.footprint / 2, height = b.storeys * storey
                    function cx(dx, dy, z) { return px(b.x + dx, b.y + dy, z) }
                    function cy(dx, dy, z) { return py(b.x + dx, b.y + dy, z) }
                    // Above the roof: the ground in front of a building holds its desks, its queue and often
                    // the roof of the building in front, while the air above it is almost always empty.
                    var ax = cx(0, 0, height + 0.3), ay = cy(0, 0, height + 0.3)
                    c.textAlign = "center"; c.textBaseline = "bottom"
                    // A plate behind the name, so a label that lands on a roof is still readable.
                    c.font = "600 12px sans-serif"
                    var nameWidth = c.measureText(b.model).width
                    c.fillStyle = page.alpha(page.colors.background, 0.82)
                    c.beginPath(); c.roundedRect(ax - nameWidth / 2 - 5, ay - 16, nameWidth + 10, 17, 4, 4); c.fill()
                    c.fillStyle = b.state === "dark" ? page.colors.grey : page.colors.ink
                    c.fillText(b.model, ax, ay)
                    // The figures belong to the pointer: spelling them out under every building at once would
                    // bury the campus in text.
                    // The figures belong to the pointer, and to the building whose drawer is open.
                    var spelled = (pointer.overBuilding && pointer.overBuilding.id === b.id) || b.id === page.opened
                    if (spelled) {
                        c.font = "10px sans-serif"
                        var caption = b.engine + " · " + b.caption
                        var capWidth = c.measureText(caption).width
                        c.fillStyle = page.alpha(page.colors.background, 0.82)
                        c.beginPath(); c.roundedRect(ax - capWidth / 2 - 5, ay - 32, capWidth + 10, 15, 4, 4); c.fill()
                        c.fillStyle = page.alpha(page.colors.ink, 0.75)
                        c.fillText(caption, ax, ay - 18)
                    }

                    c.textBaseline = "middle"
                    var bx = ax, by = ay - (spelled ? 42 : 24)
                    c.fillStyle = page.colors.blue; c.font = "500 10px sans-serif"
                    for (var g = 0; g < b.badges.length; g++) {
                        c.fillText(b.badges[g], bx, by)
                        by -= 13
                    }
                    if (b.trouble !== "") {
                        var radius = 8 + (t > 0 ? Math.sin(t * 4) * 0.7 : 0)
                        var tx = cx(-half, -half, height + 0.2), ty = cy(-half, -half, height + 0.2)
                        c.fillStyle = page.tone(b.tone)
                        c.beginPath(); c.arc(tx, ty, radius, 0, Math.PI * 2); c.fill()
                        c.fillStyle = page.colors.background; c.font = "bold 12px sans-serif"
                        c.fillText("!", tx, ty)
                    }
                }

                onPaint: {
                    var c = getContext("2d")
                    c.reset()
                    if (!page.scene) return
                    var t = page.moving ? page.clock : 0
                    var plots = page.scene.plots.slice().sort(function (a, b) { return (a.x + a.y) - (b.x + b.y) })
                    for (var i = 0; i < plots.length; i++) drawPlot(c, plots[i], t)
                    var buildings = page.scene.buildings.slice().sort(function (a, b) { return (a.x + a.y) - (b.x + b.y) })
                    for (var j = 0; j < buildings.length; j++) drawBuilding(c, buildings[j], t)
                    // Every label after every building.
                    for (var k = 0; k < plots.length; k++) drawPlotLabel(c, plots[k])
                    for (var l = 0; l < buildings.length; l++) drawBuildingLabel(c, buildings[l], t)
                }
            }

            // Nothing to show yet.
            Label {
                anchors { left: parent.left; top: parent.top; margins: 22 }
                width: parent.width - 180
                visible: page.scene !== null && page.scene.buildings.length === 0
                wrapMode: Text.Wrap
                color: page.alpha(page.colors.ink, 0.7); font.pixelSize: 13
                text: "No engine is running yet. Add one under Engines and a building goes up for it."
            }

            // Hover: what the pointer is over, and the figures behind it.
            MouseArea {
                id: pointer
                anchors.fill: parent
                hoverEnabled: true
                property var overBuilding: null
                property var overPlot: null
                onPositionChanged: function (mouse) {
                    var found = canvas.buildingAt(mouse.x, mouse.y)
                    var changed = (found ? found.id : "") !== (overBuilding ? overBuilding.id : "")
                    overBuilding = found
                    if (changed) canvas.requestPaint()
                    overPlot = found ? null : canvas.plotAt(mouse.x, mouse.y)
                    card.x = Math.min(Math.max(8, mouse.x + 16), Math.max(8, stage.width - card.width - 8))
                    card.y = Math.min(Math.max(8, mouse.y - 40), Math.max(8, stage.height - card.height - 8))
                }
                onExited: { overBuilding = null; overPlot = null; canvas.requestPaint() }
                // A click opens the drawer for whatever is under the pointer, and clicking the ground shuts it.
                onClicked: function (mouse) {
                    var found = canvas.buildingAt(mouse.x, mouse.y)
                    var id = found ? found.id : ""
                    if (id === "") {
                        var ground = canvas.plotAt(mouse.x, mouse.y)
                        id = ground ? ground.id : ""
                    }
                    page.opened = (id === "" || id === page.opened) ? "" : id
                }
            }

            Rectangle {
                id: card
                readonly property var over: pointer.overBuilding ? pointer.overBuilding : pointer.overPlot
                visible: over !== null && over !== undefined && page.opened === ""
                width: 290
                height: cardColumn.implicitHeight + 24
                radius: 12
                color: page.alpha(page.colors.surface, 0.97)
                border.color: page.alpha(page.colors.ink, 0.12)
                Column {
                    id: cardColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 5
                    Label {
                        width: parent.width; elide: Text.ElideMiddle
                        text: card.over ? (card.over.model !== undefined ? card.over.model : card.over.name) : ""
                        color: page.colors.ink; font.pixelSize: 13; font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.over ? (card.over.model !== undefined ? card.over.engine + " · " + card.over.caption : card.over.detail) : ""
                        color: page.alpha(page.colors.ink, 0.7); font.pixelSize: 11
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.over && card.over.trouble !== undefined ? card.over.trouble : ""
                        color: page.colors.amber; font.pixelSize: 11; font.weight: Font.Medium
                    }
                    Rectangle { width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.15) }
                    Repeater {
                        model: card.over && card.over.meters ? card.over.meters : []
                        RowLayout {
                            width: cardColumn.width
                            spacing: 8
                            Label {
                                text: modelData.name; color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 11
                                Layout.preferredWidth: 110
                            }
                            Label {
                                text: modelData.text; font.pixelSize: 11; font.weight: Font.Medium
                                color: modelData.known ? page.tone(modelData.tone) : page.colors.grey
                                ToolTip.text: modelData.detail
                                ToolTip.visible: hover.hovered && modelData.detail !== ""
                                ToolTip.delay: 300
                                HoverHandler { id: hover }
                            }
                            Item { Layout.fillWidth: true }
                        }
                    }
                }
            }

            // The open drawer: everything Tokenmeter knows about one building or one machine, each figure with
            // where it came from or why it is missing. The service wrote the sections, so this only lays them out.
            Rectangle {
                id: drawer
                visible: page.openedDrawer !== null
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom; topMargin: 44 }
                width: Math.min(360, stage.width - 40)
                color: page.alpha(page.colors.surface, 0.98)
                readonly property var shown: page.openedDrawer

                Rectangle { width: 1; height: parent.height; color: page.alpha(page.colors.ink, 0.12) }

                Column {
                    id: head
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                    spacing: 5
                    Row {
                        width: parent.width
                        spacing: 8
                        Rectangle {
                            width: 9; height: 9; radius: 5; y: 5
                            color: drawer.shown ? page.tone(drawer.shown.tone) : page.colors.grey
                        }
                        Label {
                            width: parent.width - 40; elide: Text.ElideMiddle
                            text: drawer.shown ? drawer.shown.title : ""
                            color: page.colors.ink; font.pixelSize: 15; font.weight: Font.DemiBold
                        }
                        Label {
                            text: "✕"; color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 13
                            MouseArea { anchors.fill: parent; anchors.margins: -6; onClicked: page.opened = "" }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: drawer.shown ? drawer.shown.subtitle : ""
                        color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 11
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap
                        text: drawer.shown ? drawer.shown.state : ""
                        color: drawer.shown ? page.tone(drawer.shown.tone) : page.colors.grey
                        font.pixelSize: 11; font.weight: Font.Medium
                    }
                    Flow {
                        width: parent.width; spacing: 6
                        Repeater {
                            model: drawer.shown ? drawer.shown.badges : []
                            Rectangle {
                                height: 17; radius: 8; width: chip.implicitWidth + 14
                                color: page.alpha(page.colors.blue, 0.18)
                                Label {
                                    id: chip
                                    anchors.centerIn: parent
                                    text: modelData; color: page.colors.blue; font.pixelSize: 10; font.weight: Font.Medium
                                }
                            }
                        }
                    }
                    Rectangle {
                        width: parent.width
                        height: visible ? trouble.implicitHeight + 16 : 0
                        visible: drawer.shown !== null && drawer.shown.trouble !== ""
                        radius: 8
                        color: page.alpha(page.colors.amber, 0.12)
                        Column {
                            id: trouble
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                            spacing: 3
                            Label {
                                width: parent.width; wrapMode: Text.Wrap
                                text: drawer.shown ? drawer.shown.trouble : ""
                                color: page.colors.amber; font.pixelSize: 11; font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                text: drawer.shown ? drawer.shown.advice : ""
                                color: page.alpha(page.colors.ink, 0.75); font.pixelSize: 10
                            }
                        }
                    }
                }

                Flickable {
                    anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom
                              leftMargin: 14; rightMargin: 14; topMargin: 12; bottomMargin: 12 }
                    contentWidth: width
                    contentHeight: sections.height
                    clip: true
                    ScrollBar.vertical: ScrollBar {}

                    Column {
                        id: sections
                        width: parent.width
                        spacing: 14
                        Repeater {
                            model: drawer.shown ? drawer.shown.sections : []
                            Column {
                                id: part
                                property var section: modelData
                                width: sections.width
                                spacing: 5
                                Label {
                                    text: part.section.title.toUpperCase()
                                    color: page.alpha(page.colors.ink, 0.45); font.pixelSize: 10; font.weight: Font.Bold
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                    text: part.section.note
                                    color: page.alpha(page.colors.ink, 0.55); font.pixelSize: 10
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap
                                    visible: part.section.rows.length === 0
                                    text: part.section.empty
                                    color: page.colors.grey; font.pixelSize: 10
                                }
                                Repeater {
                                    model: part.section.rows
                                    Item {
                                        width: part.width
                                        height: Math.max(name.implicitHeight, figures.height) + 4
                                        Label {
                                            id: name
                                            width: 120; wrapMode: Text.Wrap
                                            text: modelData.name
                                            color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 11
                                        }
                                        Column {
                                            id: figures
                                            anchors { left: name.right; leftMargin: 8; right: parent.right; top: parent.top }
                                            spacing: 2
                                            Flow {
                                                width: parent.width
                                                spacing: 6
                                                Label {
                                                    width: Math.min(implicitWidth, parent.width)
                                                    wrapMode: Text.Wrap
                                                    text: modelData.text
                                                    color: modelData.known ? page.tone(modelData.tone) : page.colors.grey
                                                    font.pixelSize: 11; font.weight: Font.Medium
                                                }
                                                Rectangle {
                                                    visible: modelData.pill !== ""
                                                    height: 15; radius: 7; width: pill.implicitWidth + 10; y: 1
                                                    color: page.alpha(page.tone(modelData.tone), 0.16)
                                                    Label {
                                                        id: pill
                                                        anchors.centerIn: parent
                                                        text: modelData.pill; color: page.tone(modelData.tone); font.pixelSize: 9
                                                    }
                                                }
                                            }
                                            Label {
                                                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                                text: modelData.detail
                                                color: page.alpha(page.colors.ink, 0.42); font.pixelSize: 10
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: modelData.opens !== ""
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.opened = modelData.opens
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Stop everything moving.
            Button {
                anchors { right: parent.right; top: parent.top; margins: 12 }
                flat: true
                text: page.motion ? "Motion on" : "Motion off"
                font.pixelSize: 11
                opacity: page.motion ? 0.9 : 0.6
                onClicked: { page.motion = !page.motion; canvas.requestPaint() }
            }
        }

        // What the colours mean.
        Flow {
            Layout.fillWidth: true
            spacing: 14
            Repeater {
                model: page.scene ? page.scene.legend : []
                Row {
                    spacing: 6
                    Rectangle {
                        width: 8; height: 8; radius: 4; y: 4
                        color: page.tone(modelData.tone)
                    }
                    Label { text: modelData.label; font.pixelSize: 11; opacity: 0.7 }
                }
            }
        }

        // What just happened: the same events that move the campus, in words. Clicking a line opens the drawer
        // of the building it happened at.
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: happened.height + 32
            radius: 14
            color: page.alpha(page.colors.background, 0.6)
            Column {
                id: happened
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
                spacing: 8
                Label {
                    text: "WHAT JUST HAPPENED"
                    color: page.alpha(page.colors.ink, 0.5); font.pixelSize: 11; font.weight: Font.Bold
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap
                    visible: page.entries.length === 0
                    text: "Nothing yet. A request starting, a queue forming, a model loading or a server going quiet all turn up here."
                    opacity: 0.6; font.pixelSize: 11
                }
                Repeater {
                    model: page.entries
                    Item {
                        width: happened.width
                        height: Math.max(16, words.implicitHeight + 3)
                        Label {
                            id: when
                            text: modelData.time
                            color: page.alpha(page.colors.ink, 0.4); font.pixelSize: 10; font.family: "monospace"
                        }
                        Rectangle {
                            id: dot
                            anchors { left: when.right; leftMargin: 10; top: parent.top; topMargin: 4 }
                            width: 7; height: 7; radius: 4
                            color: page.tone(modelData.tone)
                        }
                        Label {
                            id: words
                            anchors { left: dot.right; leftMargin: 8; right: parent.right; top: parent.top }
                            wrapMode: Text.Wrap
                            text: modelData.text
                            color: page.alpha(page.colors.ink, 0.85); font.pixelSize: 11
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                var id = modelData.facility !== "" ? modelData.facility : modelData.machineID
                                for (var i = 0; i < page.drawers.length; i++) {
                                    if (page.drawers[i].id === id) { page.opened = id; return }
                                }
                            }
                        }
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
            text: page.scene ? page.scene.note : ""
        }
    }
}
