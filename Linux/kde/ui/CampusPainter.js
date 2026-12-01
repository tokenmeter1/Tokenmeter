.pragma library

// Draws the Machine Room's campus on a canvas: the ground, the links between machines, each plot with its
// roads, trees, lamps and tower, each building in the form its engine's reports allow, the queues and streams,
// and the labels. It is the same drawing, stroke for stroke, as App/CampusPainter.swift makes on the Mac, from
// the same scene, so a change to one belongs in the other.

var C = { background: "#101522", surface: "#1A2334", violet: "#9675FF", blue: "#48B8FF", pink: "#F07FD2", lime: "#D4F24A", teal: "#22D3EE", green: "#42D6A4",
          amber: "#FFB45C", red: "#FF6378", grey: "#6C7A94", ink: "#E8EDF7", muted: "#93A0BA" }

function tone(name) { return C[name] !== undefined ? C[name] : C.grey }
function channels(hex) { return [parseInt(hex.substr(1, 2), 16), parseInt(hex.substr(3, 2), 16), parseInt(hex.substr(5, 2), 16)] }
function rgba(hex, opacity) {
    var p = channels(hex)
    return "rgba(" + p[0] + "," + p[1] + "," + p[2] + "," + Math.max(0, Math.min(1, opacity)).toFixed(3) + ")"
}
function white(opacity) { return "rgba(255,255,255," + opacity + ")" }
function black(opacity) { return "rgba(0,0,0," + opacity + ")" }
// One colour blended toward another: 0 is the first, 1 the second.
function mix(first, second, share) {
    var a = channels(first), b = channels(second), t = Math.max(0, Math.min(1, share))
    return "rgb(" + Math.round(a[0] + (b[0] - a[0]) * t) + "," + Math.round(a[1] + (b[1] - a[1]) * t) + ","
        + Math.round(a[2] + (b[2] - a[2]) * t) + ")"
}

// MARK: Tiles to points: the same arithmetic as CampusProjection.

var lift = 0.82, most = 40, least = 12, above = 1.6, below = 1.6

function projection(scene, width, height, inset) {
    var reach = scene.reach
    var across = Math.max(2, reach.right - reach.left), down = Math.max(1, reach.bottom - reach.top)
    var tall = down + above + below
    var tile = Math.max(least, Math.min(most, Math.min((width - inset * 2) / across, (height - inset * 2) / tall)))
    return { tile: tile, originX: (width - across * tile) / 2 - reach.left * tile,
             originY: Math.max(inset, (height - tall * tile) / 2) + (above - reach.top) * tile,
             width: width, height: height }
}

// MARK: Zoom: the same arithmetic as CampusZoom.
// { scale, x, y }: 1 is the whole campus fitted to the stage, up to zoomMost times that, moved by x and y points
// as far as keeps the stage covered. Labels and names keep their size, so zooming in gives them room.

var zoomMost = 4, zoomStep = 1.25, zoomNudge = 0.2

function zoomed(view, zoom) {
    if (!view || !zoom || (zoom.scale <= 1.0001 && zoom.x === 0 && zoom.y === 0)) return view
    var mx = view.width / 2, my = view.height / 2
    return { tile: view.tile * zoom.scale, originX: mx + (view.originX - mx) * zoom.scale + zoom.x,
             originY: my + (view.originY - my) * zoom.scale + zoom.y, width: view.width, height: view.height }
}

function zoomClamped(zoom, width, height) {
    var scale = Math.min(zoomMost, Math.max(1, zoom.scale))
    var roomX = (scale - 1) * width / 2, roomY = (scale - 1) * height / 2
    return { scale: scale, x: Math.min(roomX, Math.max(-roomX, zoom.x)), y: Math.min(roomY, Math.max(-roomY, zoom.y)) }
}

// Zoomed by a factor about a point of the stage, so what is under the pointer stays under it.
function zoomAround(zoom, factor, px, py, width, height) {
    var to = Math.min(zoomMost, Math.max(1, zoom.scale * factor))
    var fx = px - width / 2, fy = py - height / 2, share = to / zoom.scale
    return zoomClamped({ scale: to, x: fx - share * (fx - zoom.x), y: fy - share * (fy - zoom.y) }, width, height)
}

function zoomPanned(zoom, dx, dy, width, height) {
    return zoomClamped({ scale: zoom.scale, x: zoom.x + dx, y: zoom.y + dy }, width, height)
}

function stageHeight(scene, width, inset) {
    var reach = scene.reach
    var across = Math.max(2, reach.right - reach.left), down = Math.max(1, reach.bottom - reach.top)
    var tile = Math.max(least, Math.min(most, (width - inset * 2) / across))
    return Math.max(320, inset * 2 + (down + above + below) * tile)
}

function point(view, x, y, z) {
    return [view.originX + (x - y) * view.tile, view.originY + (x + y) * view.tile / 2 - (z === undefined ? 0 : z) * view.tile * lift]
}

function bounds(view, b, extra) {
    var x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9
    var heights = [0, b.h + extra], corners = [[b.x, b.y], [b.x + b.w, b.y], [b.x, b.y + b.d], [b.x + b.w, b.y + b.d]]
    for (var i = 0; i < 2; i++) for (var j = 0; j < 4; j++) {
        var p = point(view, corners[j][0], corners[j][1], heights[i])
        x0 = Math.min(x0, p[0]); y0 = Math.min(y0, p[1]); x1 = Math.max(x1, p[0]); y1 = Math.max(y1, p[1])
    }
    return [x0, y0, x1, y1]
}

function holds(view, b, extra, mx, my) {
    var box = bounds(view, b, extra)
    return mx >= box[0] && mx <= box[2] && my >= box[1] && my <= box[3]
}

// Which building a point is over, nearest the front first.
function buildingAt(scene, view, mx, my) {
    var sorted = scene.buildings.slice().sort(function (a, b) { return (b.x + b.y) - (a.x + a.y) })
    for (var i = 0; i < sorted.length; i++) {
        if (holds(view, sorted[i].block, sorted[i].art === "desks" ? 0.7 : 0, mx, my)) return sorted[i]
    }
    return null
}

// The prefill helper's tiles a point is on: within a few points of the road they run along.
function courierAt(scene, view, mx, my) {
    var list = scene.couriers || [], reach = Math.max(7, view.tile * 0.3)
    for (var i = 0; i < list.length; i++) {
        var path = list[i].path
        for (var j = 0; j + 1 < path.length; j++) {
            var a = point(view, path[j].x, path[j].y), b = point(view, path[j + 1].x, path[j + 1].y)
            var dx = b[0] - a[0], dy = b[1] - a[1], span = dx * dx + dy * dy
            var t = span > 0 ? Math.min(1, Math.max(0, ((mx - a[0]) * dx + (my - a[1]) * dy) / span)) : 0
            if (Math.hypot(mx - (a[0] + t * dx), my - (a[1] + t * dy)) <= reach) return list[i]
        }
    }
    return null
}

// A plot's fan towers, one per graphics card; a scene from before towers came in has the one.
function fanTowers(plot) {
    return plot.towers && plot.towers.length ? plot.towers
        : [{ block: plot.tower, load: plot.load, fan: plot.fan !== undefined ? plot.fan : 0.8 }]
}

// The solar panel or wind turbine a point is over, as a hover card ({ name, detail }), the frontmost first.
// The same test as CampusProjection.part on the Mac.
function partAt(scene, view, mx, my) {
    var i, j
    function depthDown(a, b) { return (b.x + b.y) - (a.x + a.y) }
    for (i = scene.plots.length - 1; i >= 0; i--) {
        var plot = scene.plots[i]
        // A coding agent's house, roof and sign included.
        var houses = (plot.houses || []).slice().sort(function (a, b) { return (b.block.x + b.block.y) - (a.block.x + a.block.y) })
        for (j = 0; j < houses.length; j++) {
            var hs = houses[j], hb = hs.glass || hs.block
            var area = { x: hb.x, y: hb.y, w: hb.w + (hs.glass ? 0 : 0.5), d: hb.d, h: hb.h + (hs.glass ? 0 : hs.roof) }
            if (holds(view, area, 0, mx, my)) return { name: hs.hover, detail: hs.sub }
        }
        var turbines = (plot.turbines || []).slice().sort(depthDown)
        for (j = 0; j < turbines.length; j++) {
            var t = turbines[j], hub = point(view, t.x, t.y, 1.75), foot = point(view, t.x, t.y)
            var onBlades = Math.sqrt(Math.pow(mx - hub[0], 2) + Math.pow(my - hub[1], 2)) <= view.tile * 0.46
            var onMast = Math.abs(mx - hub[0]) <= 3 && my >= hub[1] && my <= foot[1]
            if (onBlades || onMast) return { name: t.title, detail: t.sub }
        }
        var panels = (plot.panels || []).slice().sort(depthDown)
        for (j = 0; j < panels.length; j++) {
            var q = panels[j], lift = q.kind === "V" ? 0.46 : 0.32
            var corners = [point(view, q.x, q.y, lift), point(view, q.x + q.w, q.y, lift),
                           point(view, q.x + q.w, q.y + q.d), point(view, q.x, q.y + q.d)]
            var x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9
            for (var k = 0; k < 4; k++) {
                x0 = Math.min(x0, corners[k][0]); x1 = Math.max(x1, corners[k][0])
                y0 = Math.min(y0, corners[k][1]); y1 = Math.max(y1, corners[k][1])
            }
            if (mx >= x0 && mx <= x1 && my >= y0 && my <= y1) return { name: q.title, detail: q.sub }
        }
    }
    return null
}

// A beam's points: a curve from the house's roof up over the campus and down onto the building's, higher the
// farther it goes. As CampusPainter.beamPoints.
function beamPoints(a, b, tile) {
    var rise = Math.max(40, tile * 2.4) + Math.abs(b[0] - a[0]) * 0.12
    var cx = (a[0] + b[0]) / 2, cy = Math.min(a[1], b[1]) - rise, out = []
    for (var step = 0; step <= 24; step++) {
        var t = step / 24, u = 1 - t
        out.push([u * u * a[0] + 2 * u * t * cx + t * t * b[0], u * u * a[1] + 2 * u * t * cy + t * t * b[1]])
    }
    return out
}

// Which plot a point is over, when no building is: its tower, or its ground.
function plotAt(scene, view, mx, my) {
    var i
    for (i = 0; i < scene.plots.length; i++) {
        var towers = fanTowers(scene.plots[i])
        for (var k = 0; k < towers.length; k++) if (holds(view, towers[k].block, 0, mx, my)) return scene.plots[i]
    }
    for (i = 0; i < scene.plots.length; i++) {
        var p = scene.plots[i]
        var q = [point(view, p.x, p.y), point(view, p.x + p.width, p.y), point(view, p.x + p.width, p.y + p.depth),
                 point(view, p.x, p.y + p.depth)]
        var inside = false
        for (var a = 0, b = 3; a < 4; b = a++) {
            if ((q[a][1] > my) !== (q[b][1] > my)) {
                var across = (q[b][0] - q[a][0]) * (my - q[a][1]) / (q[b][1] - q[a][1]) + q[a][0]
                if (mx < across) inside = !inside
            }
        }
        if (inside) return p
    }
    return null
}

// MARK: The painter

// Gizmo's rounds on the campus. Keep in step with CampusGuide.swift: the route comes with the scene, and
// where Gizmo is follows from the clock alone.
// The smallest tile the power yard's names are written at, as CampusPainter.yardWriting on the Mac.
var yardWriting = 18

var guidePace = 1.5, guidePause = 5, guideHold = 7, guideSize = 1.12

function guidePlace(guide, clock) {
    var route = guide && guide.route ? guide.route : []
    if (route.length === 0) return null
    var first = route[0], count = route.length, i
    var home = { x: first.x, y: first.y, walking: false, facing: 1, stop: first.say ? 0 : -1 }
    function stretch(index) {
        var here = route[index], next = route[(index + 1) % count]
        return Math.sqrt((next.x - here.x) * (next.x - here.x) + (next.y - here.y) * (next.y - here.y))
    }
    function turned(index) {
        var here = route[index], next = route[(index + 1) % count]
        return (next.x - here.x) - (next.y - here.y) >= 0 ? 1 : -1
    }
    var whole = 0, facing = 1
    for (i = 0; i < count; i++) {
        if (route[i].say) whole += guidePause
        whole += stretch(i) / guidePace
        if (stretch(i) > 0.0001) facing = turned(i)
    }
    if (count < 2 || whole <= 0) return home
    var left = Math.max(0, clock) % whole
    for (i = 0; i < count; i++) {
        var here = route[i], next = route[(i + 1) % count]
        if (here.say) {
            if (left < guidePause) return { x: here.x, y: here.y, walking: false, facing: facing, stop: i }
            left -= guidePause
        }
        var length = stretch(i)
        if (length <= 0.0001) continue
        facing = turned(i)
        var time = length / guidePace
        if (left < time) {
            var share = left / time
            return { x: here.x + (next.x - here.x) * share, y: here.y + (next.y - here.y) * share,
                     walking: true, facing: facing, stop: -1 }
        }
        left -= time
    }
    return home
}

// The part of the view Gizmo covers, for the pointer.
function guideHolds(view, place, mx, my) {
    if (!place) return false
    var foot = point(view, place.x, place.y, 0), tall = view.tile * guideSize
    return mx >= foot[0] - tall * 0.32 && mx <= foot[0] + tall * 0.32 && my >= foot[1] - tall * 1.25 && my <= foot[1] + 4
}

// Gizmo as an android, standing with its feet at (gx, gy) and `s` pixels tall: on the campus and inside a
// building alike. Keep in step with CampusPainter.gizmo in RoomInsidePainter.swift.
function drawGizmo(c, gx, gy, s, clock, walking, facing, speaking) {
    function line(points, stroke, width) {
        c.beginPath()
        for (var i = 0; i < points.length; i++) {
            if (i === 0) c.moveTo(points[i][0], points[i][1]); else c.lineTo(points[i][0], points[i][1])
        }
        c.strokeStyle = stroke; c.lineWidth = width; c.lineCap = "round"
        c.stroke()
        c.lineCap = "butt"
    }
    function dot(x, y, radius, fill) {
        c.beginPath(); c.arc(x, y, radius, 0, Math.PI * 2, false); c.closePath()
        c.fillStyle = fill; c.fill()
    }
    function rounded(x, y, w, h, r, fill) {
        var corners = [[x + w - r, y + r, -Math.PI / 2], [x + w - r, y + h - r, 0], [x + r, y + h - r, Math.PI / 2],
                       [x + r, y + r, Math.PI]]
        c.beginPath()
        for (var i = 0; i < 4; i++) for (var step = 0; step <= 4; step++) {
            var angle = corners[i][2] + step / 4 * Math.PI / 2
            var px = corners[i][0] + Math.cos(angle) * r, py = corners[i][1] + Math.sin(angle) * r
            if (i === 0 && step === 0) c.moveTo(px, py); else c.lineTo(px, py)
        }
        c.closePath()
        c.fillStyle = fill; c.fill()
    }
    var stride = walking ? Math.sin(clock * 9) : 0
    var bob = walking ? Math.abs(stride) * s * 0.03 : Math.sin(clock * 1.6) * s * 0.012
    c.save(); c.translate(gx, gy); c.scale(1, 0.09 / 0.22)
    c.beginPath(); c.arc(0, 0, s * 0.22, 0, Math.PI * 2, false); c.closePath()
    c.restore()
    c.fillStyle = black(0.35); c.fill()
    var limb = "#AEB8D4"
    line([[gx - s * 0.08, gy - s * 0.3], [gx - s * 0.08 + stride * s * 0.09, gy - s * 0.02]], limb, s * 0.085)
    line([[gx + s * 0.08, gy - s * 0.3], [gx + s * 0.08 - stride * s * 0.09, gy - s * 0.02]], limb, s * 0.085)
    line([[gx - s * 0.2, gy - s * 0.56 - bob], [gx - s * 0.25 - stride * s * 0.05, gy - s * 0.36 - bob]], limb, s * 0.07)
    line([[gx + s * 0.2, gy - s * 0.56 - bob], [gx + s * 0.25 + stride * s * 0.05, gy - s * 0.36 - bob]], limb, s * 0.07)
    rounded(gx - s * 0.18, gy - s * 0.64 - bob, s * 0.36, s * 0.36, s * 0.1, "#E3E8F7")
    dot(gx, gy - s * 0.47 - bob, s * 0.05, C.violet)
    var head = gy - s - bob
    rounded(gx - s * 0.25, head, s * 0.5, s * 0.36, s * 0.13, "#F2F4FB")
    rounded(gx - s * 0.19 + facing * s * 0.02, head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, "#121829")
    // Its face is a gauge: a blue dial and an amber needle that drifts.
    var dialX = gx + facing * s * 0.02, dialY = head + s * 0.25, dial = []
    for (var step = 0; step <= 8; step++) {
        var angle = Math.PI + step / 8 * Math.PI
        dial.push([dialX + Math.cos(angle) * s * 0.12, dialY + Math.sin(angle) * s * 0.12])
    }
    line(dial, C.blue, s * 0.035)
    var needle = Math.PI * (1.25 + 0.5 * (0.5 + 0.5 * Math.sin(clock * 1.1)))
    line([[dialX, dialY], [dialX + Math.cos(needle) * s * 0.1, dialY + Math.sin(needle) * s * 0.1]], C.amber, s * 0.035)
    line([[gx, head], [gx, head - s * 0.13]], limb, s * 0.04)
    var halo = c.createRadialGradient(gx, head - s * 0.15, 0, gx, head - s * 0.15, s * 0.22)
    halo.addColorStop(0, rgba(C.green, 0.5)); halo.addColorStop(1, rgba(C.green, 0))
    dot(gx, head - s * 0.15, s * 0.22, halo)
    dot(gx, head - s * 0.15, s * 0.045, C.green)
    if (speaking) {
        rounded(gx + s * 0.2, head - s * 0.5, s * 0.62, s * 0.3, s * 0.15, "rgba(12,17,29,0.9)")
        for (var bead = 0; bead < 3; bead++) {
            dot(gx + s * 0.35 + bead * s * 0.16, head - s * 0.35, s * 0.045, rgba(C.green, 0.45 + 0.45 * Math.sin(clock * 5 - bead)))
        }
    }
    return head
}

// `guide` is where Gizmo is on its rounds ({ x, y, walking, facing, speaking }), or nothing to leave it out.
// `layer` says what to draw. The names on the ground and the labels come last, over everything, and don't move,
// and placing them is half the work of a frame: a page draws them on a canvas of their own that is only painted
// when the scene changes ("writing"), and everything else ("scene") as often as it moves. Left out, the whole
// campus is drawn. One over the other the two are the same picture.
function paint(c, scene, view, clock, hovered, opened, leaving, guide, layer, clear) {
    var U = view.tile

    function P(x, y, z) { return point(view, x, y, z) }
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
    function line(points, stroke, width, dash, phase) {
        c.beginPath()
        for (var i = 0; i < points.length; i++) {
            if (i === 0) c.moveTo(points[i][0], points[i][1]); else c.lineTo(points[i][0], points[i][1])
        }
        c.strokeStyle = stroke; c.lineWidth = width; c.lineCap = "round"
        if (dash) { c.setLineDash(dash); c.lineDashOffset = phase || 0 }
        c.stroke()
        if (dash) { c.setLineDash([]); c.lineDashOffset = 0 }
        c.lineCap = "butt"
    }
    // An oval by squashing a circle, which every canvas draws the same way.
    function oval(x, y, rx, ry, fill, stroke, width) {
        c.save(); c.translate(x, y); c.scale(1, ry / rx)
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
    function plate(x, y, w, h, r) {
        c.beginPath()
        if (c.roundedRect) c.roundedRect(x, y, w, h, r, r); else c.roundRect(x, y, w, h, r)
    }
    // A box: the two walls that face the viewer, then its top.
    function box(x, y, w, d, z, h, top, left, right, stroke) {
        poly([P(x, y + d, z), P(x + w, y + d, z), P(x + w, y + d, z + h), P(x, y + d, z + h)], left, stroke)
        poly([P(x + w, y, z), P(x + w, y + d, z), P(x + w, y + d, z + h), P(x + w, y, z + h)], right, stroke)
        poly([P(x, y, z + h), P(x + w, y, z + h), P(x + w, y + d, z + h), P(x, y + d, z + h)], top, stroke)
    }
    // A rectangle on a box's left-facing wall, by shares of the wall's width and height; then its right wall.
    function wallLeft(b, u0, u1, v0, v1) {
        return [P(b.x + u0 * b.w, b.y + b.d, v0 * b.h), P(b.x + u1 * b.w, b.y + b.d, v0 * b.h),
                P(b.x + u1 * b.w, b.y + b.d, v1 * b.h), P(b.x + u0 * b.w, b.y + b.d, v1 * b.h)]
    }
    function wallRight(b, u0, u1, v0, v1) {
        return [P(b.x + b.w, b.y + b.d - u0 * b.d, v0 * b.h), P(b.x + b.w, b.y + b.d - u1 * b.d, v0 * b.h),
                P(b.x + b.w, b.y + b.d - u1 * b.d, v1 * b.h), P(b.x + b.w, b.y + b.d - u0 * b.d, v1 * b.h)]
    }
    function roof(b) { return [P(b.x, b.y, b.h), P(b.x + b.w, b.y, b.h), P(b.x + b.w, b.y + b.d, b.h), P(b.x, b.y + b.d, b.h)] }
    // A parcel: a small crate with its own light.
    function parcel(x, y, z, hex, size) {
        var s = size || 0.26
        box(x - s / 2, y - s / 2, s, s, z, s * 0.85, hex, mix(hex, C.background, 0.3), mix(hex, C.background, 0.5))
        glow(P(x, y, z + s / 2), U * 0.5, hex, 0.3)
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

    // A faint grid under everything, so the plots sit on something.
    function ground() {
        var wide = scene.tilesWide, deep = scene.tilesDeep, colour = white(0.028)
        for (var x = -8; x <= wide + 8; x += 2) line([P(x, -8, -0.4), P(x, deep + 8, -0.4)], colour, 1)
        for (var y = -8; y <= deep + 8; y += 2) line([P(-8, y, -0.4), P(wide + 8, y, -0.4)], colour, 1)
    }

    // The connection between two machines: dashes that run while both answer, and a cross where one doesn't.
    function drawLink(link) {
        var points = []
        for (var i = 0; i < link.points.length; i++) points.push(P(link.points[i].x, link.points[i].y, -0.4))
        if (points.length < 2) return
        var tint = link.tone && C[link.tone] ? C[link.tone] : C.blue
        line(points, link.ok ? rgba(tint, 0.13) : white(0.05), U * 0.3)
        line(points, link.ok ? rgba(tint, 0.85) : rgba(C.grey, 0.7), 2, link.ok ? [6, 9] : [3, 7], link.ok ? -clock * 14 : 0)
        if (!link.ok) {
            var half = Math.floor((points.length - 1) / 2)
            var mx = (points[half][0] + points[half + 1][0]) / 2, my = (points[half][1] + points[half + 1][1]) / 2
            line([[mx - 5, my - 5], [mx + 5, my + 5]], C.grey, 2)
            line([[mx + 5, my - 5], [mx - 5, my + 5]], C.grey, 2)
        }
    }

    // A machine's slab of ground, with its roads and the pads its servers' models share.
    function drawGround(p) {
        var off = !p.online, i
        box(p.x, p.y, p.width, p.depth, -0.4, 0.4, off ? "#151D30" : "#172138", off ? "#0D1422" : "#0F182B",
            off ? "#0A101C" : "#0C1424", rgba(p.hot ? C.amber : C.blue, off ? 0.08 : 0.22))
        for (i = 0; i < p.roads.length; i++) {
            var r = p.roads[i]
            poly([P(r.x, r.y), P(r.x + r.w, r.y), P(r.x + r.w, r.y + r.d), P(r.x, r.y + r.d)], off ? "#171F31" : "#202C47")
        }
        for (i = 0; i < p.pads.length; i++) {
            var pad = p.pads[i]
            poly([P(pad.x, pad.y), P(pad.x + pad.w, pad.y), P(pad.x + pad.w, pad.y + pad.d), P(pad.x, pad.y + pad.d)],
                 rgba(C.violet, off ? 0.03 : 0.06), rgba(C.violet, off ? 0.15 : 0.32), 1, [5, 4])
        }
        if (p.id === opened) {
            poly([P(p.x, p.y), P(p.x + p.width, p.y), P(p.x + p.width, p.y + p.depth), P(p.x, p.y + p.depth)],
                 null, rgba(C.blue, 0.9), 2)
        }
    }

    function drawTree(tree, dim) {
        var b = P(tree.x, tree.y), s = U
        oval(b[0], b[1], s * 0.26, s * 0.1, black(0.25))
        poly([[b[0], b[1] - s * 0.95], [b[0] + s * 0.3, b[1] - s * 0.12], [b[0] - s * 0.3, b[1] - s * 0.12]], dim ? "#152B29" : "#16382F")
        poly([[b[0], b[1] - s * 0.95], [b[0] + s * 0.3, b[1] - s * 0.12], [b[0], b[1] - s * 0.02]], dim ? "#1A3A35" : "#1F5244")
    }

    function drawLamp(lamp, lit) {
        var foot = P(lamp.x, lamp.y), head = P(lamp.x, lamp.y, 0.75)
        line([foot, head], "#3A4868", 1.5)
        if (!lit) return
        glow(head, U * 0.7, C.blue, 0.16 + 0.03 * Math.sin(clock * 0.8 + lamp.x))
        dot(head, 1.8, "#CFE9FF")
    }

    // The machine itself: a tower whose bars are its load, with a fan on the roof that turns with the GPU load
    // while a model is up, and heat rising off it while it is slowing down to cool.
    // A machine with several graphics cards has a tower for each, its bars and fan following that card.
    function drawTower(p, tower) {
        var b = tower.block, off = !p.online, accent = p.hot ? C.amber : C.blue, i
        box(b.x, b.y, b.w, b.d, 0, b.h, off ? "#1D2740" : "#2A3757", off ? "#182136" : "#222E4B",
            off ? "#131B2D" : "#19233C", off ? rgba(C.grey, 0.35) : rgba(accent, 0.25))
        var lit = off || tower.load < 0 ? 0 : Math.round(tower.load * 8)
        for (i = 0; i < 8; i++) {
            var v = 0.1 + i * 0.1
            poly(wallLeft(b, 0.16, 0.84, v, v + 0.05), i < lit ? rgba(p.hot ? C.amber : C.green, 0.92) : white(0.05))
        }
        for (i = 0; i < 4; i++) poly(wallRight(b, 0.2, 0.8, 0.14 + i * 0.2, 0.22 + i * 0.2), black(0.32))
        var hub = P(b.x + b.w / 2, b.y + b.d / 2, b.h), rx = b.w * U * 0.6, ry = rx / 2
        oval(hub[0], hub[1], rx, ry, "#0C1322", rgba(accent, off ? 0.12 : 0.6), 1.5)
        if (!off) {
            var turn = clock * tower.fan
            for (i = 0; i < 3; i++) {
                var angle = turn + i * 2.094
                line([hub, [hub[0] + Math.cos(angle) * rx * 0.86, hub[1] + Math.sin(angle) * ry * 0.86]], rgba(C.ink, 0.6), 2.2)
            }
        }
        if (p.hot) {
            glow(hub, rx * 1.5, C.amber, 0.22)
            for (i = 0; i < 7; i++) {
                var rise = (clock * 0.3 + i / 7) % 1
                glow([hub[0] + Math.sin(i * 2.4 + clock * 0.7) * rx * 0.55, hub[1] - rise * U * 1.9], 3 + rise * 6, C.amber, (1 - rise) * 0.42)
            }
        }
    }

    function windows(b, lit, hex, seed) {
        for (var row = 0; row < 2; row++) for (var column = 0; column < 3; column++) {
            var k = row * 3 + column
            var opacity = lit ? 0.22 + 0.12 * Math.sin(clock * 0.45 + k * 1.7 + seed) : 0.04
            var u = 0.14 + column * 0.27, v = 0.2 + row * 0.36
            poly(wallLeft(b, u, u + 0.17, v, v + 0.2), rgba(hex, opacity))
            poly(wallRight(b, u, u + 0.17, v, v + 0.2), rgba(hex, opacity * 0.8))
        }
    }

    // An engine that reports its requests: a platform with a workstation for each one it serves at once, lit
    // while a request is on it.
    function desks(f) {
        var b = f.block
        var edge = f.tone === "amber" || f.tone === "red" ? tone(f.tone) : C.violet
        box(b.x, b.y, b.w, b.d, 0, b.h, "#1B2540", "#25314E", "#1C2743", rgba(edge, 0.3))
        poly(roof(b), rgba(C.violet, f.busy > 0 ? 0.12 : 0.07))
        if (f.entryFront) {
            var u = (f.entry.x - b.x) / b.w
            poly(wallLeft(b, u - 0.07, u + 0.07, 0, 0.86), rgba(f.queue > 0 ? C.amber : C.blue, 0.75))
        }
        var count = f.desks, columns = Math.max(1, f.deskColumns)
        if (count <= 0) return
        var rows = Math.ceil(count / columns)
        var size = Math.min(0.74, b.w / columns * 0.6, b.d / rows * 0.56)
        for (var desk = 0; desk < count; desk++) {
            var column = desk % columns, row = Math.floor(desk / columns)
            var x = b.x + b.w * (column + 0.5) / columns, y = b.y + b.d * (row + 0.5) / rows + 0.12
            var lit = desk < f.busy ? 1 : 0
            box(x - size / 2, y - size / 2, size, size, b.h, 0.26, mix("#2C3857", C.violet, lit * 0.85),
                mix("#252F4B", "#6B52C9", lit), mix("#1D2641", "#5540A8", lit))
            box(x - size * 0.3, y - size * 0.46, size * 0.6, size * 0.12, b.h + 0.26, 0.4, mix("#36435F", "#E4DCFF", lit),
                mix("#2D3855", "#CFC2FF", lit), mix("#242E48", "#9F8BF5", lit))
            if (!lit) continue
            var light = P(x, y, b.h + 0.45)
            glow(light, U * 0.95, C.violet, 0.3)
            for (var spark = 0; spark < 3; spark++) {
                var rise = (clock * 0.55 + spark / 3 + desk * 0.19) % 1
                dot([light[0] + (spark - 1) * U * 0.12, light[1] - U * 0.25 - rise * U * 0.55], 1.5, rgba("#D9CEFF", (1 - rise) * 0.8))
            }
        }
    }

    // An engine that reports its speed but not its requests: a lit core, brighter while it writes.
    function core(f) {
        var b = f.block, writing = f.stream > 0.05
        var pulse = writing ? 0.5 + 0.22 * Math.sin(clock * 1.3) : 0.16
        poly(wallLeft(b, 0.4, 0.6, 0.08, 0.92), rgba(C.violet, pulse))
        poly(wallRight(b, 0.36, 0.64, 0.08, 0.92), rgba(C.violet, pulse * 0.8))
        var us = [0.1, 0.72]
        for (var i = 0; i < 2; i++) {
            poly(wallLeft(b, us[i], us[i] + 0.18, 0.5, 0.75), rgba(C.blue, 0.25))
            poly(wallLeft(b, us[i], us[i] + 0.18, 0.15, 0.4), rgba(C.blue, 0.18))
        }
        var center = P(b.x + b.w / 2, b.y + b.d / 2, b.h), rx = U * 0.9
        oval(center[0], center[1], rx, rx / 2, rgba(C.violet, writing ? 0.35 + 0.15 * Math.sin(clock * 1.3) : 0.12),
             rgba("#D9CEFF", writing ? 0.8 : 0.3), 1.5)
        if (!writing) return
        glow(center, U * 2, C.violet, 0.26)
        for (var spark = 0; spark < 6; spark++) {
            var rise = (clock * 0.4 + spark / 6) % 1
            dot([center[0] + Math.sin(spark * 1.9 + clock) * rx * 0.5, center[1] - rise * U * 1.3], 1.6, rgba("#D9CEFF", (1 - rise) * 0.75))
        }
    }

    // An engine that says a model is loaded and nothing about the work on it: lit windows and a slow beacon.
    function loaded(f) {
        var b = f.block
        windows(b, true, C.blue, 1)
        var foot = P(b.x + b.w / 2, b.y + b.d / 2, b.h), tip = P(b.x + b.w / 2, b.y + b.d / 2, b.h + 0.6)
        line([foot, tip], "#44547A", 1.5)
        var blink = 0.35 + 0.3 * Math.sin(clock * 0.9)
        glow(tip, U * 0.6, C.muted, blink * 0.5)
        dot(tip, 2.4, rgba(C.muted, 0.5 + blink * 0.5))
    }

    // A model being loaded: a gauge that fills, with no figure, because engines don't report how far along.
    function loading(f) {
        var b = f.block, level = 0.15 + 0.8 * ((clock * 0.07) % 1)
        poly(wallLeft(b, 0.4, 0.6, 0.08, 0.92), white(0.05))
        poly(wallRight(b, 0.36, 0.64, 0.08, 0.92), white(0.04))
        poly(wallLeft(b, 0.4, 0.6, 0.08, 0.08 + 0.84 * level), rgba(C.blue, 0.75))
        poly(wallRight(b, 0.36, 0.64, 0.08, 0.08 + 0.84 * level), rgba(C.blue, 0.6))
        glow(P(b.x + b.w * 0.5, b.y + b.d, b.h * level), U * 1.3, C.blue, 0.25)
        windows(b, false, C.blue, 2)
    }

    // A prefill helper: lime windows, lit while it reads a prompt, and a dish on the roof.
    function helper(f) {
        var b = f.block, reading = f.state === "working"
        windows(b, reading, C.lime, 3)
        if (f.entryFront) {
            var u = (f.entry.x - b.x) / b.w
            poly(wallLeft(b, u - 0.08, u + 0.08, 0, 0.7), rgba(C.lime, reading ? 0.7 : 0.25))
        }
        var foot = P(b.x + b.w * 0.5, b.y + b.d * 0.5, b.h), mast = P(b.x + b.w * 0.5, b.y + b.d * 0.5, b.h + 0.45)
        line([foot, mast], "#44547A", 1.5)
        var rx = U * 0.36
        oval(mast[0], mast[1], rx, rx * 0.55, rgba(C.lime, reading ? 0.55 : 0.18), rgba(C.lime, reading ? 0.95 : 0.4), 1.2)
        if (reading) glow(mast, U * 1.1, C.lime, 0.28 + 0.1 * Math.sin(clock * 2.2))
    }

    // A workshop of MCP servers: teal windows, lit while an agent waits on a call, and a cog on the roof that
    // turns while one runs.
    function workshop(f) {
        var b = f.block, busy = f.state === "working", i, angle
        windows(b, busy, C.teal, 5)
        if (f.entryFront) {
            var u = (f.entry.x - b.x) / b.w
            poly(wallLeft(b, u - 0.08, u + 0.08, 0, 0.7), rgba(C.teal, busy ? 0.7 : 0.25))
        }
        var cx = b.x + b.w * 0.5, cy = b.y + b.d * 0.5, z = b.h + 0.03
        var turn = busy ? clock * 0.9 : 0.3, ink = rgba(C.teal, busy ? 0.95 : 0.45), rim = []
        for (i = 0; i < 16; i++) {
            angle = turn + i * Math.PI / 8
            rim.push(P(cx + Math.cos(angle) * 0.42, cy + Math.sin(angle) * 0.42, z))
        }
        poly(rim, rgba(C.teal, busy ? 0.3 : 0.1), ink, 1.2)
        for (i = 0; i < 8; i++) {
            angle = turn + i * Math.PI / 4
            line([P(cx + Math.cos(angle) * 0.42, cy + Math.sin(angle) * 0.42, z),
                  P(cx + Math.cos(angle) * 0.6, cy + Math.sin(angle) * 0.6, z)], ink, 2.2)
        }
        dot(P(cx, cy, z), 2.2, ink)
        if (busy) glow(P(cx, cy, z), U * 1.1, C.teal, 0.26 + 0.1 * Math.sin(clock * 2.2))
    }

    // One model's building, in the form its engine's reports allow.
    function drawBuilding(f) {
        var b = f.block, colour = tone(f.tone)
        if (f.art === "desks") {
            desks(f)
        } else {
            var dead = f.art === "dark"
            box(b.x, b.y, b.w, b.d, 0, b.h, dead ? "#1D2740" : "#27334F", dead ? "#182136" : "#202B46",
                dead ? "#131B2D" : "#182139", dead ? null : rgba(colour, 0.28))
            if (dead) {
                // Not running: an outline of where it stood, and nothing lit.
                var outline = f.state === "failed" ? C.red : C.grey
                poly(roof(b), null, rgba(outline, 0.6), 1.2, [4, 4])
                poly(wallLeft(b, 0, 1, 0, 1), null, rgba(outline, 0.35), 1, [4, 4])
                poly(wallRight(b, 0, 1, 0, 1), null, rgba(outline, 0.35), 1, [4, 4])
            }
            if (f.art === "core") core(f)
            else if (f.art === "windows") loaded(f)
            else if (f.art === "gauge") loading(f)
            else if (f.art === "helper") helper(f)
            else if (f.art === "tools") workshop(f)
        }
        if (f.id === opened || f.id === hovered) {
            poly(roof(b), null, rgba(C.blue, 0.95), 2)
            line([P(b.x, b.y + b.d), P(b.x + b.w, b.y + b.d), P(b.x + b.w, b.y)], rgba(C.blue, 0.6), 2)
        }
    }

    // Prompts coming in: pink dots from off the machine's far end, along the waiting parcels' side of the road,
    // up to the door, as many and as fast as the prompt tokens the engine reads a second.
    function incoming(f) {
        var path = f.inPath || [], whole = pathLength(path), points = [], i
        if (!(f.inflowDots > 0) || path.length < 2 || whole <= 0) return
        for (i = 0; i < path.length; i++) points.push(P(path[i].x, path[i].y, 0.02))
        line(points, rgba(C.pink, 0.13), U * 0.09)
        for (i = 0; i < f.inflowDots; i++) {
            var travelled = (clock * f.inflowSpeed + i * whole / f.inflowDots) % whole
            var spot = along(path, travelled)
            var p = P(spot[0], spot[1], 0.12 + 0.05 * Math.sin(clock * 3 + i + 1.5))
            var fade = Math.min(1, travelled * 2.5, (whole - travelled) * 1.2)
            glow(p, U * 0.24, C.pink, 0.55 * fade)
            dot(p, 1.6, rgba("#FFE0F5", fade))
        }
    }

    // Whether a point is on a machine's ground rather than between machines, where the links run lower.
    function onGround(x, y) {
        for (var n = 0; n < scene.plots.length; n++) {
            var g = scene.plots[n]
            if (x >= g.x - 0.01 && x <= g.x + g.width + 0.01 && y >= g.y - 0.01 && y <= g.y + g.depth + 0.01) return true
        }
        return false
    }

    // A prefill helper at work: lime tiles along the roads from the helper to the model's door, as many and as
    // fast as the prompt tokens being read a second.
    function courier(k) {
        var path = k.path, whole = pathLength(path), i
        if (path.length < 2 || whole <= 0 || !(k.dots > 0)) return
        var tint = C[k.tone] || C.lime
        for (i = 0; i + 1 < path.length; i++) {
            var z0 = onGround((path[i].x + path[i + 1].x) / 2, (path[i].y + path[i + 1].y) / 2) ? 0.02 : -0.38
            line([P(path[i].x, path[i].y, z0), P(path[i + 1].x, path[i + 1].y, z0)], rgba(tint, 0.12), U * 0.1)
        }
        // The Wire view's parcels stand still, spread along the way, each as big as its call's answer.
        if (k.sizes && k.sizes.length) {
            for (i = 0; i < k.sizes.length; i++) {
                var at = along(path, whole * (0.2 + 0.6 * (i + 0.5) / k.sizes.length))
                parcel(at[0], at[1], onGround(at[0], at[1]) ? 0.05 : -0.35, tint, 0.16 + 0.5 * k.sizes[i])
            }
            return
        }
        for (i = 0; i < k.dots; i++) {
            var travelled = (clock * k.speed + i * whole / k.dots) % whole
            var spot = along(path, travelled), s = 0.13, z = onGround(spot[0], spot[1]) ? 0.07 : -0.33
            var fade = Math.min(1, travelled * 2.5, (whole - travelled) * 1.2)
            glow(P(spot[0], spot[1], z), U * 0.3, tint, 0.4 * fade)
            poly([P(spot[0] - s, spot[1] - s, z), P(spot[0] + s, spot[1] - s, z), P(spot[0] + s, spot[1] + s, z),
                  P(spot[0] - s, spot[1] + s, z)], rgba(tint, fade), rgba(C.background, 0.7 * fade), 0.6)
        }
    }

    // What moves on the road: the tokens a building writes, a parcel for each request it has just finished,
    // and the parcels waiting at its door.
    function flow(f) {
        if (f.art === "dark" || f.path.length < 2) return
        var whole = pathLength(f.path), points = [], i
        for (i = 0; i < f.path.length; i++) points.push(P(f.path[i].x, f.path[i].y, 0.02))
        line(points, rgba(C.blue, f.stream > 0.05 ? 0.16 : 0.05), U * 0.12)
        if (f.streamDots > 0 && whole > 0) {
            for (i = 0; i < f.streamDots; i++) {
                var travelled = (clock * f.streamSpeed + i * whole / f.streamDots) % whole
                var spot = along(f.path, travelled)
                var p = P(spot[0], spot[1], 0.12 + 0.05 * Math.sin(clock * 3 + i))
                var fade = Math.min(1, travelled * 2.5, (whole - travelled) * 1.2)
                glow(p, U * 0.26, C.blue, 0.5 * fade)
                dot(p, 1.7, rgba("#D6EEFF", fade))
            }
        }
        incoming(f)
        var gone = leaving[f.id] || []
        for (i = 0; i < gone.length; i++) {
            var since = clock - gone[i]
            if (since < 0 || since * 3.2 >= whole) continue
            var q = along(f.path, since * 3.2)
            parcel(q[0], q[1], 0.05, C.green, 0.24)
        }
        if (f.queue <= 0) return
        var shown = Math.min(f.queue, 6)
        for (i = shown - 1; i >= 0; i--) parcel(f.entry.x - 0.6 - 0.46 * i, f.lane, 0.03 + 0.03 * Math.sin(clock * 2 + i), C.amber)
        if (f.queue > shown) {
            var at = P(f.entry.x - 0.75 - 0.46 * shown, f.lane, 0.5)
            c.fillStyle = C.amber; c.font = "600 11px sans-serif"; c.textAlign = "center"; c.textBaseline = "alphabetic"
            c.fillText("+" + (f.queue - shown), at[0], at[1])
        }
    }

    // A building's label: a dark plate with a state dot, the model and what it is doing.
    function pillWidth(title, second) {
        c.font = "600 12.5px sans-serif"
        var first = c.measureText(title).width + 14
        c.font = "11px sans-serif"
        return Math.max(first, c.measureText(second).width) + 18
    }
    function pill(left, top, width, title, second, colour) {
        var x = Math.round(left), y = Math.round(top)
        plate(x, y, width, 37, 8)
        c.fillStyle = "rgba(12,17,29,0.86)"; c.fill()
        c.strokeStyle = white(0.09); c.lineWidth = 1; c.stroke()
        dot([x + 13, y + 13], 4, colour)
        c.textAlign = "left"; c.textBaseline = "middle"
        c.fillStyle = C.ink; c.font = "600 12.5px sans-serif"; c.fillText(title, x + 23, y + 13.5)
        c.fillStyle = C.muted; c.font = "11px sans-serif"; c.fillText(second, x + 9, y + 27.5)
        c.textBaseline = "alphabetic"
    }

    // Every label after everything that stands, so a name is never hidden behind a roof.
    function labels() {
        var plates = [], i
        var stage = view.width !== undefined ? view.width : 2 * view.originX + (scene.reach.left + scene.reach.right) * U
        var floor = view.height !== undefined ? view.height : 1e9
        // A building's label hangs on a leader from its own building: a straight line up from a dot in the middle
        // of its roof (or down from its bottom edge, when the label goes below) to the plate. The plate starts
        // right over the line, so its state dot sits on it, and runs to the right. It never covers a tower,
        // another label or another leader, nor does its leader cross another label, and it stays on the stage and
        // off what stands over it (`clear`): where its own place is taken it slides left along the line or moves
        // further from the building, whichever is the smaller move, and where there is no such place on its own
        // side it steps aside to the other side of its building. The buildings furthest right are labelled first,
        // since a plate runs to the right. A building zoomed out of view has no label.
        var towers = []
        for (i = 0; i < scene.plots.length; i++) for (var k = 0, all = fanTowers(scene.plots[i]); k < all.length; k++) {
            var t = all[k].block
            towers.push([P(t.x, t.y + t.d)[0], P(t.x, t.y, t.h)[1] - 6, P(t.x + t.w, t.y)[0], P(t.x + t.w, t.y + t.d)[1]])
        }
        // Labels keep off the power yard too, panel by panel and turbine by turbine.
        for (i = 0; i < scene.plots.length; i++) {
            var yp = scene.plots[i].panels || [], yt = scene.plots[i].turbines || []
            for (k = 0; k < yp.length; k++) {
                var pn = yp[k]
                towers.push([P(pn.x, pn.y + pn.d)[0], P(pn.x, pn.y)[1] - 6, P(pn.x + pn.w, pn.y)[0], P(pn.x + pn.w, pn.y + pn.d)[1]])
            }
            for (k = 0; k < yt.length; k++) {
                var tb = yt[k], tf = P(tb.x, tb.y), tt = P(tb.x, tb.y, 1.75), tr = U * 0.42
                towers.push([tt[0] - tr, tt[1] - tr, tt[0] + tr, tf[1]])
            }
            var yh = scene.plots[i].houses || []
            for (k = 0; k < yh.length; k++) {
                var hb = yh[k].glass || yh[k].block
                towers.push([P(hb.x, hb.y + hb.d)[0], P(hb.x, hb.y, hb.h + yh[k].roof)[1] - 20, P(hb.x + hb.w + 0.5, hb.y)[0], P(hb.x + hb.w, hb.y + hb.d)[1]])
                // And off the house's name beside it.
                var ytags = scene.plots[i].tags || []
                for (var q = 0; q < ytags.length; q++) {
                    var tg = ytags[q], dx = tg.x - hb.x - hb.w, dy = tg.y - hb.y
                    if (tg.text !== yh[k].title || dx < 0 || dx > 0.8 || dy < -0.2 || dy > 0.25) continue
                    var ts = P(tg.x, tg.y)
                    towers.push([ts[0], ts[1] - 2, ts[0] + Math.max(tg.text.length * 6.2, (tg.second || "").length * 5.6), ts[1] + 28])
                    break
                }
            }
        }
        var keepOff = clear || []
        // A machine's name: where it stands for each edge of its plot ({ x, y, align, lines, wide }), and the
        // rectangle it covers. Worked out before the labels, so a label keeps off where a name will be.
        function widest(lines) {
            var most = 0
            c.font = "11.5px sans-serif"
            for (var n = 0; n < lines.length; n++) most = Math.max(most, c.measureText(lines[n]).width)
            return most
        }
        // A machine zoomed out of view has no name on the stage.
        function nameShown(p) {
            var left = P(p.x, p.y + p.depth), back = P(p.x, p.y), front = P(p.x + p.width, p.y + p.depth), right = P(p.x + p.width, p.y)
            return !(right[0] <= 0 || left[0] >= stage || front[1] <= 0 || back[1] >= floor)
        }
        function nameSpot(p, label) {
            var left = P(p.x, p.y + p.depth), back = P(p.x, p.y), front = P(p.x + p.width, p.y + p.depth), right = P(p.x + p.width, p.y)
            c.font = "bold 15px sans-serif"
            var titleWidth = c.measureText(p.title).width
            var lines = [p.sub]
            if (label === "right") {
                var x = (right[0] + front[0]) / 2 - U * 1.1, room = stage - 10 - x
                if (widest(lines) > room) {
                    lines = p.sub.split(" · ")
                    if (widest(lines) > room) {
                        var broken = []
                        for (var n = 0; n < lines.length; n++) {
                            var parts = lines[n].split(", ")
                            for (var m = 0; m < parts.length; m++) broken.push(m + 1 < parts.length ? parts[m] + "," : parts[m])
                        }
                        lines = broken
                    }
                }
                var wide = Math.max(titleWidth, widest(lines))
                return { x: Math.max(10, Math.min(x, stage - 10 - wide)), y: (right[1] + front[1]) / 2 + U * 1.25,
                         align: "left", lines: lines, wide: wide }
            }
            if (label === "front") {
                return { x: (left[0] + front[0]) / 2 - 10, y: (left[1] + front[1]) / 2 + 32, align: "right",
                         lines: lines, wide: Math.max(titleWidth, widest(lines)) }
            }
            return { x: left[0], y: back[1] + 8, align: "left", lines: lines, wide: Math.max(titleWidth, widest(lines)) }
        }
        function nameBox(name) {
            var x0 = name.align === "right" ? name.x - name.wide : name.x
            return [x0, name.y - 13, x0 + name.wide, name.y + 4 + 16 * name.lines.length]
        }
        function chipBox(p) {
            var corner = P(p.tower.x, p.tower.y, p.tower.h)
            c.font = "600 11px sans-serif"
            var w = c.measureText(p.chip).width + 30
            return [corner[0] - w / 2, corner[1] - 34, corner[0] + w / 2, corner[1] - 12]
        }
        // The machines' names where they would stand, and the chips over hot machines: labels keep off them.
        var grounds = []
        for (i = 0; i < scene.plots.length; i++) {
            if (nameShown(scene.plots[i])) grounds.push(nameBox(nameSpot(scene.plots[i], scene.plots[i].label)))
            if (scene.plots[i].chip !== "") grounds.push(chipBox(scene.plots[i]))
        }
        var foot = function (f, below) {
            var b = f.block, middle = P(b.x + b.w / 2, b.y + b.d / 2, b.h)
            if (!below) return middle
            // Straight under the middle, on the building's bottom edge facing us.
            var corner = P(b.x + b.w, b.y + b.d), end = middle[0] <= corner[0] ? P(b.x, b.y + b.d) : P(b.x + b.w, b.y)
            var share = Math.abs(end[0] - corner[0]) < 0.01 ? 0 : (middle[0] - corner[0]) / (end[0] - corner[0])
            return [middle[0], corner[1] + (end[1] - corner[1]) * share]
        }
        var order = []
        for (i = 0; i < scene.buildings.length; i++) order.push({ index: i, anchor: foot(scene.buildings[i], scene.buildings[i].labelBelow) })
        order.sort(function (a, b) { return a.anchor[0] !== b.anchor[0] ? b.anchor[0] - a.anchor[0] : a.index - b.index })
        var overlap = function (a, o) { return a[0] < o[2] + 4 && a[2] > o[0] - 4 && a[1] < o[3] + 3 && a[3] > o[1] - 3 }
        var countOf = function (list, area) {
            var found = 0
            for (var k = 0; k < list.length; k++) if (overlap(area, list[k])) found++
            return found
        }
        var placed = [], lines = []
        for (var n = 0; n < order.length; n++) {
            var f = scene.buildings[order[n].index], b = f.block, home = order[n].anchor
            if (home[0] <= -40 || home[0] >= stage + 40 || home[1] <= -40 || home[1] >= floor + 40) continue
            var width = pillWidth(f.model, f.line)
            // The nearest place that is clear: as little further from the building as it can, and with the plate
            // over its leader where it can; a plate slides left along its leader before it climbs. Failing that,
            // the place on the stage that covers least, weighed by what it covers.
            var best = null, least = null
            var sides = [f.labelBelow === true, f.labelBelow !== true]
            for (var s = 0; s < 2; s++) {
                var below = sides[s], anchor = foot(f, below)
                // Stepping aside to the other side of the building costs more than any move on its own side.
                var aside = s === 0 ? 0 : 1000
                var natural = below ? anchor[1] + 12 : P(b.x, b.y, b.h)[1] - (f.art === "desks" ? 20 : 10) - 37
                for (var step = 0; step <= 30; step++) {
                    if (best && best.cost <= aside + step * 8) break
                    var top = natural + (below ? 1 : -1) * step * 8
                    if (top < 4 || top + 37 > floor - 4) break
                    var end = below ? top : top + 37
                    var leader = [anchor[0] - 1, Math.min(anchor[1], end), anchor[0] + 1, Math.max(anchor[1], end)]
                    for (var slide = 0; slide <= Math.max(0, width - 26); slide += 12) {
                        var cost = aside + step * 8 + slide * 0.6
                        if (best && best.cost <= cost) continue
                        var left = anchor[0] - 13 - slide
                        var area = [left, top, left + width, top + 37]
                        if (left < 8 || area[2] > stage - 8) continue
                        // How much is covered: another label or what stands over the stage is the worst, a leader
                        // passing behind a label (they are drawn first) the least.
                        var covered = 10 * countOf(plates, area) + countOf(plates, leader) + 2 * countOf(lines, area)
                            + countOf(towers, area) + 10 * countOf(keepOff, area) + 10 * countOf(grounds, area) + 3 * countOf(grounds, leader)
                        var candidate = { cost: cost, below: below, anchor: anchor, left: left, top: top }
                        if (covered === 0) best = candidate
                        else if (!least || covered < least.covered || (covered === least.covered && cost < least.cost)) {
                            candidate.covered = covered; least = candidate
                        }
                    }
                }
                if (best) break
            }
            var pick = best || least
            var sideBelow = pick ? pick.below : f.labelBelow === true
            var at = pick ? pick.anchor : home
            var fallback = sideBelow ? at[1] + 12 : P(b.x, b.y, b.h)[1] - 10 - 37
            var x0 = pick ? pick.left : Math.max(8, Math.min(at[0] - 13, stage - 8 - width))
            var y0 = pick ? pick.top : Math.max(4, Math.min(fallback, floor - 4 - 37))
            var tip = sideBelow ? y0 : y0 + 37
            plates.push([x0, y0, x0 + width, y0 + 37])
            lines.push([at[0] - 1, Math.min(at[1], tip), at[0] + 1, Math.max(at[1], tip)])
            placed.push({ index: order[n].index, f: f, anchor: at, end: tip, left: x0, top: y0, width: width })
        }
        // Every leader first, so a line that has to pass a label goes behind it; the plates in the scene's order.
        for (n = 0; n < placed.length; n++) {
            var l = placed[n], colour = tone(l.f.tone)
            line([l.anchor, [l.anchor[0], l.end]], rgba(colour, 0.75), 1.3)
            dot(l.anchor, 3, colour)
            c.strokeStyle = "rgba(12,17,29,0.9)"; c.lineWidth = 1.2; c.stroke()
        }
        placed.sort(function (a, b) { return a.index - b.index })
        for (n = 0; n < placed.length; n++) {
            var q = placed[n]
            pill(q.left, q.top, q.width, q.f.model, q.f.line, tone(q.f.tone))
        }
        plates = plates.concat(lines).concat(keepOff)
        for (i = 0; i < scene.plots.length; i++) {
            var hot = scene.plots[i]
            if (hot.chip === "") continue
            var corner = P(hot.tower.x, hot.tower.y, hot.tower.h)
            c.font = "600 11px sans-serif"
            var w = c.measureText(hot.chip).width + 30, x = corner[0] - w / 2, y = corner[1] - 34
            // Over its tower, and above a label that is already there.
            for (var lifts = 0; lifts < 3; lifts++) {
                var under = null
                for (var q = 0; q < plates.length; q++) {
                    var e = plates[q]
                    if (x < e[2] + 4 && x + w > e[0] - 4 && y < e[3] + 3 && y + 22 > e[1] - 3) { under = e; break }
                }
                if (!under || under[1] - 4 - 22 < 4) break
                y = under[1] - 4 - 22
            }
            plates.push([x, y, x + w, y + 22])
            plate(x, y, w, 22, 11)
            c.fillStyle = "rgba(40,28,12,0.92)"; c.fill()
            c.strokeStyle = rgba(C.amber, 0.7); c.lineWidth = 1; c.stroke()
            poly([[x + 14, y + 5.5], [x + 19.5, y + 15.5], [x + 8.5, y + 15.5]], C.amber)
            c.textAlign = "left"; c.textBaseline = "alphabetic"; c.fillStyle = "#FFE3BD"; c.font = "600 11px sans-serif"
            c.fillText(hot.chip, x + 24, y + 15)
        }
        // A machine's name stands by an edge of its plot: this machine's beside its upper left edge, another's
        // under its lower right or its lower left edge. Under the lower right edge a long line is broken where
        // it would run off the stage. Where the campus was arranged so that the name would land on a label, it
        // takes the other edge, or moves down until it is clear.
        for (i = 0; i < scene.plots.length; i++) {
            var p = scene.plots[i]
            var right = P(p.x + p.width, p.y)
            if (!nameShown(p)) continue
            var spot = function (label) { return nameSpot(p, label) }
            var box = nameBox
            var hitBy = function (name) {
                var area = box(name)
                for (var k = 0; k < plates.length; k++) {
                    var o = plates[k]
                    if (area[0] < o[2] + 4 && area[2] > o[0] - 4 && area[1] < o[3] + 3 && area[3] > o[1] - 3) return o
                }
                return null
            }
            // Under the lower right edge there is often room nearer the stage's edge, above what is in the way.
            var raised = function (name) {
                var found = hitBy(name)
                if (name.align !== "left" || !found) return null
                var moved = { x: Math.max(name.x, stage - 10 - name.wide), y: found[1] - 10 - 16 * name.lines.length,
                              align: name.align, lines: name.lines, wide: name.wide }
                return moved.y - 13 >= right[1] && !hitBy(moved) ? moved : null
            }
            var chosen = spot(p.label)
            if (p.label !== "left" && hitBy(chosen)) {
                var other = spot(p.label === "right" ? "front" : "right")
                var lifted = raised(chosen)
                if (lifted) {
                    chosen = lifted
                } else if (!hitBy(other)) {
                    chosen = other
                } else if (raised(other)) {
                    chosen = raised(other)
                } else {
                    // Down until it is clear, while it stays on the stage.
                    var lowered = { x: chosen.x, y: chosen.y, align: chosen.align, lines: chosen.lines, wide: chosen.wide }
                    for (var moves = 0; moves < 6; moves++) {
                        var found = hitBy(lowered)
                        if (!found) break
                        lowered.y = found[3] + 17
                    }
                    if (box(lowered)[3] <= floor - 4) chosen = lowered
                }
            }
            plates.push(box(chosen))
            c.textAlign = chosen.align; c.textBaseline = "alphabetic"
            c.fillStyle = p.online ? C.ink : C.muted; c.font = "bold 15px sans-serif"
            c.fillText(p.title, chosen.x, chosen.y)
            c.fillStyle = C.muted; c.font = "11.5px sans-serif"
            for (var row = 0; row < chosen.lines.length; row++) c.fillText(chosen.lines[row], chosen.x, chosen.y + 16 * (row + 1))
        }
    }

    // MARK: Coding agents (as CampusPainter.draw(house:) on the Mac)

    // A coding agent's house: walls, a pointed roof (a ribbed container in Docker), a window per session lit in
    // what it does, an annex per subagent at work, and the agent's mark on a sign above the roof.
    function drawHouse(house) {
        var b = house.block, edge = white(0.10), i, colour
        if (house.shape === "container") {
            box(b.x, b.y, b.w, b.d, 0, b.h, "#2F4468", "#25385A", "#1C2B47", rgba("#78AAE6", 0.25))
            for (i = 1; i < 9; i++) line([P(b.x + i / 9 * b.w, b.y + b.d, 0.05), P(b.x + i / 9 * b.w, b.y + b.d, b.h - 0.05)], rgba("#82AAE6", 0.22), 1)
            for (i = 1; i < 4; i++) line([P(b.x + b.w, b.y + b.d - i / 4 * b.d, 0.05), P(b.x + b.w, b.y + b.d - i / 4 * b.d, b.h - 0.05)], rgba("#82AAE6", 0.18), 1)
            for (i = 0; i < house.windows.length; i++) {
                var win = house.windows[i], u = (i + 0.5) / house.windows.length
                var spot = P(b.x + b.w * (0.12 + 0.76 * u), b.y + b.d, b.h * 0.5)
                colour = tone(win.tone)
                oval(spot[0], spot[1], U * 0.14, U * 0.14, rgba(colour, win.lit ? 0.75 + 0.2 * Math.sin(clock * 2.4 + i) : 0.3))
                if (win.lit) glow(spot, U * 0.7, colour, 0.3)
            }
        } else {
            var h = b.h, r = house.roof
            poly([P(b.x, b.y + b.d), P(b.x + b.w, b.y + b.d), P(b.x + b.w, b.y + b.d, h), P(b.x, b.y + b.d, h)], "#232D47", edge)
            poly([P(b.x + b.w, b.y), P(b.x + b.w, b.y + b.d), P(b.x + b.w, b.y + b.d, h), P(b.x + b.w, b.y, h)], "#1A2238", edge)
            // The roof's ridge runs left to right: the one shape no engine's building has.
            poly([P(b.x, b.y, h), P(b.x + b.w, b.y, h), P(b.x + b.w, b.y + b.d / 2, h + r), P(b.x, b.y + b.d / 2, h + r)], "#3A4566", edge)
            poly([P(b.x + b.w, b.y, h), P(b.x + b.w, b.y + b.d, h), P(b.x + b.w, b.y + b.d / 2, h + r)], "#222B44", edge)
            poly([P(b.x, b.y + b.d / 2, h + r), P(b.x + b.w, b.y + b.d / 2, h + r), P(b.x + b.w, b.y + b.d, h), P(b.x, b.y + b.d, h)], "#46527A", edge)
            var count = house.windows.length
            for (i = 0; i < count; i++) {
                var w = house.windows[i], u0 = 0.1 + i * (0.8 / count) + 0.04, u1 = 0.1 + (i + 1) * (0.8 / count) - 0.04
                colour = tone(w.tone)
                poly(wallLeft(b, u0, u1, 0.22, 0.78), rgba(colour, w.lit ? 0.75 + 0.2 * Math.sin(clock * 2.4 + i) : 0.35))
                if (w.lit) glow(P(b.x + (u0 + u1) / 2 * b.w, b.y + b.d, 0.5 * h), U * 0.7, colour, 0.28)
            }
        }
        for (i = 0; i < (house.annexes || []).length; i++) {
            var annex = house.annexes[i], a = { x: b.x + b.w + 0.08, y: b.y + 0.12 + i * 0.5, w: 0.42, d: 0.4, h: 0.42 }
            colour = tone(annex.tone)
            box(a.x, a.y, a.w, a.d, 0, a.h, "#3A4566", "#232D47", "#1A2238", edge)
            poly(wallLeft(a, 0.24, 0.76, 0.28, 0.76), rgba(colour, annex.lit ? 0.85 : 0.35))
            if (annex.lit) glow(P(a.x + a.w / 2, a.y + a.d, 0.22), U * 0.5, colour, 0.25)
        }
        var ridge = P(b.x + b.w / 2, b.y + b.d / 2, b.h + house.roof)
        sign(ridge[0], ridge[1] - (house.shape === "container" ? 12 : 10), house.mark)
        if (house.id === hovered) line([P(b.x, b.y + b.d), P(b.x + b.w, b.y + b.d), P(b.x + b.w, b.y)], rgba(C.blue, 0.8), 2)
    }

    // The agent's mark on a light plate: its identity, never a state colour.
    function sign(mx, my, mark) {
        var w = Math.max(22, mark.length * 7.4 + 11), h = 17
        var x0 = Math.round(mx - w / 2), y0 = Math.round(my - h / 2)
        poly([[x0, y0], [x0 + w, y0], [x0 + w, y0 + h], [x0, y0 + h]], rgba(C.ink, 0.94))
        c.fillStyle = C.background; c.font = "bold 11px sans-serif"; c.textAlign = "center"; c.textBaseline = "alphabetic"
        c.fillText(mark, mx, y0 + 12.5)
    }

    // A VM's glass case: its floor, drawn before the house in it, then its walls and lid, after.
    function glassFloor(g) {
        poly([P(g.x, g.y), P(g.x + g.w, g.y), P(g.x + g.w, g.y + g.d), P(g.x, g.y + g.d)], rgba(C.blue, 0.06), rgba(C.blue, 0.35), 1, [4, 3])
        line([P(g.x, g.y), P(g.x, g.y, g.h)], rgba("#96C8FF", 0.25), 1)
    }
    function glassFront(g) {
        var ink = rgba("#96C8FF", 0.45)
        poly([P(g.x, g.y + g.d), P(g.x + g.w, g.y + g.d), P(g.x + g.w, g.y + g.d, g.h), P(g.x, g.y + g.d, g.h)], rgba("#78B4FF", 0.07), ink)
        poly([P(g.x + g.w, g.y), P(g.x + g.w, g.y + g.d), P(g.x + g.w, g.y + g.d, g.h), P(g.x + g.w, g.y, g.h)], rgba("#78B4FF", 0.05), ink)
        poly([P(g.x, g.y, g.h), P(g.x + g.w, g.y, g.h), P(g.x + g.w, g.y + g.d, g.h), P(g.x, g.y + g.d, g.h)], rgba("#78B4FF", 0.05), ink)
        line([P(g.x + 0.15 * g.w, g.y + g.d, g.h * 0.85), P(g.x + 0.4 * g.w, g.y + g.d, g.h * 0.85)], white(0.25), 1.5)
    }

    // A beam from an agent's house to the building a session waits on, its dashes running toward it.
    function drawBeam(beam) {
        var from = P(beam.from.x, beam.from.y, beam.fromZ), to = P(beam.to.x, beam.to.y, beam.toZ)
        var points = beamPoints(from, to, U), colour = tone(beam.tone)
        line(points, rgba(colour, 0.16), 6)
        line(points, rgba(colour, 0.9), 1.8, [5, 8], -clock * 22)
        glow(to, U * 0.8, colour, 0.4)
        dot(to, 2.6, colour)
    }

    // MARK: The power yard

    // A solar panel on two short legs, tilted toward the viewer: one cell per core, or four for a panel that
    // stands for several, each lit with its load. A core on the 3D V-Cache stands on a pink layer of cache.
    function drawPanel(q, dim) {
        var tint = q.kind === "E" ? C.green : C.blue, stacked = q.kind === "V"
        var base = stacked ? 0.2 : 0.06, back = base + 0.26, front = base + 0.08
        function S(u, v, lift) { return P(q.x + u * q.w, q.y + v * q.d, back + (front - back) * v + (lift || 0)) }
        var middle = P(q.x + q.w / 2, q.y + q.d / 2)
        oval(middle[0], middle[1], q.w * U * 0.75, q.w * U * 0.32, black(0.22))
        line([P(q.x + q.w * 0.25, q.y + q.d * 0.7), S(0.25, 0.7)], "#3A4868", 1.2)
        line([P(q.x + q.w * 0.75, q.y + q.d * 0.7), S(0.75, 0.7)], "#3A4868", 1.2)
        if (stacked) {
            box(q.x + 0.03, q.y + 0.03, q.w - 0.06, q.d - 0.06, 0.04, 0.13, "#3A2347", "#4A2A57", "#33203F", rgba(C.pink, dim ? 0.2 : 0.55))
            line([P(q.x + 0.03, q.y + q.d - 0.03, 0.105), P(q.x + q.w - 0.03, q.y + q.d - 0.03, 0.105)], rgba(C.pink, dim ? 0.3 : 0.9), 1.4)
        }
        // The panel's edge, then its cells.
        poly([S(0, 1), S(1, 1), S(1, 1, -0.06), S(0, 1, -0.06)], "#0E1628")
        poly([S(1, 0), S(1, 1), S(1, 1, -0.06), S(1, 0, -0.06)], "#0B1222")
        var cells = Math.max(1, q.cells.length), columns = cells === 1 ? 1 : 2, rows = cells === 1 ? 1 : 2, average = 0
        for (var k = 0; k < q.cells.length; k++) {
            var load = dim ? 0 : Math.max(0, q.cells[k])
            average += load / cells
            var column = k % columns, row = Math.floor(k / columns)
            var u0 = column / columns + 0.03, u1 = (column + 1) / columns - 0.03
            var v0 = row / rows + 0.05, v1 = (row + 1) / rows - 0.05
            poly([S(u0, v0), S(u1, v0), S(u1, v1), S(u0, v1)], mix(cells > 1 ? "#0F1930" : "#14213C", tint, 0.08 + 0.72 * load))
            var strips = cells === 1 ? 3 : 2
            for (var strip = 1; strip < strips; strip++) {
                var u = u0 + (u1 - u0) * strip / strips
                line([S(u, v0), S(u, v1)], white(0.07 + 0.08 * load), 0.8)
            }
            line([S(u0, (v0 + v1) / 2), S(u1, (v0 + v1) / 2)], white(0.06 + 0.06 * load), 0.8)
        }
        poly([S(0, 0), S(1, 0), S(1, 1), S(0, 1)], null, rgba(tint, dim ? 0.15 : cells > 1 ? 0.75 : 0.5), cells > 1 ? 1.4 : 1)
        if (!dim) glow(S(0.5, 0.45, 0.1), U * (0.35 + 0.45 * average), tint, 0.08 + 0.3 * average)
    }

    // The 3D V-Cache beside its cores: a pink battery block with the cache's size over it.
    function drawCache(cache, dim) {
        var b = cache.block
        box(b.x, b.y, b.w, b.d, 0, b.h, "#3A2347", "#2E1C3A", "#251731", rgba(C.pink, dim ? 0.2 : 0.6))
        for (var level = 0; level < 4; level++) {
            var v = 0.14 + level * 0.2
            poly(wallLeft(b, 0.18, 0.82, v, v + 0.12), dim ? white(0.06) : rgba(C.pink, 0.85))
        }
        box(b.x + b.w * 0.3, b.y + b.d * 0.3, b.w * 0.4, b.d * 0.4, b.h, 0.08, "#F7B5E6", "#C06AA8", "#9A4F87")
        if (!dim) glow(P(b.x + b.w / 2, b.y + b.d / 2, b.h), U * 0.8, C.pink, 0.22)
        if (U < yardWriting) return
        var top = P(b.x + b.w / 2, b.y + b.d / 2, b.h + 0.5)
        c.font = "bold 11px sans-serif"; c.textAlign = "center"; c.textBaseline = "alphabetic"; c.fillStyle = "#F7B5E6"
        c.fillText(cache.label, top[0], top[1] - 4)
    }

    // A wind turbine: a few of one GPU's cores, turning with the card's load and brighter the busier it is.
    function drawTurbine(t, dim) {
        var foot = P(t.x, t.y), top = P(t.x, t.y, 1.75), s = U
        oval(foot[0], foot[1], s * 0.16, s * 0.07, black(0.3))
        poly([[foot[0] - 2.2, foot[1]], [foot[0] + 2.2, foot[1]], [top[0] + 0.9, top[1]], [top[0] - 0.9, top[1]]], dim ? "#4A5672" : "#AEBBD3")
        poly([foot, [foot[0] + 2.2, foot[1]], [top[0] + 0.9, top[1]], top], dim ? "#3A4560" : "#7F8DA8")
        var load = dim ? 0 : Math.max(0, t.load)
        if (!dim) glow(top, s * (0.25 + 0.35 * load), C.blue, 0.1 + 0.35 * load)
        var turn = (dim ? 0 : clock * t.spin) + t.phase, r = s * 0.42
        for (var blade = 0; blade < 3; blade++) {
            var angle = turn + blade * 2.094
            var tip = [top[0] + Math.cos(angle) * r, top[1] + Math.sin(angle) * r]
            var side = [top[0] + Math.cos(angle + 0.25) * r * 0.3, top[1] + Math.sin(angle + 0.25) * r * 0.3]
            poly([top, side, tip], dim ? "#56627C" : mix("#56627C", "#F2F6FF", 0.25 + 0.75 * load))
        }
        dot(top, 2.3, dim ? "#56627C" : "#E8EDF7")
    }

    // The names on the yard's ground: each group of panels and each GPU's turbines, with what one stands for.
    // Ground writing under the power yard. Tags nearest the viewer go first; a tag that would run into one
    // already written is left out (hover still says it), and so is a second line. Same sums as the Mac.
    function yardTags() {
        if (U < yardWriting) return
        c.textAlign = "left"; c.textBaseline = "alphabetic"
        var taken = [], all = []
        function free(x, y, w, h) {
            for (var k = 0; k < taken.length; k++) {
                var r = taken[k]
                if (x < r[0] + r[2] + 4 && r[0] < x + w + 4 && y < r[1] + r[3] && r[1] < y + h) return false
            }
            return true
        }
        for (var i = 0; i < scene.plots.length; i++) {
            var tags = scene.plots[i].tags || []
            for (var j = 0; j < tags.length; j++) all.push({ plot: scene.plots[i], tag: tags[j], spot: P(tags[j].x, tags[j].y) })
        }
        all.sort(function (a, b) { return b.spot[1] - a.spot[1] })
        for (var n = 0; n < all.length; n++) {
            var plot = all[n].plot, tag = all[n].tag, spot = all[n].spot
            var first = tag.text.length * 6.2
            if (!free(spot[0], spot[1], first, 13)) continue
            taken.push([spot[0], spot[1], first, 13])
            c.font = "bold 10.5px sans-serif"
            c.fillStyle = !plot.online ? C.muted : tag.tone === "pink" ? "#F7B5E6" : "#C9D3E6"
            c.fillText(tag.text, spot[0], spot[1] + 11)
            var second = (tag.second || "").length * 5.6
            if (tag.second && free(spot[0], spot[1] + 13, second, 13)) {
                taken.push([spot[0], spot[1] + 13, second, 13])
                c.font = "10px sans-serif"; c.fillStyle = C.muted
                c.fillText(tag.second, spot[0], spot[1] + 24)
            }
        }
    }

    // The whole campus, in the order the Mac draws it.
    var i, j
    if (layer === "writing") { yardTags(); labels(); return }
    ground()
    for (i = 0; i < scene.links.length; i++) drawLink(scene.links[i])
    for (i = 0; i < scene.plots.length; i++) drawGround(scene.plots[i])
    for (i = 0; i < scene.plots.length; i++) {
        for (j = 0; j < scene.plots[i].lamps.length; j++) drawLamp(scene.plots[i].lamps[j], scene.plots[i].online)
    }
    for (i = 0; i < scene.buildings.length; i++) flow(scene.buildings[i])
    for (i = 0; i < (scene.couriers || []).length; i++) courier(scene.couriers[i])

    // Everything that stands up, from the back of the campus to the front.
    var standing = []
    for (i = 0; i < scene.plots.length; i++) {
        var plot = scene.plots[i], all = fanTowers(plot)
        for (j = 0; j < all.length; j++) {
            var t = all[j].block
            standing.push({ depth: t.x + t.y + t.w / 2 + t.d / 2, kind: "tower", what: plot, tower: all[j] })
        }
        for (j = 0; j < plot.trees.length; j++) {
            standing.push({ depth: plot.trees[j].x + plot.trees[j].y, kind: "tree", what: plot.trees[j], dim: !plot.online })
        }
        var yard = plot.panels || []
        for (j = 0; j < yard.length; j++) standing.push({ depth: yard[j].x + yard[j].y + 0.3, kind: "panel", what: yard[j], dim: !plot.online })
        yard = plot.caches || []
        for (j = 0; j < yard.length; j++) {
            var cb = yard[j].block
            standing.push({ depth: cb.x + cb.y + cb.w / 2 + cb.d / 2, kind: "cache", what: yard[j], dim: !plot.online })
        }
        yard = plot.turbines || []
        for (j = 0; j < yard.length; j++) standing.push({ depth: yard[j].x + yard[j].y, kind: "turbine", what: yard[j], dim: !plot.online })
        yard = plot.houses || []
        for (j = 0; j < yard.length; j++) {
            var hb2 = yard[j].block, glass = yard[j].glass
            if (glass) {
                standing.push({ depth: glass.x + glass.y, kind: "glassFloor", what: glass })
                standing.push({ depth: glass.x + glass.y + glass.w + glass.d, kind: "glassFront", what: glass })
            }
            standing.push({ depth: hb2.x + hb2.y + hb2.w / 2 + hb2.d / 2, kind: "house", what: yard[j] })
        }
    }
    for (i = 0; i < scene.buildings.length; i++) {
        standing.push({ depth: scene.buildings[i].x + scene.buildings[i].y, kind: "building", what: scene.buildings[i] })
    }
    if (guide) standing.push({ depth: guide.x + guide.y, kind: "guide", what: guide })
    standing.sort(function (a, b) { return a.depth - b.depth })
    for (i = 0; i < standing.length; i++) {
        var item = standing[i]
        if (item.kind === "tower") drawTower(item.what, item.tower)
        else if (item.kind === "tree") drawTree(item.what, item.dim)
        else if (item.kind === "panel") drawPanel(item.what, item.dim)
        else if (item.kind === "cache") drawCache(item.what, item.dim)
        else if (item.kind === "turbine") drawTurbine(item.what, item.dim)
        else if (item.kind === "house") drawHouse(item.what)
        else if (item.kind === "glassFloor") glassFloor(item.what)
        else if (item.kind === "glassFront") glassFront(item.what)
        else if (item.kind === "guide") {
            var foot = P(item.what.x, item.what.y, 0)
            drawGizmo(c, foot[0], foot[1], U * guideSize, clock, item.what.walking, item.what.facing, item.what.speaking)
        }
        else drawBuilding(item.what)
    }
    for (i = 0; i < (scene.beams || []).length; i++) drawBeam(scene.beams[i])
    if (layer === "scene") return
    yardTags()
    labels()
}
