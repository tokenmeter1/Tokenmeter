.pragma library

// Gizmo as the Gizmo page and the Machine Room's speech bubble draw it: the android from the campus
// (CampusPainter.js drawGizmo) front-on, with its evolutions, moods and wardrobe. Keep in step with
// GizmoAvatar.swift, which draws the same figure on the Mac.

var C = { violet: "#9675FF", blue: "#48B8FF", pink: "#F07FD2", green: "#42D6A4", amber: "#FFB45C", red: "#FF6378",
          grey: "#6C7A94", ink: "#E8EDF7", gold: "#FFD36B", visor: "#121829", pack: "#2A3650", steel: "#C9D2E6",
          plate: "#F2F4FB", torso: "#E3E8F7", limb: "#AEB8D4", vest: "#FF9E3D" }

// Where the needle points (0 far left, 1 far right) and the dial's colour, for each mood.
var moods = {
    bored: { needle: 0.08, dial: C.grey },
    content: { needle: 0.3, dial: C.blue },
    busy: { needle: 0.5, dial: C.blue },
    concerned: { needle: 0.72, dial: C.amber },
    overwhelmed: { needle: 0.94, dial: C.red }
}

function rgba(hex, opacity) {
    return "rgba(" + parseInt(hex.substr(1, 2), 16) + "," + parseInt(hex.substr(3, 2), 16) + "," + parseInt(hex.substr(5, 2), 16)
        + "," + Math.max(0, Math.min(1, opacity)).toFixed(3) + ")"
}

// Draws Gizmo with its feet at (gx, gy), `s` pixels from feet to the top of its head. `o` holds stage (0 to 3),
// mood, wear (accessory names), clock (seconds, for the fans, needle and blink) and still (no motion).
function draw(c, gx, gy, s, o) {
    var stage = Math.max(0, Math.min(3, o.stage || 0)), mood = moods[o.mood] || moods.bored
    var t = o.clock || 0, wear = o.wear || []
    function has(name) { return wear.indexOf(name) >= 0 }
    function X(f) { return gx + f * s }
    function Y(f) { return gy - f * s }
    function path(points, close) {
        c.beginPath()
        for (var i = 0; i < points.length; i++) {
            if (i === 0) c.moveTo(points[i][0], points[i][1]); else c.lineTo(points[i][0], points[i][1])
        }
        if (close) c.closePath()
    }
    function line(points, stroke, width) {
        path(points, false)
        c.strokeStyle = stroke; c.lineWidth = width; c.lineCap = "round"; c.lineJoin = "round"; c.stroke()
    }
    function poly(points, fill) { path(points, true); c.fillStyle = fill; c.fill() }
    function dot(x, y, radius, fill) { c.beginPath(); c.arc(x, y, radius, 0, Math.PI * 2, false); c.closePath(); c.fillStyle = fill; c.fill() }
    function ring(x, y, radius, stroke, width) {
        c.beginPath(); c.arc(x, y, radius, 0, Math.PI * 2, false); c.closePath(); c.strokeStyle = stroke; c.lineWidth = width; c.stroke()
    }
    function arc(x, y, radius, from, to, stroke, width) {
        c.beginPath(); c.arc(x, y, radius, from, to, false); c.strokeStyle = stroke; c.lineWidth = width; c.lineCap = "round"; c.stroke()
    }
    function box(x, y, w, h, r, fill, stroke, width) {
        r = Math.min(r, w / 2, h / 2)
        c.beginPath(); c.moveTo(x + r, y)
        c.arcTo(x + w, y, x + w, y + h, r); c.arcTo(x + w, y + h, x, y + h, r)
        c.arcTo(x, y + h, x, y, r); c.arcTo(x, y, x + w, y, r); c.closePath()
        if (fill) { c.fillStyle = fill; c.fill() }
        if (stroke) { c.strokeStyle = stroke; c.lineWidth = width || 1; c.stroke() }
    }
    function oval(x, y, rx, ry, fill, stroke, width) {
        c.save(); c.translate(x, y); c.scale(1, ry / rx)
        c.beginPath(); c.arc(0, 0, rx, 0, Math.PI * 2, false); c.closePath(); c.restore()
        if (fill) { c.fillStyle = fill; c.fill() }
        if (stroke) { c.strokeStyle = stroke; c.lineWidth = width; c.stroke() }
    }
    function glow(x, y, radius, hex, opacity) {
        var g = c.createRadialGradient(x, y, 0, x, y, radius)
        g.addColorStop(0, rgba(hex, opacity)); g.addColorStop(1, rgba(hex, 0))
        dot(x, y, radius, g)
    }
    function fan(x, y, radius, spin) {
        dot(x, y, radius, C.visor)
        ring(x, y, radius, rgba(C.blue, 0.8), s * 0.012)
        for (var blade = 0; blade < 3; blade++) {
            var a = spin + blade * 2.09
            line([[x, y], [x + Math.cos(a) * radius * 0.78, y + Math.sin(a) * radius * 0.78]], C.blue, s * 0.02)
        }
    }

    var trim = [C.violet, C.blue, C.amber, C.gold][stage]
    var bob = o.still ? 0 : Math.sin(t * 1.6) * s * 0.012

    oval(gx, gy, s * 0.26, s * 0.06, "rgba(0,0,0,0.4)")
    // Prime glows.
    if (stage >= 3) glow(gx, Y(0.55), s * 0.75, C.gold, 0.18)

    // Behind the body.
    if (has("Cape")) {
        poly([[X(-0.17), Y(0.63)], [X(0.17), Y(0.63)], [X(0.27), Y(0.1)], [X(0.1), Y(0.14)], [X(0), Y(0.08)],
              [X(-0.1), Y(0.14)], [X(-0.27), Y(0.1)]], C.violet)
        poly([[X(-0.17), Y(0.63)], [X(0.17), Y(0.63)], [X(0.2), Y(0.5)], [X(-0.2), Y(0.5)]], "#6952B3")
    }
    if (has("Jetpack")) {
        for (var side = -1; side <= 1; side += 2) {
            box(X(side * 0.23 - 0.06), Y(0.66), s * 0.12, s * 0.3, s * 0.05, "#5A6782", rgba(C.ink, 0.5), 1)
            box(X(side * 0.23 - 0.04), Y(0.6), s * 0.08, s * 0.04, s * 0.02, C.amber)
            var flame = 0.1 + (o.still ? 0 : 0.03 * Math.sin(t * 20 + side))
            poly([[X(side * 0.23 - 0.04), Y(0.36)], [X(side * 0.23), Y(0.36 - flame)], [X(side * 0.23 + 0.04), Y(0.36)]], C.amber)
            poly([[X(side * 0.23 - 0.02), Y(0.36)], [X(side * 0.23), Y(0.36 - flame * 0.6)], [X(side * 0.23 + 0.02), Y(0.36)]], "#FFF2C4")
        }
    }
    if (stage >= 2) {
        // Turbo and up: a fan pack, its two fans peeking out past the shoulders like a machine tower's roof fan.
        box(X(-0.29), Y(0.7), s * 0.58, s * 0.2, s * 0.06, C.pack, rgba(C.blue, 0.5), 1)
        fan(X(-0.25), Y(0.6), s * 0.065, -t * 7)
        fan(X(0.25), Y(0.6), s * 0.065, t * 7)
    }
    if (has("Slayer's Sword")) {
        line([[X(0.12), Y(0.4)], [X(0.32), Y(1.02)]], C.steel, s * 0.04)
        line([[X(0.32), Y(1.02)], [X(0.335), Y(1.07)]], "#FFFFFF", s * 0.03)
        line([[X(0.1), Y(0.5)], [X(0.22), Y(0.46)]], C.gold, s * 0.035)
    }

    // Legs; from Mk II, boots with a lit sole.
    line([[X(-0.08), Y(0.3)], [X(-0.08), Y(0.02)]], C.limb, s * 0.085)
    line([[X(0.08), Y(0.3)], [X(0.08), Y(0.02)]], C.limb, s * 0.085)
    if (stage >= 1) {
        for (var foot = -1; foot <= 1; foot += 2) {
            box(X(foot * 0.08 - 0.06), Y(0.07), s * 0.12, s * 0.07, s * 0.03, C.steel)
            box(X(foot * 0.08 - 0.05), Y(0.02), s * 0.1, s * 0.015, s * 0.007, trim)
        }
    }

    // Arms; the right one lifts when it holds something.
    var holding = has("Night Lantern") || has("Trusty Wrench") || has("Magnifying Glass") || has("Laser Pointer")
    var left = [X(-0.27), Y(0.36) - bob], right = holding ? [X(0.33), Y(0.46) - bob] : [X(0.27), Y(0.36) - bob]
    line([[X(-0.2), Y(0.56) - bob], left], C.limb, s * 0.07)
    line([[X(0.2), Y(0.56) - bob], right], C.limb, s * 0.07)
    dot(left[0], left[1], s * 0.04, C.limb)
    dot(right[0], right[1], s * 0.04, C.limb)

    // Body.
    var top = Y(0.64) - bob
    box(X(-0.18), top, s * 0.36, s * 0.36, s * 0.1, C.torso)
    box(X(-0.18), top + s * 0.26, s * 0.36, s * 0.1, s * 0.05, "rgba(16,21,34,0.08)")
    if (has("Hi-Vis Vest")) {
        c.save()
        box(X(-0.18), top, s * 0.36, s * 0.36, s * 0.1)
        c.clip()
        poly([[X(-0.2), top], [X(-0.06), top], [X(-0.04), top + s * 0.4], [X(-0.2), top + s * 0.4]], C.vest)
        poly([[X(0.2), top], [X(0.06), top], [X(0.04), top + s * 0.4], [X(0.2), top + s * 0.4]], C.vest)
        line([[X(-0.18), top + s * 0.24], [X(-0.05), top + s * 0.24]], C.plate, s * 0.03)
        line([[X(0.05), top + s * 0.24], [X(0.18), top + s * 0.24]], C.plate, s * 0.03)
        c.restore()
    }
    if (stage >= 1) {
        // Mk II and up: shoulder caps, and load bars on the chest like a machine tower's, filling with the mood.
        box(X(-0.25), top + s * 0.02, s * 0.12, s * 0.07, s * 0.035, C.steel)
        box(X(0.13), top + s * 0.02, s * 0.12, s * 0.07, s * 0.035, C.steel)
        box(X(-0.1), top + s * 0.1, s * 0.2, s * 0.16, s * 0.03, C.visor)
        for (var bar = 0; bar < 4; bar++) {
            var lit = (bar + 0.5) / 4 <= mood.needle + 0.15
            box(X(-0.075) + bar * s * 0.042, top + s * 0.13, s * 0.03, s * 0.1, s * 0.01,
                lit ? [C.violet, C.violet, C.blue, C.amber][bar] : "rgba(255,255,255,0.08)")
        }
    } else {
        dot(gx, Y(0.47) - bob, s * 0.05, trim)
    }
    if (stage >= 3) box(X(-0.18), top, s * 0.36, s * 0.36, s * 0.1, null, C.gold, s * 0.018)
    if (has("Racing Scarf")) {
        box(X(-0.2), top - s * 0.02, s * 0.4, s * 0.075, s * 0.035, C.red)
        poly([[X(0.08), top + s * 0.04], [X(0.17), top + s * 0.04], [X(0.24), top + s * 0.2], [X(0.15), top + s * 0.22]], C.red)
        line([[X(0.16), top + s * 0.09], [X(0.2), top + s * 0.18]], "#FFFFFF", s * 0.012)
    }

    // Head.
    var head = Y(1) - bob
    box(X(-0.25), head, s * 0.5, s * 0.36, s * 0.13, C.plate)
    box(X(-0.25), head + s * 0.25, s * 0.5, s * 0.11, s * 0.06, "rgba(16,21,34,0.07)")
    if (stage >= 3) box(X(-0.25), head, s * 0.5, s * 0.36, s * 0.13, null, C.gold, s * 0.018)
    if (stage >= 2) {
        // Turbo and up: ear vents.
        for (var ear = -1; ear <= 1; ear += 2) {
            box(X(ear * 0.27 - 0.03), head + s * 0.1, s * 0.06, s * 0.16, s * 0.03, C.steel)
            for (var slit = 0; slit < 3; slit++) {
                var sy = head + s * (0.14 + slit * 0.04)
                line([[X(ear * 0.27 - 0.012), sy], [X(ear * 0.27 + 0.012), sy]], trim, s * 0.012)
            }
        }
    }
    // The visor is a gauge: the dial takes the mood's colour and the needle points at how busy today is.
    box(X(-0.19), head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, C.visor)
    if (stage >= 2) box(X(-0.19), head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, null, rgba(trim, 0.8), s * 0.012)
    var dialX = gx, dialY = head + s * 0.25, radius = s * 0.12
    arc(dialX, dialY, radius, Math.PI, Math.PI * 2, mood.dial, s * 0.035)
    if (stage >= 3) arc(dialX, dialY, radius * 0.62, Math.PI, Math.PI * 2, rgba(C.gold, 0.8), s * 0.015)
    for (var tick = 0; tick <= 4; tick++) {
        var ta = Math.PI + tick / 4 * Math.PI
        line([[dialX + Math.cos(ta) * radius * 0.78, dialY + Math.sin(ta) * radius * 0.78],
              [dialX + Math.cos(ta) * radius * 0.66, dialY + Math.sin(ta) * radius * 0.66]], rgba(C.ink, 0.35), s * 0.01)
    }
    var needle = Math.PI * (1 + mood.needle) + (o.still ? 0 : Math.sin(t * 1.1) * 0.06)
    line([[dialX, dialY], [dialX + Math.cos(needle) * s * 0.1, dialY + Math.sin(needle) * s * 0.1]], C.amber, s * 0.035)
    dot(dialX, dialY, s * 0.025, C.amber)
    // A quick blink every few seconds dims the visor.
    if (!o.still && t % 4.3 < 0.14) box(X(-0.19), head + s * 0.07, s * 0.38, s * 0.22, s * 0.09, "rgba(18,24,41,0.85)")
    line([[X(-0.14), head + s * 0.11], [X(-0.06), head + s * 0.11]], "rgba(255,255,255,0.18)", s * 0.018)
    if (has("Monocle")) {
        dot(X(0.09), head + s * 0.2, s * 0.08, "rgba(255,211,107,0.12)")
        ring(X(0.09), head + s * 0.2, s * 0.085, C.gold, s * 0.022)
        c.beginPath(); c.moveTo(X(0.17), head + s * 0.24); c.quadraticCurveTo(X(0.26), head + s * 0.4, X(0.16), Y(0.5) - bob)
        c.strokeStyle = C.gold; c.lineWidth = s * 0.01; c.stroke()
    }

    // Antenna, its light gold at Prime; the Leaf Sprout grows in its place.
    var tip = head - s * 0.15, bulb = stage >= 3 ? C.gold : C.green
    if (has("Leaf Sprout")) {
        c.beginPath(); c.moveTo(gx, head); c.quadraticCurveTo(gx - s * 0.03, head - s * 0.08, gx + s * 0.01, tip + s * 0.02)
        c.strokeStyle = "#3FB950"; c.lineWidth = s * 0.03; c.lineCap = "round"; c.stroke()
        c.save(); c.translate(X(0.07), head - s * 0.1); c.rotate(-0.5); oval(0, 0, s * 0.07, s * 0.03, C.green); c.restore()
        c.save(); c.translate(X(-0.06), head - s * 0.07); c.rotate(0.5); oval(0, 0, s * 0.055, s * 0.025, "#3FB950"); c.restore()
        glow(X(0.01), tip, s * 0.18, C.green, 0.45)
        dot(X(0.01), tip, s * 0.04, C.green)
    } else {
        line([[gx, head], [gx, head - s * 0.13]], C.limb, s * 0.04)
        glow(gx, tip, s * 0.22, bulb, 0.5)
        dot(gx, tip, s * 0.045, bulb)
    }
    if (stage >= 2 && !has("Spare Antenna")) {
        // Turbo and up: a second, short whip.
        line([[X(0.14), head + s * 0.02], [X(0.2), head - s * 0.07]], C.limb, s * 0.025)
        dot(X(0.2), head - s * 0.075, s * 0.025, C.blue)
    }
    if (has("Spare Antenna")) {
        line([[X(-0.14), head + s * 0.02], [X(-0.24), head - s * 0.12]], C.limb, s * 0.03)
        glow(X(-0.245), head - s * 0.13, s * 0.12, C.blue, 0.5)
        dot(X(-0.245), head - s * 0.13, s * 0.035, C.blue)
    }

    if (has("Studio Headphones")) {
        arc(gx, head + s * 0.2, s * 0.3, Math.PI * 1.1, Math.PI * 1.9, C.violet, s * 0.035)
        box(X(-0.31), head + s * 0.1, s * 0.1, s * 0.17, s * 0.045, C.violet)
        box(X(0.21), head + s * 0.1, s * 0.1, s * 0.17, s * 0.045, C.violet)
        dot(X(-0.26), head + s * 0.185, s * 0.02, C.pink)
        dot(X(0.26), head + s * 0.185, s * 0.02, C.pink)
    }
    if (has("Tiny Hard Hat")) {
        c.beginPath(); c.arc(gx, head + s * 0.02, s * 0.2, Math.PI, Math.PI * 2, false); c.closePath()
        c.fillStyle = C.amber; c.fill()
        box(X(-0.28), head - s * 0.005, s * 0.56, s * 0.05, s * 0.025, C.amber)
        line([[gx, head - s * 0.17], [gx, head - s * 0.01]], "#E59A3F", s * 0.03)
        box(X(-0.06), head - s * 0.1, s * 0.12, s * 0.07, s * 0.02, C.pack)
        glow(gx, head - s * 0.065, s * 0.12, "#FFF2C4", 0.55)
        dot(gx, head - s * 0.065, s * 0.025, "#FFF8DD")
    }
    if (has("Tiny Crown")) {
        var rim = head + s * 0.01
        poly([[X(-0.15), rim], [X(-0.15), rim - s * 0.12], [X(-0.075), rim - s * 0.05], [X(0), rim - s * 0.15],
              [X(0.075), rim - s * 0.05], [X(0.15), rim - s * 0.12], [X(0.15), rim]], C.gold)
        dot(gx, rim - s * 0.05, s * 0.022, C.pink)
        dot(X(-0.1), rim - s * 0.035, s * 0.016, C.blue)
        dot(X(0.1), rim - s * 0.035, s * 0.016, C.green)
    }
    if (has("Wizard Hat")) {
        poly([[X(-0.2), head + s * 0.03], [X(0.06), head - s * 0.42], [X(0.2), head + s * 0.03]], C.violet)
        box(X(-0.29), head, s * 0.58, s * 0.055, s * 0.027, "#6952B3")
        dot(X(-0.02), head - s * 0.12, s * 0.018, C.gold)
        dot(X(0.05), head - s * 0.24, s * 0.014, C.gold)
        dot(X(0.08), head - s * 0.06, s * 0.012, C.gold)
    }
    if (has("Halo") || has("Second Halo")) {
        var halo = head - s * 0.24
        glow(gx, halo, s * 0.24, C.gold, 0.18)
        oval(gx, halo, s * 0.2, s * 0.045, null, C.gold, s * 0.025)
        if (has("Second Halo")) oval(gx, halo - s * 0.07, s * 0.26, s * 0.055, null, rgba(C.gold, 0.7), s * 0.018)
    }

    // In its hand.
    if (has("Night Lantern")) {
        line([[right[0], right[1]], [right[0], right[1] + s * 0.05]], "#8592AE", s * 0.012)
        glow(right[0], right[1] + s * 0.12, s * 0.2, C.amber, 0.45)
        box(right[0] - s * 0.05, right[1] + s * 0.05, s * 0.1, s * 0.13, s * 0.025, "#FFE3A3", "#8592AE", s * 0.014)
        box(right[0] - s * 0.055, right[1] + s * 0.04, s * 0.11, s * 0.02, s * 0.01, "#8592AE")
    }
    if (has("Trusty Wrench")) {
        line([[right[0] - s * 0.02, right[1] + s * 0.06], [right[0] + s * 0.06, right[1] - s * 0.18]], C.steel, s * 0.035)
        arc(right[0] + s * 0.07, right[1] - s * 0.21, s * 0.045, 0.3 * Math.PI, 1.6 * Math.PI, C.steel, s * 0.03)
    }
    // The Investigator's: a handle up from the hand and a round lens, catching the light.
    if (has("Magnifying Glass")) {
        line([[right[0] - s * 0.01, right[1] + s * 0.04], [right[0] + s * 0.05, right[1] - s * 0.08]], "#8B5E34", s * 0.035)
        var lx = right[0] + s * 0.09, ly = right[1] - s * 0.16
        oval(lx, ly, s * 0.075, s * 0.075, "rgba(191, 230, 255, 0.35)", C.steel, s * 0.022)
        oval(lx - s * 0.025, ly - s * 0.025, s * 0.018, s * 0.012, "rgba(255, 255, 255, 0.7)")
    }
    // The Tour Guide's: a slim pointer held up and out, its tip lit violet.
    if (has("Laser Pointer")) {
        var tx = right[0] + s * 0.16, ty = right[1] - s * 0.17
        line([[right[0] - s * 0.01, right[1] + s * 0.03], [tx, ty]], "#3A4766", s * 0.032)
        line([[right[0] + s * 0.02, right[1] - s * 0.005], [right[0] + s * 0.05, right[1] - s * 0.04]], C.steel, s * 0.036)
        glow(tx, ty, s * 0.09, C.violet, 0.6)
        oval(tx, ty, s * 0.02, s * 0.02, C.pink)
    }
    c.lineCap = "butt"
}
