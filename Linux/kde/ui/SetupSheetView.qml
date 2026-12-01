import QtQuick
import QtQuick.Controls
import "Format.js" as Format
import "Look"

// A picture of the Setup page or of a step of Welcome's tour, as App/SetupMap.swift lays it out (`SetupSheet`):
// boxes for the agent, the service, the proxies and the servers, solid violet lines for a request and its reply
// (passed on unchanged), dotted lines for the traces (numbers only), amber dashes for a line Tokenmeter isn't on.
// The sheet is laid out at a fixed size and scaled to the width it is given. It is drawn once per change: nothing
// moves, so it costs nothing while it shows.
Item {
    id: view
    // The sheet: { nodes, edges, width, height }.
    property var sheet: null
    readonly property real sheetWidth: sheet ? sheet.width : 900
    readonly property real s: Math.min(1.25, width / sheetWidth)
    readonly property var tones: Format.tones(Format.room.background)
    readonly property var room: Format.room

    implicitHeight: (sheet ? sheet.height : 0) * s + legend.height + 14

    function tone(name) {
        switch (name) {
        case "violet": return tones.violet
        case "blue": return tones.blue
        case "green": return tones.green
        case "amber": return tones.amber
        case "teal": return tones.teal
        case "ink": return room.ink
        default: return tones.grey
        }
    }
    function glyph(kind) {
        switch (kind) {
        case "agent": case "app": return "›_"
        case "service": return "◉"
        case "engineProxy": case "mcpProxy": return "⇄"
        case "server": return "▦"
        case "tool": return "⚒"
        default: return "·"
        }
    }

    onSheetChanged: lines.requestPaint()
    onSChanged: lines.requestPaint()

    // The lines, under the boxes.
    Canvas {
        id: lines
        width: view.sheetWidth * view.s
        height: (view.sheet ? view.sheet.height : 0) * view.s
        renderTarget: Canvas.Image
        onPaint: {
            var c = getContext("2d")
            c.reset()
            if (!view.sheet) return
            c.scale(view.s, view.s)
            var edges = view.sheet.edges
            function head(x, y, angle, colour, size) {
                c.fillStyle = colour
                c.beginPath()
                c.moveTo(x, y)
                c.lineTo(x - size * Math.cos(angle - 0.45), y - size * Math.sin(angle - 0.45))
                c.lineTo(x - size * Math.cos(angle + 0.45), y - size * Math.sin(angle + 0.45))
                c.closePath()
                c.fill()
            }
            for (var i = 0; i < edges.length; i++) {
                var e = edges[i], p = e.points, colour = view.tone(e.tone)
                c.globalAlpha = e.kind === "idle" ? 0.28 : e.dim ? 0.38 : 1
                if (p.length >= 4) {
                    c.strokeStyle = colour
                    c.lineCap = "round"; c.lineJoin = "round"
                    c.lineWidth = e.kind === "pipe" ? 3.2 : e.kind === "direct" ? 2.6 : e.kind === "idle" ? 3 : 1.8
                    c.setLineDash ? c.setLineDash(e.kind === "trace" ? [3, 5] : e.kind === "direct" ? [9, 6] : []) : null
                    c.beginPath()
                    c.moveTo(p[0], p[1])
                    for (var k = 2; k < p.length; k += 2) c.lineTo(p[k], p[k + 1])
                    c.stroke()
                    if (c.setLineDash) c.setLineDash([])
                    var n = p.length
                    var angle = Math.atan2(p[n - 1] - p[n - 3], p[n - 2] - p[n - 4])
                    head(p[n - 2], p[n - 1], angle, colour, e.kind === "trace" ? 7 : 9)
                    // A request and its reply: packets along the first stretch.
                    if (e.kind === "pipe" || e.kind === "idle") {
                        for (var t = 1; t <= 3; t++) {
                            var px = p[0] + (p[2] - p[0]) * t / 4, py = p[1] + (p[3] - p[1]) * t / 4
                            c.beginPath(); c.arc(px, py, 4.2, 0, 2 * Math.PI)
                            c.fillStyle = colour; c.fill()
                            c.lineWidth = 1.5; c.strokeStyle = view.room.background; c.stroke()
                        }
                    }
                }
                if (e.tag !== "") {
                    c.font = "11px 'DejaVu Sans Mono', monospace"
                    var w = c.measureText(e.tag).width + 12
                    c.fillStyle = view.room.field; c.strokeStyle = view.room.line; c.lineWidth = 1
                    c.beginPath()
                    c.roundedRect ? c.roundedRect(e.tagX - w / 2, e.tagY - 12, w, 17, 5, 5) : c.rect(e.tagX - w / 2, e.tagY - 12, w, 17)
                    c.fill(); c.stroke()
                    c.fillStyle = view.room.soft
                    c.textAlign = "center"
                    c.fillText(e.tag, e.tagX, e.tagY + 1)
                }
                if (e.label !== "") {
                    c.font = "600 11.5px sans-serif"
                    c.fillStyle = e.kind === "note" ? view.room.muted : colour
                    c.textAlign = e.labelAnchor === "start" ? "left" : "center"
                    c.fillText(e.label, e.labelX, e.labelY)
                }
            }
            c.globalAlpha = 1
        }
    }

    Repeater {
        model: view.sheet ? view.sheet.nodes : []
        Item {
            readonly property var n: modelData
            readonly property color ink: view.tone(n.tone)
            x: n.x * view.s; y: n.y * view.s
            width: n.width * view.s; height: n.height * view.s
            opacity: n.state === "dim" ? 0.45 : n.state === "ghost" ? 0.4 : 1
            objectName: "setupNode:" + n.id
            // The ring round the tour step's new piece.
            Rectangle {
                visible: n.state === "new"
                anchors.fill: parent; anchors.margins: -5
                radius: 16; color: "transparent"
                border.color: Qt.rgba(ink.r, ink.g, ink.b, 0.28); border.width: 6
            }
            Rectangle {
                anchors.fill: parent
                radius: 11
                color: n.state === "ghost" ? "transparent" : view.room.raised
                border.color: n.state === "new" ? ink : n.state === "ghost" ? view.room.faint : view.room.line
                border.width: n.state === "new" ? 2 : 1
            }
            // A ghost is dashed round: not there yet.
            Canvas {
                visible: n.state === "ghost"
                anchors.fill: parent
                onPaint: {
                    var c = getContext("2d"); c.reset()
                    c.strokeStyle = view.room.muted; c.lineWidth = 1.2
                    if (c.setLineDash) c.setLineDash([5, 4])
                    c.beginPath(); c.roundedRect ? c.roundedRect(1, 1, width - 2, height - 2, 11, 11) : c.rect(1, 1, width - 2, height - 2); c.stroke()
                }
            }
            Rectangle {
                id: chip
                x: 12 * view.s; y: 13 * view.s
                width: 26 * view.s; height: width; radius: 7 * view.s
                color: Qt.rgba(ink.r, ink.g, ink.b, 0.18)
                Label { anchors.centerIn: parent; text: view.glyph(n.kind); color: ink; font.pixelSize: Math.max(9, 13 * view.s); font.bold: true }
            }
            Label {
                x: 48 * view.s; y: 10 * view.s; width: parent.width - x - 8
                text: n.title; elide: Text.ElideRight; color: view.room.ink
                font.pixelSize: Math.max(10, 13.5 * view.s); font.weight: Font.DemiBold
            }
            Label {
                x: 48 * view.s; y: 29 * view.s; width: parent.width - x - 8
                text: n.detail; elide: Text.ElideRight; color: view.room.muted
                font.pixelSize: Math.max(9, 11.5 * view.s)
            }
            Rectangle {
                visible: n.port !== ""
                x: 12 * view.s; y: parent.height - 25 * view.s
                height: 18 * view.s; width: portText.implicitWidth + 14 * view.s; radius: 5
                color: view.room.field; border.color: view.room.line
                Label { id: portText; anchors.centerIn: parent; text: n.port; color: view.room.ink; font.family: "DejaVu Sans Mono"; font.pixelSize: Math.max(9, 11.5 * view.s) }
            }
            Rectangle {
                readonly property color badgeInk: view.tone(n.badgeTone)
                visible: n.badge !== ""
                anchors.right: parent.right; anchors.rightMargin: 10 * view.s
                y: parent.height - 25 * view.s
                height: 18 * view.s; width: badgeText.implicitWidth + 14 * view.s; radius: height / 2
                color: Qt.rgba(badgeInk.r, badgeInk.g, badgeInk.b, 0.16)
                Label { id: badgeText; anchors.centerIn: parent; text: n.badge; color: parent.badgeInk; font.pixelSize: Math.max(9, 10.5 * view.s); font.weight: Font.DemiBold }
            }
        }
    }

    // What the two kinds of line are.
    Row {
        id: legend
        y: (view.sheet ? view.sheet.height : 0) * view.s + 8
        spacing: 26
        Row {
            spacing: 8
            Rectangle { width: 26; height: 3; radius: 1.5; color: view.tones.violet; anchors.verticalCenter: parent.verticalCenter }
            Label { text: "your request and its reply, passed on unchanged"; color: view.room.muted; font.pixelSize: Look.px(11) }
        }
        Row {
            spacing: 8
            Row {
                anchors.verticalCenter: parent.verticalCenter; spacing: 4
                Repeater { model: 4; Rectangle { width: 3; height: 2; color: view.tones.blue } }
            }
            Label { text: "trace only: numbers and names, never contents"; color: view.room.muted; font.pixelSize: Look.px(11) }
        }
    }
}
