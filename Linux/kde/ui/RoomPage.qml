import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// The machine room: every server as a room. Requests waiting for a slot stand in line at the door, the ones
// being answered sit at the desks, and tokens leave on the belt. The service says what there is to draw
// (`GET /room`); this page animates it, and only while it is the page showing.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    // The service's answer, and Gizmo's looks for the mechanic; null until they come.
    property var scene: null
    property var gizmo: null
    // Seconds since the page opened, for everything that moves.
    property real clock: 0

    function load() { backend.get("/room", function (answer) { page.scene = answer }) }
    onActiveChanged: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Component.onCompleted: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Timer { interval: 2000; running: page.active; repeat: true; onTriggered: page.load() }
    Timer { interval: 40; running: page.active; repeat: true; onTriggered: page.clock += 0.04 }

    property StableKeys floorKeys: StableKeys { values: page.scene ? page.scene.floors.map(function (f) { return f.id }) : [] }
    function floorWithId(id) { return page.scene ? page.scene.floors.find(function (f) { return String(f.id) === id }) : null }

    readonly property var colors: Format.gizmo
    function faint(alpha) { return Qt.rgba(palette.text.r, palette.text.g, palette.text.b, alpha) }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    // One server's room.
    component Room: Item {
        id: room
        property var info
        // When each finished request's parcel set off down the belt.
        property var leaving: []
        property int served: -1
        readonly property bool dark: info.state === "dark"
        width: 340; height: 236

        onInfoChanged: {
            var now = info.served === undefined ? -1 : info.served
            if (served >= 0 && now > served) {
                var fresh = leaving.filter(function (start) { return page.clock - start < 1.6 })
                for (var i = 0; i < Math.min(now - served, 4); i++) fresh.push(page.clock + i * 0.25)
                leaving = fresh
            }
            served = now
        }

        Canvas {
            id: canvas
            width: parent.width; height: 170
            readonly property real tick: page.clock
            onTickChanged: if (room.visible) requestPaint()
            Connections { target: room; function onInfoChanged() { canvas.requestPaint() } }

            function box(c, x, y, size, fill) {
                c.fillStyle = fill
                c.beginPath(); c.roundedRect(x - size / 2, y - size / 2, size, size, 2, 2); c.fill()
                c.strokeStyle = Qt.rgba(0, 0, 0, 0.25); c.lineWidth = 1
                c.beginPath(); c.moveTo(x - size / 2, y); c.lineTo(x + size / 2, y); c.stroke()
            }

            onPaint: {
                var c = getContext("2d"), info = room.info, t = page.clock
                c.reset()
                var left = 78, right = width - 78, top = 14, bottom = height - 24, floor = bottom - 14
                var working = info.state === "working", loading = info.state === "loading"
                var line = page.faint(room.dark ? 0.18 : 0.35)

                // The room: walls, a lit or unlit inside, and doors on both sides.
                c.fillStyle = working ? Qt.rgba(0.65, 0.55, 0.98, 0.10) : page.faint(room.dark ? 0.02 : 0.05)
                c.beginPath(); c.roundedRect(left, top, right - left, bottom - top, 8, 8); c.fill()
                c.strokeStyle = loading ? Qt.rgba(0.29, 0.64, 1, 0.45 + 0.4 * Math.sin(t * 4)) : line
                c.lineWidth = 1.5
                if (room.dark) c.setLineDash([4, 4])
                c.beginPath(); c.roundedRect(left, top, right - left, bottom - top, 8, 8); c.stroke()
                c.setLineDash([])
                c.fillStyle = palette.window
                c.fillRect(left - 2, floor - 26, 4, 30); c.fillRect(right - 2, floor - 26, 4, 30)

                // The ground outside, and the belt tokens leave on.
                c.strokeStyle = page.faint(0.18); c.lineWidth = 1
                c.beginPath(); c.moveTo(4, floor + 5); c.lineTo(left, floor + 5); c.stroke()
                c.strokeStyle = page.faint(0.3); c.lineWidth = 2
                c.beginPath(); c.moveTo(right, floor + 5); c.lineTo(width - 4, floor + 5); c.stroke()

                // Desks, four to a row; a busy one has a parcel being worked on.
                var desks = info.desks, perRow = Math.min(desks, 4), rows = Math.ceil(desks / 4)
                var gap = (right - left) / (perRow + 1)
                for (var i = 0; i < desks; i++) {
                    var dx = left + gap * (i % 4 + 1), dy = (rows === 1 ? floor - 22 : top + 44 + Math.floor(i / 4) * 52)
                    var busy = i < info.busy
                    c.fillStyle = busy ? page.colors.purple : page.faint(room.dark ? 0.08 : 0.16)
                    c.beginPath(); c.roundedRect(dx - 15, dy, 30, 6, 2, 2); c.fill()
                    c.fillRect(dx - 12, dy + 6, 3, 12); c.fillRect(dx + 9, dy + 6, 3, 12)
                    if (busy) {
                        box(c, dx, dy - 8 - Math.abs(Math.sin(t * 5 + i)) * 2, 13, page.colors.gold)
                        // The words being written rise off it.
                        for (var k = 0; k < 3; k++) {
                            var rise = (t * 0.9 + k / 3 + i * 0.17) % 1
                            c.fillStyle = Qt.rgba(0.29, 0.64, 1, 1 - rise)
                            c.beginPath(); c.arc(dx - 5 + k * 5, dy - 18 - rise * 14, 1.6, 0, Math.PI * 2); c.fill()
                        }
                    }
                }

                // The line at the door: one parcel a waiting request, the count when they don't all fit.
                var shown = Math.min(info.waiting, 4)
                for (var q = 0; q < shown; q++) {
                    var qx = left - 14 - q * 16 + Math.sin(t * 3 + q) * 1.2
                    box(c, qx, floor - 3, 12, page.colors.orange)
                }
                if (info.waiting > shown) {
                    c.fillStyle = page.colors.orange; c.font = "bold 11px sans-serif"; c.textAlign = "left"
                    c.fillText("+" + (info.waiting - shown), 4, floor - 16)
                }

                // Tokens on the belt: more of them, moving faster, the faster the server writes.
                if (info.flow > 0) {
                    var dots = Math.max(2, Math.min(7, Math.round(Math.log(info.flow + 1) * 1.4)))
                    var speed = 0.35 + Math.min(1.2, info.flow / 80), span = width - 6 - right
                    c.fillStyle = page.colors.blue
                    for (var d = 0; d < dots; d++) {
                        var along = (t * speed + d / dots) % 1
                        c.globalAlpha = Math.min(1, (1 - along) * 3)
                        c.beginPath(); c.arc(right + 2 + along * span, floor, 2.2, 0, Math.PI * 2); c.fill()
                    }
                    c.globalAlpha = 1
                }
                // A finished request leaves as a parcel.
                for (var p = 0; p < room.leaving.length; p++) {
                    var gone = (t - room.leaving[p]) / 1.4
                    if (gone < 0 || gone > 1) continue
                    c.globalAlpha = Math.min(1, (1 - gone) * 4)
                    box(c, right + 6 + gone * (width - 14 - right), floor - 3, 12, page.colors.green)
                    c.globalAlpha = 1
                }

                // Gizmo's wrench marks a room the Doctor has something to say about.
                if (info.trouble !== "") {
                    var wx = right - 16, wy = top + 16
                    c.fillStyle = page.colors.orange
                    c.beginPath(); c.arc(wx, wy, 10 + Math.sin(t * 4) * 0.8, 0, Math.PI * 2); c.fill()
                    c.fillStyle = "#ffffff"; c.font = "bold 13px sans-serif"; c.textAlign = "center"
                    c.fillText("!", wx, wy + 4.5)
                }
                if (room.dark) {
                    c.fillStyle = page.faint(0.4); c.font = "11px sans-serif"; c.textAlign = "center"
                    c.fillText("lights off", width / 2, top + (bottom - top) / 2)
                }
            }
        }
        Column {
            anchors { top: canvas.bottom; left: parent.left; right: parent.right; leftMargin: 8; rightMargin: 8 }
            spacing: 2
            Label {
                width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideMiddle
                text: room.info.model !== "" ? room.info.model : room.info.name; font.weight: Font.DemiBold
                opacity: room.dark ? 0.55 : 1
            }
            Label {
                width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; font.pixelSize: 11; opacity: 0.6
                text: (room.info.model !== "" ? room.info.name + " · " : "") + room.info.caption
            }
            Label {
                width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; font.pixelSize: 11
                color: page.colors.orange; text: room.info.trouble; visible: text !== ""
            }
        }
    }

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
            color: page.colors.night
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
                Label { text: "MACHINE ROOM"; color: page.colors.orange; font.pixelSize: 11; font.weight: Font.Bold }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; color: "#ffffff"; font.pixelSize: 15
                    text: page.scene ? "“" + page.scene.mechanic + "”"
                        : backend.connected ? "Opening the doors…" : "The Tokenmeter service isn't running, so there is nothing to show."
                }
            }
        }

        // Floors and rooms are kept across refreshes, so nothing starts over every two seconds.
        Repeater {
            model: page.floorKeys.keys
            Card {
                id: floorCard
                readonly property var floor: page.floorWithId(modelData) || ({ id: "", name: "", remote: false, rooms: [], trouble: "" })
                property StableKeys roomKeys: StableKeys { values: floorCard.floor.rooms.map(function (r) { return r.id }) }
                Layout.fillWidth: true
                Column {
                    width: parent.width; spacing: 10
                    RowLayout {
                        width: parent.width; spacing: 8
                        Label {
                            text: floorCard.floor.remote ? floorCard.floor.name : "This PC" + (floorCard.floor.name !== "" ? " · " + floorCard.floor.name : "")
                            font.bold: true
                        }
                        RemoteMark { visible: floorCard.floor.remote; from: floorCard.floor.name }
                        Item { Layout.fillWidth: true }
                        Label { text: floorCard.floor.trouble; visible: text !== ""; color: page.colors.orange; font.pixelSize: 12 }
                    }
                    Label {
                        visible: floorCard.floor.rooms.length === 0
                        text: "No server is set up here yet."; opacity: 0.6; font.pixelSize: 12
                    }
                    Flow {
                        width: parent.width; spacing: 8
                        Repeater {
                            model: floorCard.roomKeys.keys
                            Room {
                                readonly property var found: floorCard.floor.rooms.find(function (r) { return String(r.id) === modelData })
                                // A room that just closed keeps its last look until the repeater lets it go.
                                property var last: ({ id: "", name: "", model: "", state: "dark", desks: 1, busy: 0, waiting: 0, counted: false, flow: 0, caption: "", trouble: "" })
                                onFoundChanged: if (found) last = found
                                Component.onCompleted: if (found) last = found
                                info: last
                            }
                        }
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
            text: page.scene ? page.scene.note : ""
        }
    }
}
