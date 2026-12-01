import QtQuick

// A sidebar page's line icon, drawn in one colour (the Room's blue) so it needs no icon theme: the same glyphs
// on every desktop. `name` is the page the row opens.
Canvas {
    id: icon
    property string name
    property color color: "#5b9cff"
    implicitWidth: 16; implicitHeight: 16
    onNameChanged: requestPaint()
    onColorChanged: requestPaint()

    onPaint: {
        var c = getContext("2d")
        c.reset()
        c.scale(width / 16, height / 16)
        c.strokeStyle = icon.color
        c.fillStyle = icon.color
        c.lineWidth = 1.5
        c.lineCap = "round"
        c.lineJoin = "round"
        function line(points) {
            c.beginPath()
            c.moveTo(points[0], points[1])
            for (var i = 2; i < points.length; i += 2) c.lineTo(points[i], points[i + 1])
            c.stroke()
        }
        function box(x, y, w, h, r) {
            c.beginPath()
            c.moveTo(x + r, y); c.lineTo(x + w - r, y); c.arcTo(x + w, y, x + w, y + r, r)
            c.lineTo(x + w, y + h - r); c.arcTo(x + w, y + h, x + w - r, y + h, r)
            c.lineTo(x + r, y + h); c.arcTo(x, y + h, x, y + h - r, r)
            c.lineTo(x, y + r); c.arcTo(x, y, x + r, y, r)
            c.closePath()
            c.stroke()
        }
        function dot(x, y, r) { c.beginPath(); c.arc(x, y, r, 0, 2 * Math.PI); c.fill() }

        switch (name) {
        case "monitor":          // a heartbeat trace
            line([1, 8.5, 4.5, 8.5, 6.5, 3, 9.5, 13, 11.5, 8.5, 15, 8.5])
            break
        case "insights":         // a light bulb
            c.beginPath(); c.arc(8, 6.5, 4.2, 0.75 * Math.PI, 2.25 * Math.PI); c.stroke()
            line([5, 9.5, 6, 11, 10, 11, 11, 9.5])
            line([6.2, 13.6, 9.8, 13.6])
            break
        case "usage":            // rising bars
            line([2.5, 13.5, 2.5, 10]); line([6, 13.5, 6, 7.5]); line([9.5, 13.5, 9.5, 5]); line([13, 13.5, 13, 2.5])
            break
        case "performance":      // a gauge and its needle
            c.beginPath(); c.arc(8, 11, 6.5, Math.PI, 2 * Math.PI); c.stroke()
            line([8, 11, 11.2, 6.6])
            dot(8, 11, 1.3)
            break
        case "sessions":         // a log of lines
            box(1.5, 2.5, 13, 11, 2)
            line([4.5, 6, 11.5, 6]); line([4.5, 8.5, 11.5, 8.5]); line([4.5, 11, 8.5, 11])
            break
        case "lab":              // a flask
            line([6, 1.8, 10, 1.8])
            line([6.8, 2, 6.8, 6.5, 2.5, 13.2, 13.5, 13.2, 9.2, 6.5, 9.2, 2])
            line([4.6, 10, 11.4, 10])
            break
        case "room":             // a building with a door
            line([1.5, 7.5, 8, 2, 14.5, 7.5])
            line([3, 6.5, 3, 14, 13, 14, 13, 6.5])
            line([6.5, 14, 6.5, 10, 9.5, 10, 9.5, 14])
            break
        case "gizmo":            // Gizmo's android head
            line([8, 1.5, 8, 4])
            box(2.5, 4, 11, 9.5, 3)
            dot(6, 8.5, 1.2); dot(10, 8.5, 1.2)
            line([0.8, 7.5, 0.8, 10]); line([15.2, 7.5, 15.2, 10])
            break
        case "engines":          // stacked server units
            box(2, 2, 12, 5, 1.5); box(2, 9, 12, 5, 1.5)
            dot(5, 4.5, 0.9); dot(5, 11.5, 0.9)
            break
        case "search":           // a magnifying glass (the command palette)
            c.beginPath(); c.arc(6.8, 6.8, 4.6, 0, 2 * Math.PI); c.stroke()
            line([10.3, 10.3, 14.2, 14.2])
            break
        case "agents":           // a terminal window and its prompt
            box(1.5, 2.5, 13, 11, 2)
            line([4.5, 6, 6.8, 8, 4.5, 10]); line([8.5, 10.5, 11.5, 10.5])
            break
        case "setup":            // an agent box, a proxy and a server joined by a line
            box(1, 5.5, 4, 5, 1); box(6, 5.5, 4, 5, 1); box(11, 5.5, 4, 5, 1)
            line([5, 8, 6, 8]); line([10, 8, 11, 8])
            break
        case "models":           // a stack of three layers
            c.beginPath(); c.moveTo(8, 1.8); c.lineTo(14.2, 5); c.lineTo(8, 8.2); c.lineTo(1.8, 5); c.closePath(); c.stroke()
            line([1.8, 8.2, 8, 11.4, 14.2, 8.2]); line([1.8, 11.2, 8, 14.4, 14.2, 11.2])
            break
        case "welcome":          // a flag on its pole
            line([3.5, 14.5, 3.5, 1.8])
            c.beginPath(); c.moveTo(3.5, 2.5); c.lineTo(12.5, 2.5); c.lineTo(10.3, 5.8); c.lineTo(12.5, 9); c.lineTo(3.5, 9); c.stroke()
            break
        case "mesh":             // three machines, each joined to the others
            c.beginPath(); c.arc(8, 3.2, 2, 0, 2 * Math.PI); c.stroke()
            c.beginPath(); c.arc(3.2, 12, 2, 0, 2 * Math.PI); c.stroke()
            c.beginPath(); c.arc(12.8, 12, 2, 0, 2 * Math.PI); c.stroke()
            line([7, 5, 4.2, 10.2]); line([9, 5, 11.8, 10.2]); line([5.2, 12, 10.8, 12])
            break
        case "alerts":           // a bell
            c.beginPath(); c.moveTo(3.5, 11.5); c.lineTo(3.5, 7.5); c.arc(8, 7.5, 4.5, Math.PI, 0); c.lineTo(12.5, 11.5); c.closePath(); c.stroke()
            line([2.5, 11.5, 13.5, 11.5]); line([8, 1.5, 8, 3])
            dot(8, 13.8, 1.1)
            break
        case "machines":         // two screens joined by a line
            box(1, 2.5, 6, 5, 1); box(9, 8.5, 6, 5, 1)
            line([4, 7.5, 4, 11, 9, 11])
            break
        case "proxy":            // arrows passing both ways
            line([2, 5.5, 13, 5.5]); line([10.5, 3, 13, 5.5, 10.5, 8])
            line([14, 10.5, 3, 10.5]); line([5.5, 8, 3, 10.5, 5.5, 13])
            break
        case "about":            // an i in a circle
            c.beginPath(); c.arc(8, 8, 6.5, 0, 2 * Math.PI); c.stroke()
            dot(8, 5, 1); line([8, 7.5, 8, 11.5])
            break
        case "settings":         // a cog
            c.beginPath(); c.arc(8, 8, 2.3, 0, 2 * Math.PI); c.stroke()
            for (var i = 0; i < 8; i++) {
                var a = i * Math.PI / 4
                line([8 + Math.cos(a) * 4.6, 8 + Math.sin(a) * 4.6, 8 + Math.cos(a) * 6.6, 8 + Math.sin(a) * 6.6])
            }
            c.beginPath(); c.arc(8, 8, 4.6, 0, 2 * Math.PI); c.stroke()
            break
        }
    }
}
