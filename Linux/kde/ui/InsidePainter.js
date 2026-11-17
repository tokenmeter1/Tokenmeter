.pragma library
.import "CampusPainter.js" as Campus

// Draws the inside of a building on a canvas: the room, its walls and their writing, the desks, the couriers
// on their errands, the vault, the prompt cache, the core and its cooler, the ways in and out, and Gizmo. It is
// the same drawing, stroke for stroke, as App/RoomInsidePainter.swift makes on the Mac, from the same room
// (`insides` in GET /room/campus), so a change to one belongs in the other.

var C = Campus.C

// The room's plan, in tiles: the same numbers as RoomInside on the Mac.
var aisle = 4.9, front = 7.5, inbound = 2.3, outbound = 11.3
var homes = [5.12, 7.27, 9.42], couriers = ["Bolt", "Pip", "Dot"]
var pace = 4.4, attention = 6.5, beltPace = 1.5, beltEnd = 14.9
var reach = { left: -10.9, right: 13, top: -3.1, bottom: 10.9 }

// The view a room fits into: the same arithmetic as CampusProjection(reach:width:height:inset:).
function projection(width, height, inset) {
    var across = reach.right - reach.left, down = reach.bottom - reach.top
    var tile = Math.max(Campus.least, Math.min((width - inset * 2) / across, (height - inset * 2) / down))
    return { tile: tile, originX: (width - across * tile) / 2 - reach.left * tile,
             originY: (height - down * tile) / 2 - reach.top * tile }
}

function pathLength(path) {
    var total = 0
    for (var i = 1; i < path.length; i++) total += Math.sqrt(Math.pow(path[i].x - path[i - 1].x, 2) + Math.pow(path[i].y - path[i - 1].y, 2))
    return total
}
function along(path, distance) {
    var left = distance
    for (var i = 0; i < path.length - 1; i++) {
        var a = path[i], b = path[i + 1]
        var span = Math.sqrt(Math.pow(b.x - a.x, 2) + Math.pow(b.y - a.y, 2))
        if (left <= span || i === path.length - 2) {
            var share = span > 0 ? Math.min(1, Math.max(0, left / span)) : 0
            return [a.x + (b.x - a.x) * share, a.y + (b.y - a.y) * share]
        }
        left -= span
    }
    return [path[path.length - 1].x, path[path.length - 1].y]
}

// MARK: What stands where at a moment

// The desk Gizmo stands at: the one the user sent it to, else each busy desk in turn.
function focus(room, clock, pinned) {
    if (pinned !== undefined && pinned !== null && pinned >= 0 && pinned < room.stations.length) return pinned
    var busy = []
    for (var i = 0; i < room.stations.length; i++) if (room.stations[i].busy) busy.push(room.stations[i].index)
    if (!room.visible || busy.length === 0) return 0
    return busy[Math.floor(Math.max(0, clock) / attention) % busy.length]
}

function post(room, index) {
    if (!room.visible || index < 0 || index >= room.stations.length) return [6.3, aisle + 0.2]
    var s = room.stations[index]
    return [s.x + 1.72, aisle + (s.y > aisle ? 0.22 : -0.22)]
}

// Where Gizmo is: at its desk, or on the way there from the one before.
function guide(room, clock, pinned) {
    var hasPin = pinned !== undefined && pinned !== null && pinned >= 0
    var goal = post(room, focus(room, clock, pinned))
    if (hasPin || clock < attention) return { x: goal[0], y: goal[1], walking: false, facing: 1 }
    var from = post(room, focus(room, clock - attention, null))
    var span = Math.sqrt(Math.pow(goal[0] - from[0], 2) + Math.pow(goal[1] - from[1], 2))
    var walked = (clock % attention) * 2.3
    if (span <= 0.03 || walked >= span) return { x: goal[0], y: goal[1], walking: false, facing: 1 }
    var share = walked / span
    return { x: from[0] + (goal[0] - from[0]) * share, y: from[1] + (goal[1] - from[1]) * share, walking: true,
             facing: (goal[0] - from[0]) - (goal[1] - from[1]) >= 0 ? 1 : -1 }
}

// Where a courier is so many seconds into an errand.
function place(trip, elapsed) {
    var left = elapsed
    for (var i = 0; i < trip.legs.length; i++) {
        var leg = trip.legs[i], walk = pathLength(leg.path) / pace
        if (left < walk) {
            var spot = along(leg.path, left * pace)
            return { x: spot[0], y: spot[1], carry: leg.carry, walking: true, sparks: false, doing: leg.doing }
        }
        left -= walk
        if (left < leg.pause && leg.path.length > 0) {
            var end = leg.path[leg.path.length - 1]
            return { x: end.x, y: end.y, carry: leg.carry, walking: false, sparks: leg.sparks, doing: leg.doing }
        }
        left -= leg.pause
    }
    return { x: homes[trip.courier], y: front, carry: "", walking: false, sparks: false, doing: "" }
}

// The errand a courier is on at a moment, if any.
function errand(room, courier, now) {
    for (var i = room.trips.length - 1; i >= 0; i--) {
        var trip = room.trips[i]
        if (trip.courier === courier && now >= trip.start && now < trip.start + trip.length) return trip
    }
    return null
}

// A desk as it is drawn at a moment: "writing", "idle", "awaiting", "ready" or "hidden".
function state(room, station, now) {
    if (!room.visible) return "hidden"
    var ship = false, deliver = false
    for (var i = 0; i < room.trips.length; i++) {
        var trip = room.trips[i]
        if (trip.station !== station || now < trip.start || now >= trip.start + trip.handover) continue
        if (trip.kind === "ship") ship = true; else if (trip.kind === "deliver") deliver = true
    }
    if (ship) return "ready"
    if (deliver) return "awaiting"
    return room.stations[station].busy ? "writing" : "idle"
}

// What a point in the view is over: the last thing drawn there.
function hitAt(hits, x, y) {
    for (var i = hits.length - 1; i >= 0; i--) {
        var h = hits[i]
        if (x >= h.x0 && x <= h.x1 && y >= h.y0 && y <= h.y1) return h
    }
    return null
}

// About how wide a line of writing is: the same estimate as the Mac's painter, so both fit a plaque alike.
function textWidth(words, size, face) {
    return words.length * size * (face === "title" ? 0.64 : face === "bold" ? 0.56 : 0.53)
}

function channels(hex) { return [parseInt(hex.substr(1, 2), 16), parseInt(hex.substr(3, 2), 16), parseInt(hex.substr(5, 2), 16)] }
function blend(a, b, share) {
    var t = Math.max(0, Math.min(1, share))
    return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
}
function css(p) { return "rgb(" + Math.round(p[0]) + "," + Math.round(p[1]) + "," + Math.round(p[2]) + ")" }

// MARK: The painter

// Paints the room and returns what can be hovered, in the order it was drawn. `now` is seconds since 1970, for
// the errands; `clock` is the page's own, for everything that only loops.
function paint(c, room, view, clock, now, pinned) {
    var U = view.tile, hits = []
    var rgba = Campus.rgba, mix = Campus.mix, white = Campus.white, black = Campus.black

    function P(x, y, z) { return Campus.point(view, x, y, z) }
    function poly(points, fill, stroke, width, dash) {
        c.beginPath()
        for (var i = 0; i < points.length; i++) {
            if (i === 0) c.moveTo(points[i][0], points[i][1]); else c.lineTo(points[i][0], points[i][1])
        }
        c.closePath()
        if (fill) { c.fillStyle = fill; c.fill() }
        if (stroke) {
            c.strokeStyle = stroke; c.lineWidth = width || 1
            if (dash) c.setLineDash(dash)
            c.stroke()
            if (dash) c.setLineDash([])
        }
    }
    function line(points, stroke, width, dash) {
        c.beginPath()
        for (var i = 0; i < points.length; i++) {
            if (i === 0) c.moveTo(points[i][0], points[i][1]); else c.lineTo(points[i][0], points[i][1])
        }
        c.strokeStyle = stroke; c.lineWidth = width; c.lineCap = "round"
        if (dash) c.setLineDash(dash)
        c.stroke()
        if (dash) c.setLineDash([])
        c.lineCap = "butt"
    }
    function seg(points, stroke, width, dash) {
        var found = []
        for (var i = 0; i < points.length; i++) found.push(P(points[i][0], points[i][1], points[i][2] || 0))
        line(found, stroke, width, dash)
    }
    function oval(p, rx, ry, fill, stroke, width) {
        c.save(); c.translate(p[0], p[1]); c.scale(1, ry / rx)
        c.beginPath(); c.arc(0, 0, rx, 0, Math.PI * 2, false); c.closePath()
        c.restore()
        if (fill) { c.fillStyle = fill; c.fill() }
        if (stroke) { c.strokeStyle = stroke; c.lineWidth = width || 1; c.stroke() }
    }
    function dot(p, radius, fill) {
        c.beginPath(); c.arc(p[0], p[1], radius, 0, Math.PI * 2, false); c.closePath()
        c.fillStyle = fill; c.fill()
    }
    function glow(p, radius, hex, opacity) {
        if (opacity <= 0.005 || radius <= 0.5) return
        var g = c.createRadialGradient(p[0], p[1], 0, p[0], p[1], radius)
        g.addColorStop(0, rgba(hex, opacity)); g.addColorStop(1, rgba(hex, 0))
        c.beginPath(); c.arc(p[0], p[1], radius, 0, Math.PI * 2, false); c.closePath()
        c.fillStyle = g; c.fill()
    }
    function box(x, y, w, d, z, h, top, left, right, stroke) {
        poly([P(x, y + d, z), P(x + w, y + d, z), P(x + w, y + d, z + h), P(x, y + d, z + h)], left, stroke)
        poly([P(x + w, y, z), P(x + w, y + d, z), P(x + w, y + d, z + h), P(x + w, y, z + h)], right, stroke)
        poly([P(x, y, z + h), P(x + w, y, z + h), P(x + w, y + d, z + h), P(x, y + d, z + h)], top, stroke)
    }
    function wallLeft(b, u0, u1, v0, v1) {
        return [P(b.x + u0 * b.w, b.y + b.d, v0 * b.h), P(b.x + u1 * b.w, b.y + b.d, v0 * b.h),
                P(b.x + u1 * b.w, b.y + b.d, v1 * b.h), P(b.x + u0 * b.w, b.y + b.d, v1 * b.h)]
    }
    function quad(x, y, w, d, fill, stroke) { poly([P(x, y), P(x + w, y), P(x + w, y + d), P(x, y + d)], fill, stroke) }
    // A rectangle in the view with rounded corners, as a polygon, as the Mac's painter makes it.
    function rounded(x, y, w, h, r) {
        var corners = [[x + w - r, y + r, -Math.PI / 2], [x + w - r, y + h - r, 0], [x + r, y + h - r, Math.PI / 2],
                       [x + r, y + r, Math.PI]], points = []
        for (var i = 0; i < 4; i++) for (var step = 0; step <= 4; step++) {
            var angle = corners[i][2] + step / 4 * Math.PI / 2
            points.push([corners[i][0] + Math.cos(angle) * r, corners[i][1] + Math.sin(angle) * r])
        }
        return points
    }
    function rect(x, y, w, h, fill) { poly([[x, y], [x + w, y], [x + w, y + h], [x, y + h]], fill) }
    // A crate: a parcel a courier carries or a belt moves, with tape across it once it is sealed.
    function crate(x, y, z, hex, size, tape) {
        box(x - size / 2, y - size / 2, size, size, z, size * 0.8, hex, mix(hex, C.background, 0.3), mix(hex, C.background, 0.5))
        if (tape) {
            var top = z + size * 0.8
            poly([P(x - size * 0.1, y - size / 2, top), P(x + size * 0.1, y - size / 2, top),
                  P(x + size * 0.1, y + size / 2, top), P(x - size * 0.1, y + size / 2, top)], tape)
        }
        glow(P(x, y, z + size / 2), U * 0.55, hex, 0.25)
    }
    function hit(id, tip, title, sub, b) {
        var found = Campus.bounds(view, b, 0)
        hits.push({ id: id, tip: tip, title: title, sub: sub, x0: found[0], y0: found[1], x1: found[2], y1: found[3] })
    }
    function fontOf(size, face) {
        return (face === "title" ? "bold " : face === "bold" ? "600 " : "500 ") + size.toFixed(2) + "px sans-serif"
    }
    // Writing on a wall: it leans with the wall, down to the right on the back wall and up on the left one.
    function wallText(x, y, z, words, size, face, colour, left) {
        var p = P(x, y, z)
        c.save()
        c.transform(1, left ? -0.5 : 0.5, 0, 1, p[0], p[1])
        c.font = fontOf(size, face); c.fillStyle = colour; c.textAlign = "left"; c.textBaseline = "alphabetic"
        c.fillText(words, 0, 0)
        c.restore()
    }
    // A plaque on the left wall: a quiet heading and a figure, shrunk to fit when the figure is long.
    function plaque(y0, z0, head, body, hex, most) {
        var size = U * 0.22
        var wide = (Math.max(textWidth(body, size, "bold"), textWidth(head, size * 0.84, "title")) + U * 0.5) / U
        if (wide > most) { size *= most / wide; wide = most }
        poly([P(0, y0, z0), P(0, y0 - wide, z0), P(0, y0 - wide, z0 + 0.76), P(0, y0, z0 + 0.76)], "#0B111E", rgba(hex, 0.45))
        wallText(0, y0 - 0.25, z0 + 0.47, head, size * 0.84, "title", C.muted, true)
        wallText(0, y0 - 0.25, z0 + 0.15, body, size, "bold", C.ink, true)
    }

    var on = room.online, i, x, y
    var states = []
    for (i = 0; i < room.stations.length; i++) states.push(state(room, room.stations[i].index, now))
    var focused = focus(room, clock, pinned), giz = guide(room, clock, pinned)
    var places = [], collecting = false
    for (i = 0; i < homes.length; i++) {
        var trip = errand(room, i, now)
        var where = trip ? place(trip, now - trip.start) : { x: homes[i], y: front, carry: "", walking: false, sparks: false, doing: "" }
        places.push(where)
        if (where.sparks) collecting = true
    }

    // The floor, its grid and the lanes painted on it.
    box(0, 0, 12, 8, -0.3, 0.3, "#18223B", "#111A2E", "#0D1525", rgba(C.violet, 0.25))
    for (x = 1; x < 12; x++) seg([[x, 0], [x, 8]], white(0.03), 1)
    for (y = 1; y < 8; y++) seg([[0, y], [12, y]], white(0.03), 1)
    quad(0.2, aisle - 0.4, 11.8, 0.8, "#212D49")
    quad(1.9, aisle + 0.4, 0.8, 7.6 - aisle, "#212D49")
    quad(1.55, 1.5, 0.6, aisle - 1.9, "#212D49")
    quad(1.53, 1.75, 0.64, 0.6, rgba(C.blue, 0.07), rgba(C.blue, 0.45))
    for (y = aisle - 0.9; y > 2.6; y -= 0.8) seg([[1.67, y + 0.15], [1.85, y], [2.03, y + 0.15]], rgba(C.blue, 0.3), 1.5)
    var drift = (clock * 0.5) % 1.4
    for (x = 1; x < 11.5; x += 1.4) {
        seg([[x + drift - 0.15, aisle - 0.18], [x + drift, aisle], [x + drift - 0.15, aisle + 0.18]], rgba(C.blue, 0.22), 1.5)
    }
    for (y = 7.5; y > aisle + 0.7; y -= 0.9) seg([[2.12, y + 0.15], [2.3, y], [2.48, y + 0.15]], rgba(C.amber, 0.3), 1.5)
    for (i = 0; i < homes.length; i++) quad(homes[i] - 0.32, front - 0.3, 0.64, 0.6, rgba(C.blue, 0.07), rgba(C.blue, 0.4))

    // The conduits from the vault to each desk: light runs along one while its desk writes.
    seg([[11.6, 0.95], [11.6, 2.7], [3.1, 2.7]], rgba(C.violet, 0.3), 3)
    for (i = 0; i < room.stations.length; i++) {
        var st = room.stations[i]
        seg([[st.x + 0.79, 2.7], [st.x + 0.79, st.y]], rgba(C.violet, 0.3), 2)
        if (states[i] !== "writing") continue
        // Down from the vault, along the wall and out to the desk: as many dots, as fast, as the desk's share
        // of the tokens a second calls for.
        var feedDots = Math.max(1, room.feedDots || 1), feedSpeed = room.feedSpeed || 3
        var across = 11.6 - st.x - 0.79, whole = 1.75 + across + st.y - 2.7
        for (var bead = 0; bead < feedDots; bead++) {
            var run = (clock * feedSpeed + st.index + bead * whole / feedDots) % whole
            var spot = run < 1.75 ? P(11.6, 0.95 + run, 0.03)
                : run < 1.75 + across ? P(11.6 - (run - 1.75), 2.7, 0.03)
                : P(st.x + 0.79, 2.7 + run - 1.75 - across, 0.03)
            var fade = Math.min(1, run * 2.5, (whole - run) * 2.5)
            glow(spot, U * 0.3, C.violet, 0.7 * fade)
            dot(spot, 1.7, rgba("#D9CEFF", 0.9 * fade))
        }
    }

    // The two walls, and what is written on them.
    poly([P(0, 0, 0), P(12, 0, 0), P(12, 0, 3), P(0, 0, 3)], "#172038", rgba(C.violet, 0.2))
    poly([P(0, 0, 0), P(0, 8, 0), P(0, 8, 3), P(0, 0, 3)], "#1D2844", rgba(C.violet, 0.2))
    poly([P(0, 0, 2.8), P(12, 0, 2.8), P(12, 0, 3), P(0, 0, 3)], "#222E4D")
    poly([P(0, 0, 2.8), P(0, 8, 2.8), P(0, 8, 3), P(0, 0, 3)], "#283558")
    poly([P(0.45, 0, 1.25), P(5.45, 0, 1.25), P(5.45, 0, 2.6), P(0.45, 0, 2.6)], "#0B111E", rgba(C.blue, 0.4))
    var sizes = [0.34, 0.24, 0.19], faces = ["title", "bold", "plain"], heights = [2.2, 1.82, 1.5]
    var colours = [C.ink, Campus.tone(room.boardTone), C.muted]
    for (i = 0; i < Math.min(3, room.board.length); i++) {
        // A long name is written smaller rather than run off the board.
        var fit = Math.min(1, 4.5 * U / Math.max(1, textWidth(room.board[i], U * sizes[i], faces[i])))
        wallText(0.7, 0, heights[i], room.board[i], U * sizes[i] * fit, faces[i], colours[i], false)
    }
    plaque(7.7, 1.95, "CONCURRENCY", room.concurrency, C.green, 3.6)
    plaque(3.85, 1.95, "PROMPT CACHE", room.cache, C.blue, 3.6)
    poly([P(6.3, 0, 2.02), P(11.5, 0, 2.02), P(11.5, 0, 2.72), P(6.3, 0, 2.72)], "#0B111E", rgba(C.violet, 0.35))
    wallText(6.45, 0, 2.52, "TOKENS A SECOND · LAST 10 MIN", U * 0.15, "bold", C.muted, false)
    if (on && room.spark.length > 1) {
        var step = 4.88 / (room.spark.length - 1), trace = []
        for (i = 0; i < room.spark.length; i++) trace.push(P(6.45 + i * step, 0, 2.08 + 0.3 * room.spark[i]))
        line(trace, C.violet, 1.8)
    } else {
        wallText(6.45, 0, 2.2, room.sparkNote, U * 0.15, "plain", rgba(C.muted, 0.7), false)
    }

    // MARK: Equipment

    var casing = ["#2A3757", "#202B47", "#19223A"]
    function cooler() {
        var b = { x: 0.3, y: 5.6, w: 0.9, d: 0.6, h: 1 }, accent = room.hot ? C.amber : C.blue
        box(b.x, b.y, b.w, b.d, 0, b.h, casing[0], casing[1], casing[2], rgba(accent, 0.35))
        for (var vent = 0; vent < 4; vent++) poly(wallLeft(b, 0.15, 0.85, 0.15 + vent * 0.2, 0.24 + vent * 0.2), black(0.35))
        var hub = P(0.75, 5.9, 1), rx = U * 0.36
        oval(hub, rx, rx / 2, "#0C1322", rgba(accent, 0.7), 1.3)
        if (room.online) {
            var turn = clock * (room.hot ? 6 : 2)
            for (var blade = 0; blade < 3; blade++) {
                var angle = turn + blade * 2.094
                line([hub, [hub[0] + Math.cos(angle) * rx * 0.85, hub[1] + Math.sin(angle) * rx * 0.42]], rgba(C.ink, 0.6), 1.8)
            }
        }
        hit("cool", "cool", "", "", b)
    }
    function rack(index) {
        var b = { x: 6.25 + index * 1.3, y: 0.15, w: 1.1, d: 0.75, h: 1.9 }
        box(b.x, b.y, b.w, b.d, 0, b.h, casing[0], casing[1], casing[2], rgba(C.blue, 0.25))
        var lit = room.online ? Math.round(room.vault * 28) : 0
        for (var row = 0; row < 7; row++) {
            var light = index * 7 + row
            poly(wallLeft(b, 0.14, 0.86, 0.1 + row * 0.12, 0.16 + row * 0.12),
                 light < lit ? rgba(C.blue, 0.55 + 0.25 * Math.sin(clock * 1.5 + light)) : white(0.06))
        }
        if (index === 0) hit("vault", "vault", "", "", { x: 6.25, y: 0.15, w: 5, d: 0.75, h: 1.9 })
    }
    function shelves() {
        var fill = room.online ? room.cacheFill : 0, ground = channels(C.background)
        box(0.08, 0.5, 0.62, 3.1, 0, 0.95, "#34415F", "#2B3653", "#232D48", rgba(C.blue, 0.25))
        box(0.7, 0.5, 0.62, 3.1, 0, 0.42, "#34415F", "#2B3653", "#232D48", rgba(C.blue, 0.25))
        for (var row = 1; row >= 0; row--) {
            for (var column = 0; column < 6; column++) {
                var module = row * 6 + column
                var full = Math.min(1, Math.max(0, fill * 12 - module)), size = 0.16 + 0.22 * full
                var hot = collecting && full > 0 ? 0.5 + 0.5 * Math.sin(clock * 14 + module) : 0
                var top = blend(blend(channels("#2F7BD6"), channels("#CDEEFF"), module / 11), [255, 255, 255], hot * 0.6)
                var sx = row === 1 ? 0.39 : 1.01, sz = row === 1 ? 0.95 : 0.42, sy = 0.8 + column * 0.49
                box(sx - size / 2, sy - size / 2, size, size, sz, size * 0.85, full > 0 ? css(top) : "#2A3552",
                    full > 0 ? css(blend(top, ground, 0.35)) : "#232D48", full > 0 ? css(blend(top, ground, 0.55)) : "#1C2540")
                if (full > 0) {
                    glow(P(sx, sy, sz + 0.15), U * (0.3 + 0.35 * full), C.blue,
                         (0.14 + 0.26 * module / 11) * (full < 1 ? 0.65 + 0.35 * Math.sin(clock * 4) : 1))
                }
            }
        }
        hit("cache", "cache", "", "", { x: 0.08, y: 0.5, w: 1.24, d: 3.1, h: 1.3 })
    }
    function core() {
        var hex = room.hot ? C.amber : C.violet, active = room.online && room.coreActive
        box(0.3, 6.3, 1.3, 1.3, 0, 0.3, casing[0], casing[1], casing[2], rgba(hex, 0.4))
        for (var ring = 0; ring < 6; ring++) {
            var radius = U * (0.52 - 0.02 * ring), light = active ? 0.3 + 0.25 * Math.sin(clock * 2.2 - ring * 0.6) : 0.08
            oval(P(0.95, 6.95, 0.4 + ring * 0.22), radius, radius / 2, rgba(hex, light * 0.5), rgba(hex, Math.min(1, light + 0.25)), 1.5)
        }
        if (active) glow(P(0.95, 6.95, 1), U * 1.5, hex, 0.2)
        hit("core", "core", "", "", { x: 0.3, y: 6.3, w: 1.3, d: 1.3, h: 1.7 })
    }
    var belt = ["#263250", "#1B2540", "#151D33"], gatePost = ["#44547A", "#36435F", "#2B3653"]
    function wayIn() {
        box(1.95, 8, 0.7, 4.9, -0.3, 0.42, belt[0], belt[1], belt[2], rgba(C.amber, 0.3))
        var slide = (clock * 0.25) % 0.5
        for (var by = 8.3; by < 12.8; by += 0.5) seg([[2.05, by + 0.5 - slide, 0.12], [2.55, by + 0.5 - slide, 0.12]], white(0.07), 1)
        var posts = [1.85, 2.75]
        for (var k = 0; k < 2; k++) box(posts[k] - 0.06, 7.94, 0.12, 0.12, 0, 1.25, gatePost[0], gatePost[1], gatePost[2])
        box(1.79, 7.94, 1.08, 0.12, 1.25, 0.14, C.amber, mix(C.amber, C.background, 0.3), mix(C.amber, C.background, 0.5))
        hit("in", "in", "", "", { x: 1.79, y: 7.94, w: 1.08, d: 0.12, h: 1.4 })
    }
    function wayOut() {
        box(11.1, aisle - 0.35, 0.9, 0.7, 0, 0.12, belt[0], belt[1], belt[2])
        box(12, aisle - 0.35, 2.9, 0.7, -0.3, 0.42, belt[0], belt[1], belt[2], rgba(C.green, 0.3))
        var slide = (clock * 0.75) % 0.5, k
        for (var bx = 11.2; bx < 14.8; bx += 0.5) seg([[bx + slide, aisle - 0.27, 0.12], [bx + slide, aisle + 0.27, 0.12]], white(0.07), 1)
        for (k = 0; k < room.streamDots; k++) {
            var run = (clock * room.streamSpeed + k * 3.6 / room.streamDots) % 3.6
            var p = P(11.2 + run, aisle - 0.28, 0.16), fade = Math.min(1, run * 2, (3.6 - run) * 1.5)
            glow(p, U * 0.2, C.blue, 0.5 * fade)
            dot(p, 1.6, rgba("#D6EEFF", fade))
        }
        for (k = 0; k < room.belt.length; k++) {
            if (now < room.belt[k]) continue
            var ride = outbound + (now - room.belt[k]) * beltPace
            if (ride < beltEnd) crate(ride, aisle, 0.12, C.green, 0.3, white(0.75))
        }
        var posts = [aisle - 0.45, aisle + 0.45]
        for (k = 0; k < 2; k++) box(11.94, posts[k] - 0.06, 0.12, 0.12, 0, 1.25, gatePost[0], gatePost[1], gatePost[2])
        box(11.94, aisle - 0.51, 0.12, 1.08, 1.25, 0.14, C.green, mix(C.green, C.background, 0.3), mix(C.green, C.background, 0.5))
        hit("out", "out", "", "", { x: 11.1, y: aisle - 0.51, w: 1.1, d: 1.08, h: 1.4 })
    }

    // MARK: Desks, couriers and Gizmo

    function desk(s, how, isFocused) {
        var hex = how === "writing" ? C.violet : how === "ready" ? C.green : null, visible = room.visible
        var b = { x: s.x, y: s.y, w: 1.5, d: 0.8, h: 0.5 }
        quad(s.x + 0.4, s.spot - 0.3, 0.7, 0.6, null, rgba(hex || C.grey, 0.35))
        box(b.x, b.y, b.w, b.d, 0, b.h, hex ? mix("#2B3654", hex, 0.22) : "#2B3654", "#252F4B", "#1D2641",
            rgba(hex || C.grey, isFocused ? 0.95 : 0.4))
        poly(wallLeft(b, 0.05, 0.95, 0.58, 0.8), hex ? rgba(hex, 0.9) : rgba(visible ? C.green : C.grey, 0.28))
        box(s.x + 0.48, s.y + 0.06, 0.62, 0.1, 0.5, 0.58, hex ? mix("#36435F", hex, 0.55) : "#323E5B",
            hex ? mix("#2D3855", hex, 0.8) : "#2A3552", hex ? mix("#242E48", hex, 0.5) : "#222C46")
        var screen = P(s.x + 0.79, s.y + 0.16, 0.8)
        if (hex) glow(screen, U * 1.1, hex, 0.26)
        else dot(screen, 2.2, rgba(visible ? C.green : C.muted, 0.5 + 0.3 * Math.sin(clock * 1.2 + s.index)))
        var outX = s.x + 1.24, outY = s.y + 0.5
        if (how === "ready") {
            crate(outX, outY, 0.5, C.green, 0.34, white(0.75))
        } else if (how === "writing") {
            // The answer being written: an open crate, drawn half full, since how far along it is isn't reported.
            var size = 0.34, tall = 0.27, level = 0.5 + tall * 0.5
            box(outX - size / 2, outY - size / 2, size, size, 0.5, tall, "#161D30", "#53607F", "#444F6C")
            poly([P(outX - size / 2, outY - size / 2, level), P(outX + size / 2, outY - size / 2, level),
                  P(outX + size / 2, outY + size / 2, level), P(outX - size / 2, outY + size / 2, level)], rgba(C.violet, 0.9))
            for (var spark = 0; spark < 3; spark++) {
                var share = (clock * (room.feedSpeed || 3) * 0.43 + spark / 3) % 1
                dot(P(s.x + 0.79 + (outX - s.x - 0.79) * share, s.y + 0.16 + (outY - s.y - 0.16) * share,
                      0.85 + 0.3 * Math.sin(share * Math.PI)), 1.9, rgba("#D9CEFF", 0.95))
            }
        }
        hit("slot" + s.index, how === "writing" ? "busy" : how, "Slot " + (s.index + 1), "", { x: s.x, y: s.y, w: 1.5, d: 0.8, h: 1.1 })
    }
    function courier(index, at) {
        var foot = P(at.x, at.y), s = U * 0.62, fx = foot[0], fy = foot[1]
        var stride = at.walking ? Math.sin(clock * 11 + index) : 0
        oval(foot, s * 0.25, s * 0.1, black(0.35))
        line([[fx - s * 0.09, fy - s * 0.28], [fx - s * 0.09 + stride * s * 0.1, fy - s * 0.03]], "#8E9AB8", s * 0.11)
        line([[fx + s * 0.09, fy - s * 0.28], [fx + s * 0.09 - stride * s * 0.1, fy - s * 0.03]], "#8E9AB8", s * 0.11)
        poly(rounded(fx - s * 0.22, fy - s * 0.66, s * 0.44, s * 0.42, s * 0.12), "#C9D2EA")
        rect(fx - s * 0.22, fy - s * 0.49, s * 0.44, s * 0.09, at.carry === "" ? C.grey : at.carry === "green" ? C.green : C.amber)
        var dome = []
        for (var step = 0; step <= 8; step++) {
            var angle = Math.PI + step / 8 * Math.PI
            dome.push([fx + Math.cos(angle) * s * 0.2, fy - s * 0.72 + Math.sin(angle) * s * 0.2])
        }
        dome.push([fx + s * 0.2, fy - s * 0.64]); dome.push([fx - s * 0.2, fy - s * 0.64])
        poly(dome, "#E3E8F7")
        poly(rounded(fx - s * 0.14, fy - s * 0.82, s * 0.28, s * 0.11, s * 0.05), "#121829")
        rect(fx - s * 0.1, fy - s * 0.79, s * 0.2, s * 0.04, C.blue)
        if (at.carry !== "") {
            crate(at.x, at.y, 0.72, at.carry === "green" ? C.green : C.amber, 0.3,
                  at.carry === "green" ? white(0.75) : at.carry === "blue" ? C.blue : null)
        }
        if (at.sparks) {
            // The stored part of the prompt coming off the shelves.
            var modules = Math.max(1, Math.ceil(room.cacheFill * 12))
            for (var spark = 0; spark < 6; spark++) {
                var module = (spark * 5 + index) % modules, share = (clock * 1.5 + spark / 6) % 1
                var fromX = module < 6 ? 1.01 : 0.39, fromY = 0.8 + (module % 6) * 0.49, fromZ = module < 6 ? 0.6 : 1.15
                var p = P(fromX + (at.x - fromX) * share, fromY + (at.y - fromY) * share,
                          fromZ + (0.95 - fromZ) * share + 0.4 * Math.sin(share * Math.PI))
                glow(p, U * 0.24, C.blue, 0.6)
                dot(p, 1.9, "#E4F4FF")
            }
        }
        hits.push({ id: "courier" + index, tip: "courier", title: "Courier " + couriers[index], sub: at.doing,
                    x0: fx - s * 0.45, y0: fy - s * 1.55, x1: fx + s * 0.45, y1: fy + 5 })
    }
    // Gizmo as an android: it walks to what it explains and stands there.
    function gizmo(g, size) {
        var foot = P(g.x, g.y), s = U * size, gx = foot[0], gy = foot[1]
        var stride = g.walking ? Math.sin(clock * 9) : 0
        var bob = g.walking ? Math.abs(stride) * s * 0.03 : Math.sin(clock * 1.6) * s * 0.012
        oval(foot, s * 0.22, s * 0.09, black(0.35))
        var limb = "#AEB8D4"
        line([[gx - s * 0.08, gy - s * 0.3], [gx - s * 0.08 + stride * s * 0.09, gy - s * 0.02]], limb, s * 0.085)
        line([[gx + s * 0.08, gy - s * 0.3], [gx + s * 0.08 - stride * s * 0.09, gy - s * 0.02]], limb, s * 0.085)
        line([[gx - s * 0.2, gy - s * 0.56 - bob], [gx - s * 0.25 - stride * s * 0.05, gy - s * 0.36 - bob]], limb, s * 0.07)
        line([[gx + s * 0.2, gy - s * 0.56 - bob], [gx + s * 0.25 + stride * s * 0.05, gy - s * 0.36 - bob]], limb, s * 0.07)
        poly(rounded(gx - s * 0.18, gy - s * 0.64 - bob, s * 0.36, s * 0.36, s * 0.1), "#E3E8F7")
        dot([gx, gy - s * 0.47 - bob], s * 0.05, C.violet)
        var head = gy - s - bob
        poly(rounded(gx - s * 0.25, head, s * 0.5, s * 0.36, s * 0.13), "#F2F4FB")
        poly(rounded(gx - s * 0.19 + g.facing * s * 0.02, head + s * 0.07, s * 0.38, s * 0.22, s * 0.09), "#121829")
        // Its face is a gauge: a blue dial and an amber needle that drifts.
        var dialX = gx + g.facing * s * 0.02, dialY = head + s * 0.25, dial = []
        for (var step = 0; step <= 8; step++) {
            var angle = Math.PI + step / 8 * Math.PI
            dial.push([dialX + Math.cos(angle) * s * 0.12, dialY + Math.sin(angle) * s * 0.12])
        }
        line(dial, C.blue, s * 0.035)
        var needle = Math.PI * (1.25 + 0.5 * (0.5 + 0.5 * Math.sin(clock * 1.1)))
        line([[dialX, dialY], [dialX + Math.cos(needle) * s * 0.1, dialY + Math.sin(needle) * s * 0.1]], C.amber, s * 0.035)
        line([[gx, head], [gx, head - s * 0.13]], limb, s * 0.04)
        glow([gx, head - s * 0.15], s * 0.22, C.green, 0.5)
        dot([gx, head - s * 0.15], s * 0.045, C.green)
        poly(rounded(gx + s * 0.2, head - s * 0.5, s * 0.62, s * 0.3, s * 0.15), "rgba(12,17,29,0.9)")
        for (var bead = 0; bead < 3; bead++) {
            dot([gx + s * 0.35 + bead * s * 0.16, head - s * 0.35], s * 0.045, rgba(C.green, 0.45 + 0.45 * Math.sin(clock * 5 - bead)))
        }
        hits.push({ id: "gizmo", tip: "gizmo", title: "", sub: "", x0: gx - s * 0.3, y0: head - s * 0.2, x1: gx + s * 0.3, y1: gy + 4 })
    }

    // Everything that stands on the floor, from the back of the room to the front.
    var standing = []
    standing.push({ depth: 0.75 + 5.9, kind: "cooler" })
    for (i = 0; i < 4; i++) standing.push({ depth: 6.25 + i * 1.3 + 0.15 + 0.9, kind: "rack", index: i })
    standing.push({ depth: 0.4 + 2, kind: "shelves" })
    standing.push({ depth: 0.95 + 6.95, kind: "core" })
    standing.push({ depth: inbound + 8.2, kind: "in" })
    for (i = 0; i < Math.min(Math.max(0, room.queue), 8); i++) {
        standing.push({ depth: inbound + 8.4 + i * 0.55 + 0.4, kind: "parcel", index: i })
    }
    standing.push({ depth: 13.3 + aisle, kind: "out" })
    for (i = 0; i < room.stations.length; i++) {
        standing.push({ depth: room.stations[i].x + room.stations[i].y + 1.15, kind: "desk", index: i })
    }
    for (i = 0; i < places.length; i++) standing.push({ depth: places[i].x + places[i].y, kind: "courier", index: i })
    standing.push({ depth: giz.x + giz.y, kind: "gizmo" })
    // Ties keep the order they were listed in, as the Mac's sort does for these.
    for (i = 0; i < standing.length; i++) standing[i].order = i
    standing.sort(function (a, b) { return a.depth - b.depth || a.order - b.order })
    for (i = 0; i < standing.length; i++) {
        var item = standing[i]
        if (item.kind === "cooler") cooler()
        else if (item.kind === "rack") rack(item.index)
        else if (item.kind === "shelves") shelves()
        else if (item.kind === "core") core()
        else if (item.kind === "in") wayIn()
        else if (item.kind === "out") wayOut()
        else if (item.kind === "parcel") {
            var depth = 8.4 + item.index * 0.55
            crate(inbound, depth, 0.12 + 0.02 * Math.sin(clock * 2 + item.index), C.amber, 0.3, null)
            var pp = P(inbound, depth, 0.3), far = U * 0.3
            hits.push({ id: "parcel" + item.index, tip: "parcel", title: "", sub: "", x0: pp[0] - far, y0: pp[1] - far,
                        x1: pp[0] + far, y1: pp[1] + far })
        }
        else if (item.kind === "desk") desk(room.stations[item.index], states[item.index], room.visible && focused === item.index)
        else if (item.kind === "courier") courier(item.index, places[item.index])
        else gizmo(giz, 0.98)
    }

    // The line from Gizmo to the desk it is explaining, the desks' tags, and the ways in and out.
    if (room.visible && !giz.walking && focused < room.stations.length) {
        var target = room.stations[focused]
        seg([[giz.x, giz.y, 1.05], [target.x + 0.79, target.y + 0.16, 0.95]], rgba(C.green, 0.7), 1.5, [3, 5])
    }
    for (i = 0; i < room.stations.length; i++) {
        var s = room.stations[i], how = states[i], at = P(s.x + 0.79, s.y + 0.1, 1.32)
        var hex = how === "writing" ? C.violet : how === "ready" ? C.green : room.visible ? C.green : C.grey
        var idle = how === "idle" || how === "awaiting"
        var words = "Slot " + (s.index + 1) + " · " + (how === "hidden" ? "not visible" : how === "writing" ? "Answering"
            : how === "ready" ? "Ready to ship" : how === "awaiting" ? "Parcel on its way" : "Idle")
        c.font = "600 11px sans-serif"
        var w = c.measureText(words).width + 26, tx = Math.round(at[0] - w / 2), ty = Math.round(at[1] - 24)
        poly(rounded(tx, ty, w, 22, 7), "rgba(12,17,29,0.88)", white(0.09), 1)
        dot([tx + 11, ty + 11], 3.5, rgba(hex, idle && room.visible ? 0.6 : 1))
        c.fillStyle = idle || how === "hidden" ? C.muted : C.ink
        c.textAlign = "left"; c.textBaseline = "alphabetic"; c.font = "600 11px sans-serif"
        c.fillText(words, tx + 19, ty + 15)
    }
    var into = P(3, 8.25), out = P(12.5, aisle + 0.75)
    c.textAlign = "left"; c.textBaseline = "alphabetic"; c.font = "600 11.5px sans-serif"; c.fillStyle = C.muted
    c.fillText(room.inLabel, into[0] + 6, into[1] + 16)
    c.fillText(room.outLabel, out[0] + 6, out[1] + 16)
    return hits
}
