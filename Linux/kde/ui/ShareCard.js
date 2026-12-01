.pragma library
.import "CampusPainter.js" as Campus
.import "GizmoFigure.js" as Figure

// A share card (`GET /share/card`, App/Share.swift) painted on a canvas: the KDE app's Share sheet draws its
// preview and the saved picture with it, and the web viewer the same (scripts/embed-web.sh). The card is laid
// out at half its pixel size (800 by 450 for a wide one) and drawn at `scale` 2, so the Machine Room's labels
// keep the size they have on the page. Everything drawn comes from the card: it holds plain text only.

var C = { ink: "#E8EDF7", muted: "#93A0BA", faint: "#6C7A94", violet: "#9675FF", blue: "#48B8FF", green: "#42D6A4",
          amber: "#FFB45C", red: "#FF6378", teal: "#22D3EE", line: "rgba(232,237,247,0.10)", box: "rgba(255,255,255,0.04)" }
var font = "Inter, 'Noto Sans', sans-serif"

// The card's size in layout points: half its pixels.
function logical(card) { return { width: (card.width || 1600) / 2, height: (card.height || 900) / 2 } }

// A context that measures text with `c` and draws nothing: shrink() lays a card out on it to see where it ends.
// It keeps `right`, the furthest right anything would be drawn (text, boxes, lines), in layout points.
function quiet(c) {
    var q = { quiet: true, right: 0 }
    q.measureText = function (t) { if (q.font) c.font = q.font; return c.measureText(t) }
    var stop = { addColorStop: function () {} }
    q.createRadialGradient = function () { return stop }
    q.createLinearGradient = function () { return stop }
    ;["save", "restore", "setTransform", "transform", "resetTransform", "reset", "translate", "scale", "rotate",
      "beginPath", "closePath", "fill", "stroke", "clip", "clearRect", "setLineDash", "drawImage"].forEach(function (name) { q[name] = function () {} })
    function reach(x) { if (x > q.right) q.right = x }
    q.moveTo = q.lineTo = function (x) { reach(x) }
    q.arcTo = function (x1, y1, x2) { reach(x1); reach(x2) }
    q.quadraticCurveTo = function (cx, cy, x) { reach(cx); reach(x) }
    q.bezierCurveTo = function (c1x, c1y, c2x, c2y, x) { reach(c1x); reach(c2x); reach(x) }
    q.arc = function (x, y, r) { reach(x + r) }
    q.ellipse = function (x, y, rx) { reach(x + rx) }
    q.rect = q.fillRect = q.strokeRect = function (x, y, w) { reach(x + w) }
    q.fillText = q.strokeText = function (t, x) {
        var w = q.measureText(t).width
        reach(q.textAlign === "right" || q.textAlign === "end" ? x : q.textAlign === "center" ? x + w / 2 : x + w)
    }
    return q
}

// The shortest a fitted card gets, in layout points: room for the title and a line or two.
var shortest = 180
// The narrowest a fitted card gets, in layout points.
var narrowest = 360
// Cards whose parts spread over whatever width they have: they keep their width.
var spread = { room: true, topology: true, performance: true }

// Shrinks `answer`'s card to what it shows, so fields left out leave no empty band at the bottom or on the
// right: the card is laid out at the size it came at, and cut just below its lowest part and just right of its
// rightmost one (never so narrow that the title or the footer's line would be cut). Changes `answer` in place
// and returns it; `answer.layoutHeight` and `answer.layoutWidth` keep the size it was laid out at, so painting
// it again draws the same. The Machine Room fills whatever it has, so it keeps its size. `c` measures the
// text: any 2D context (the browser makes its own when it's left out).
function shrink(answer, c) {
    var card = answer && answer.card
    if (!card || answer.layoutHeight || answer.layoutWidth || card.kind === "room") return answer
    if (!c && typeof document !== "undefined") c = document.createElement("canvas").getContext("2d")
    if (!c) return answer
    var full = card.height || 900, fullW = card.width || 1600, pad = 22
    c.save()
    var q = quiet(c)
    var end = paint(q, answer, 1, 0)
    // What the frame itself needs: the whole title, and the footer's line beside its legend.
    f(c, 13, "bold")
    var titleW = pad * 2 + 22 + c.measureText("Tokenmeter · " + card.title).width
    f(c, 10.5)
    var footW = pad * 2 + 12 + c.measureText(footerLine(card)).width
    var marks = card.marks || []
    for (var i = 0; i < marks.length; i++) footW += c.measureText(gradeWords[marks[i]] || marks[i]).width + 22
    c.restore()
    if (!(end > 0)) return answer
    // Below the lowest part, the same gap the frame leaves above the footer, then the footer itself.
    var height = Math.max(shortest, Math.ceil(end + 14 + footH + 22 * 0.6))
    if (height * 2 < full) {
        answer.layoutHeight = full
        card.height = height * 2
    }
    // Right of the rightmost part, the same margin the frame leaves on the left.
    if (!spread[card.kind] && q.right > 0) {
        var width = Math.ceil(Math.max(narrowest, q.right + pad, titleW, footW))
        // Not worth a cut of a few points.
        if (width * 2 < fullW - 16) {
            answer.layoutWidth = fullW
            card.width = width * 2
        }
    }
    return answer
}

function f(c, size, weight) { c.font = (weight || "normal") + " " + Math.round(size) + "px " + font }

function rounded(c, x, y, w, h, r) {
    c.beginPath()
    c.moveTo(x + r, y)
    c.lineTo(x + w - r, y); c.arcTo(x + w, y, x + w, y + r, r)
    c.lineTo(x + w, y + h - r); c.arcTo(x + w, y + h, x + w - r, y + h, r)
    c.lineTo(x + r, y + h); c.arcTo(x, y + h, x, y + h - r, r)
    c.lineTo(x, y + r); c.arcTo(x, y, x + r, y, r)
    c.closePath()
}

// A grade's mark, as on the app's cards: a dot measured, a ring averaged, blue for timed and calculated, a
// square declared, a dotted violet ring inferred.
function mark(c, grade, x, y, r) {
    c.save()
    c.setLineDash([])
    c.lineWidth = 1.6
    if (grade === "measured" || grade === "timed") {
        c.fillStyle = grade === "timed" ? C.blue : C.ink
        c.beginPath(); c.arc(x, y, r, 0, Math.PI * 2); c.fill()
    } else if (grade === "averaged" || grade === "calculated") {
        c.strokeStyle = grade === "calculated" ? C.blue : C.ink
        c.beginPath(); c.arc(x, y, r - 0.8, 0, Math.PI * 2); c.stroke()
    } else if (grade === "declared") {
        c.fillStyle = C.ink; c.fillRect(x - r + 0.5, y - r + 0.5, r * 2 - 1, r * 2 - 1)
    } else if (grade === "inferred") {
        c.strokeStyle = C.violet; c.setLineDash([1.5, 1.8])
        c.beginPath(); c.arc(x, y, r - 0.8, 0, Math.PI * 2); c.stroke()
    }
    c.restore()
}

var gradeWords = { measured: "measured", timed: "timed", averaged: "averaged", calculated: "calculated", declared: "you said", inferred: "inferred" }

// Text cut to fit `width`, with an ellipsis.
function fit(c, text, width) {
    text = String(text || "")
    if (c.measureText(text).width <= width) return text
    while (text.length > 1 && c.measureText(text + "…").width > width) text = text.slice(0, -1)
    return text + "…"
}

// `value` broken into rows no wider than `width`, at most `most` of them, the last cut short with "…".
function wrap(c, value, width, size, weight, most) {
    f(c, size, weight)
    var words = String(value || "").split(/\s+/), out = [], row = ""
    for (var i = 0; i < words.length; i++) {
        var next = row ? row + " " + words[i] : words[i]
        if (row && c.measureText(next).width > width) { out.push(row); row = words[i] } else row = next
    }
    if (row) out.push(row)
    if (out.length > most) { out = out.slice(0, most); out[most - 1] = out[most - 1] + "…" }
    return out
}

function text(c, value, x, y, color, size, weight, width, align) {
    f(c, size, weight)
    c.fillStyle = color
    c.textAlign = align || "left"
    c.textBaseline = "alphabetic"
    var shown = width ? fit(c, value, width) : String(value)
    c.fillText(shown, x, y)
    return c.measureText(shown).width
}

// The frame every card shares: the lit background, the brand and title, the footer with the day and the legend.
function frame(c, card, W, H, pad) {
    var light = c.createRadialGradient(W * 0.7, H * 0.2, 0, W * 0.7, H * 0.2, W * 0.9)
    light.addColorStop(0, "#1B2440"); light.addColorStop(0.55, "#11172A"); light.addColorStop(1, "#0C111D")
    c.fillStyle = light; c.fillRect(0, 0, W, H)
    var markGrad = c.createLinearGradient(pad, pad, pad + 14, pad + 14)
    markGrad.addColorStop(0, C.violet); markGrad.addColorStop(1, C.blue)
    c.fillStyle = markGrad; rounded(c, pad, pad, 14, 14, 4); c.fill()
    // The title runs the card's whole width; the Machine Room keeps the right for its figures.
    text(c, "Tokenmeter · " + card.title, pad + 22, pad + 12, C.ink, 13, "bold", card.kind === "room" ? W * 0.6 : W - pad * 2 - 22)

    c.fillStyle = "rgba(10,14,24,0.8)"; c.fillRect(0, H - footH, W, footH)
    c.fillStyle = C.line; c.fillRect(0, H - footH, W, 1)
    var left = footerLine(card)
    var legendW = 0, marks = card.marks || []
    f(c, 10.5)
    for (var i = 0; i < marks.length; i++) legendW += c.measureText(gradeWords[marks[i]] || marks[i]).width + 22
    text(c, left, pad, H - 11, C.faint, 10.5, "normal", W - pad * 2 - legendW - 12)
    var x = W - pad
    for (var j = marks.length - 1; j >= 0; j--) {
        f(c, 10.5)
        var word = gradeWords[marks[j]] || marks[j], w = c.measureText(word).width
        x -= w
        text(c, word, x, H - 11, C.faint, 10.5)
        mark(c, marks[j], x - 8, H - 14.5, 3.6)
        x -= 22
    }
    return { top: pad + 26, bottom: H - footH - pad * 0.6 }
}

// The footer's text on the left: what the card covers and the day.
function footerLine(card) {
    return [card.footer, card.span !== card.footer ? card.span : "", card.date].filter(function (s) { return s }).join(" · ")
}

// The frame's footer, in layout points.
var footH = 30

// A row of chips ("RTX 4090 · 24 GB", "llama.cpp b6120"); returns the height used.
function chips(c, list, x, y, width) {
    var cx = x, cy = y, h = 22
    for (var i = 0; i < (list || []).length; i++) {
        f(c, 11.5)
        var label = fit(c, list[i], width - 20), w = c.measureText(label).width + 20
        if (cx + w > x + width && cx > x) { cx = x; cy += h + 6 }
        c.fillStyle = C.box; rounded(c, cx, cy, w, h, 11); c.fill()
        c.strokeStyle = "rgba(255,255,255,0.10)"; c.lineWidth = 1; c.stroke()
        text(c, label, cx + 10, cy + 15, C.ink, 11.5)
        cx += w + 6
    }
    return list && list.length ? cy - y + h : 0
}

// How wide `value unit •` is drawn at `size`.
function valueWidth(c, figure, size) {
    f(c, size, "bold")
    var vw = c.measureText(figure.value).width
    f(c, size * 0.5)
    var uw = figure.unit ? c.measureText(" " + figure.unit).width : 0
    return vw + uw + (figure.grade ? size * 0.4 + 6 : 0)
}

// A figure as `value unit •`, returns its width.
function valueWithMark(c, figure, x, y, size, align) {
    f(c, size, "bold")
    var vw = c.measureText(figure.value).width
    f(c, size * 0.5)
    var uw = figure.unit ? c.measureText(" " + figure.unit).width : 0
    var mw = figure.grade ? size * 0.4 + 6 : 0
    var total = vw + uw + mw
    var left = align === "right" ? x - total : x
    text(c, figure.value, left, y, C.ink, size, "bold")
    if (figure.unit) text(c, " " + figure.unit, left + vw, y, C.muted, size * 0.5)
    if (figure.grade) mark(c, figure.grade, left + vw + uw + 4 + size * 0.2, y - size * 0.32, Math.max(3, size * 0.14))
    return total
}

// The tiles in rows of at most `perRow` (all in one row when it is left out); returns the height used.
function tiles(c, list, x, y, width, height, perRow) {
    if (!list || !list.length) return 0
    var gap = 10, per = Math.min(list.length, perRow || list.length), rowsUsed = Math.ceil(list.length / per)
    var w = (width - gap * (per - 1)) / per
    for (var i = 0; i < list.length; i++) {
        var tx = x + (i % per) * (w + gap), ty = y + Math.floor(i / per) * (height + gap)
        tile(c, list[i], tx, ty, w, height)
    }
    return rowsUsed * height + (rowsUsed - 1) * gap
}

function tile(c, item, tx, y, w, height) {
    var list = [item], i = 0
    {
        c.fillStyle = C.box; rounded(c, tx, y, w, height, 10); c.fill()
        c.strokeStyle = "rgba(255,255,255,0.08)"; c.lineWidth = 1; c.stroke()
        text(c, String(list[i].label).toUpperCase(), tx + 12, y + 20, C.muted, 9.5, "bold", w - 24)
        // A short tile has no room for its detail line under the value.
        var roomy = height >= 70
        valueWithMark(c, list[i], tx + 12, roomy ? y + 30 + (height - 48) * 0.5 : y + height - 12, Math.min(26, height * 0.34))
        if (list[i].detail && roomy) text(c, list[i].detail, tx + 12, y + height - 12, C.faint, 10.5, "normal", w - 24)
    }
}

// Gizmo's card: its tiles on the left, Gizmo itself on the right (below them on a tall card).
function gizmo(c, answer, W, H, pad, area, clock) {
    var card = answer.card, wide = W > H * 1.2, y = area.top + 10
    var figureW = wide ? (W - pad * 2) * 0.34 : 0, colW = W - pad * 2 - figureW - (wide ? 20 : 0)
    text(c, card.subject, pad, y + 22, C.ink, 22, "bold", colW); y += 32
    y += chips(c, card.chips, pad, y, colW) + 14
    var lines = card.lines || []
    for (var i = 0; i < lines.length; i++) { text(c, lines[i], pad, y + 14, C.muted, 13, "normal", colW); y += 22 }
    var list = card.tiles || [], tileH = Math.min(96, (area.full - y) / (list.length > 2 ? 2.4 : 1.3))
    y += tiles(c, list, pad, y + 6, colW, tileH, list.length > 2 && colW < 600 ? 2 : list.length) + 16
    var o = answer.gizmo
    if (!o) return y - 16
    // Gizmo's size comes from the room laid out with; it stands on the bottom the card has now.
    var size, gx, gy
    // A hat stands above the head, so Gizmo is drawn a little shorter than the room it has.
    if (wide) { size = Math.min((area.full - area.top) * 0.74, figureW * 0.95); gx = W - pad - figureW / 2; gy = area.bottom - 18 }
    else { size = Math.min((area.full - y) * 0.74, (W - pad * 2) * 0.5); gx = W / 2; gy = area.bottom - 12 }
    if (size < 40) return y - 16
    var end = Math.max(y - 16, (wide ? area.top : y) + size / 0.74)
    // Gizmo stands in its own column on a wide card, in the middle on a tall one.
    if (c.quiet) { c.right = Math.max(c.right, wide ? W - pad : gx + size * 0.5); return end }
    var glow = c.createRadialGradient(gx, gy - size * 0.5, 0, gx, gy - size * 0.5, size * 0.75)
    glow.addColorStop(0, "rgba(150,117,255,0.22)"); glow.addColorStop(1, "rgba(150,117,255,0)")
    c.fillStyle = glow; c.fillRect(gx - size, gy - size * 1.3, size * 2, size * 1.4)
    Figure.draw(c, gx, gy, size, { stage: o.stage || 0, mood: o.mood || "content", wear: o.wear || [], clock: clock || 0, still: !clock })
    return end
}

// Label on the left, value and its mark on the right, one line each.
function rows(c, list, x, y, width, lineH) {
    for (var i = 0; i < (list || []).length; i++) {
        var ry = y + i * lineH + lineH * 0.7
        // The label has all the row its value leaves.
        text(c, list[i].label, x, ry, C.muted, 13, "normal", width - valueWidth(c, list[i], 14) - 16)
        valueWithMark(c, list[i], x + width, ry, 14, "right")
    }
    return (list || []).length * lineH
}

// Bars on a shared scale: a panel's title, then a row per item.
function panels(c, list, x, y, width, columns, labelShare) {
    if (!list || !list.length) return 0
    columns = Math.max(1, columns || 1)
    var gap = 22, colW = (width - gap * (columns - 1)) / columns, lineH = 19, used = 0, rowY = y, tallest = 0
    for (var i = 0; i < list.length; i++) {
        var col = i % columns, px = x + col * (colW + gap)
        if (col === 0 && i > 0) { rowY += tallest + 12; tallest = 0 }
        var p = list[i], py = rowY
        text(c, String(p.title).toUpperCase(), px, py + 11, C.muted, 9.5, "bold", colW)
        for (var r = 0; r < p.rows.length; r++) {
            var row = p.rows[r], ly = py + 18 + r * lineH + 12, labelW = colW * (labelShare || 0.36), valueW = 50
            text(c, row.label, px, ly, C.ink, 11.5, "normal", labelW - 6)
            if (typeof row.fraction === "number") {
                var bx = px + labelW, bw = colW - labelW - valueW - 6
                c.fillStyle = "rgba(255,255,255,0.08)"; rounded(c, bx, ly - 7, bw, 6, 3); c.fill()
                c.fillStyle = C.violet; rounded(c, bx, ly - 7, Math.max(6, bw * Math.max(0, Math.min(1, row.fraction))), 6, 3); c.fill()
                text(c, row.value || "", px + colW, ly, C.ink, 11.5, "normal", valueW, "right")
            } else {
                text(c, row.note || row.value || "", px + labelW, ly, C.faint, 11.5, "normal", colW - labelW)
            }
        }
        tallest = Math.max(tallest, 18 + p.rows.length * lineH + 4)
        used = rowY + tallest - y
    }
    return used
}

// A line (a speed by day) or bars (tokens by day) filling the box.
function series(c, s, x, y, width, height) {
    if (!s || !s.points || s.points.length < 2) return 0
    text(c, s.label, x, y + 12, C.muted, 11)
    var top = y + 20, h = height - 20, pts = s.points, most = Math.max.apply(null, pts), least = Math.min.apply(null, pts)
    if (s.style === "bars") {
        var n = pts.length, gap = Math.max(2, width / n * 0.22), bw = (width - gap * (n - 1)) / n
        for (var i = 0; i < n; i++) {
            var bh = most > 0 ? Math.max(2, h * pts[i] / most) : 2
            c.fillStyle = s.highlight === i ? C.violet : "rgba(150,117,255,0.55)"
            rounded(c, x + i * (bw + gap), top + h - bh, bw, bh, Math.min(3, bw / 2)); c.fill()
        }
        return height
    }
    var low = least - (most - least) * 0.25, span = Math.max(1e-9, most - low)
    function px(i) { return x + i * width / (pts.length - 1) }
    function py(v) { return top + h - (v - low) / span * h * 0.9 }
    var fill = c.createLinearGradient(0, top, 0, top + h)
    fill.addColorStop(0, "rgba(150,117,255,0.45)"); fill.addColorStop(1, "rgba(150,117,255,0)")
    c.beginPath(); c.moveTo(px(0), top + h)
    for (var j = 0; j < pts.length; j++) c.lineTo(px(j), py(pts[j]))
    c.lineTo(px(pts.length - 1), top + h); c.closePath(); c.fillStyle = fill; c.fill()
    c.beginPath()
    for (var k = 0; k < pts.length; k++) { if (k === 0) c.moveTo(px(k), py(pts[k])); else c.lineTo(px(k), py(pts[k])) }
    c.strokeStyle = C.violet; c.lineWidth = 2; c.setLineDash([]); c.stroke()
    return height
}

// Columns as wide as their longest text, the last against the right edge. Only when they can't all fit is the
// first (the names) cut short, and then the others only if they still don't fit in what's left.
function table(c, t, x, y, width) {
    if (!t || !t.rows || !t.rows.length) return 0
    var n = t.columns.length, lineH = 20, gap = 16, natural = []
    f(c, 12)
    for (var i = 0; i < n; i++) {
        natural[i] = 0
        for (var r = 0; r < t.rows.length; r++) natural[i] = Math.max(natural[i], c.measureText(String(t.rows[r][i] || "")).width)
    }
    var others = 0
    for (var k = 1; k < n; k++) others += natural[k]
    var widths = natural.slice(), room = width - gap * (n - 1)
    if (n > 1 && natural[0] + others > room) {
        widths[0] = Math.max(room * 0.4, room - others)
        // What's left goes to the others narrowest first, so a short one never cuts a longer one.
        var left = room - widths[0], order = []
        for (var m = 1; m < n; m++) order.push(m)
        order.sort(function (a, b) { return natural[a] - natural[b] })
        for (var o = 0; o < order.length; o++) {
            widths[order[o]] = Math.min(natural[order[o]], left / (order.length - o))
            left -= widths[order[o]]
        }
    } else if (n === 1) widths[0] = Math.min(natural[0], width)
    var starts = [], at = x
    for (var j = 0; j < n; j++) { starts[j] = at; at += widths[j] + gap }
    for (var row = 0; row < t.rows.length; row++) {
        var ry = y + row * lineH + 14
        for (var col = 0; col < n; col++) {
            var last = col === n - 1 && n > 1
            text(c, t.rows[row][col] || "", last ? x + width : starts[col], ry, col === 0 ? C.ink : C.muted, 12, "normal",
                 widths[col] + 0.5, last ? "right" : "left")
        }
    }
    return t.rows.length * lineH
}

// The Machine Room: the figures across the top, the campus in the rest.
function room(c, card, scene, W, H, pad, area, clock) {
    var x = W - pad, figs = card.figures || []
    for (var i = figs.length - 1; i >= 0; i--) {
        f(c, 11.5)
        var label = " " + figs[i].label, lw = c.measureText(label).width
        x -= lw
        text(c, label, x, pad + 12, C.muted, 11.5)
        x -= valueWithMark(c, figs[i], x, pad + 12, 12.5, "right") + 14
    }
    if (!scene || !scene.reach) { text(c, "Nothing to draw yet.", pad, area.top + 30, C.faint, 13); return }
    var w = W - pad * 2, h = area.bottom - area.top
    c.save()
    c.translate(pad, area.top)
    c.beginPath(); c.rect(0, 0, w, h); c.clip()
    // The parts the card leaves out (parcels of tool calls) are drawn as none.
    scene = Object.assign({ links: [], couriers: [], buildings: [], plots: [] }, scene)
    var view = Campus.projection(scene, w, h, 8)
    Campus.paint(c, scene, view, clock || 0, "", "", {}, undefined, "scene")
    Campus.paint(c, scene, view, 0, "", "", {}, undefined, "writing", [])
    c.restore()
}

// The Topology lens: clients, the Engine Proxy, engines and models on the page's own sheet (900 wide), scaled
// to the card, with each machine's outline and the lines as they were seen.
function topology(c, card, W, H, pad, area) {
    var map = card.topology, y0 = area.top + 6
    if (card.subject) { text(c, card.subject, pad, y0 + 14, C.muted, 12.5, "normal", W - pad * 2); y0 += 24 }
    if (!map || !map.nodes || !map.nodes.length) {
        text(c, (map && map.empty) || "Nothing seen in the last day yet.", pad, y0 + 26, C.faint, 14, "normal", W - pad * 2)
        return y0 + 32
    }
    // Scaled to the room laid out with; the legend just under the map, never below the card's bottom.
    var boxH = 44
    var availW = W - pad * 2, availH = area.full - 4 - 22 - y0
    // Across and down scale apart, so a tall map keeps its names readable; never stretched past half again.
    var sy = Math.min(1, availH / Math.max(100, map.height - 20)), sx = Math.min(availW / 900, sy * 1.6), s = sy
    var ox = pad + (availW - 900 * sx) / 2, oy = y0 - 20 * sy
    var mapEnd = y0 + (map.height - 20) * sy, legendY = Math.min(area.bottom - 4, mapEnd + 22)
    function X(v) { return ox + v * sx }
    function Y(v) { return oy + v * sy }
    var titleSize = Math.max(8, Math.min(12, boxH * sy * 0.34, 14 * sx)), detailSize = Math.max(7.5, titleSize * 0.84)
    var byId = {}
    for (var i = 0; i < map.nodes.length; i++) byId[map.nodes[i].id] = map.nodes[i]
    var frames = map.frames || []
    for (var fi = 0; fi < frames.length; fi++) {
        var fr = frames[fi]
        c.strokeStyle = "rgba(232,237,247,0.16)"; c.lineWidth = 1
        c.setLineDash(fr.dashed ? [4, 4] : [])
        rounded(c, X(390), Y(fr.y), 500 * sx, fr.height * sy, 8); c.stroke()
        c.setLineDash([])
        text(c, fr.title, X(402), Y(fr.y) + 18 * sy, C.muted, Math.max(7.5, detailSize), "bold", 476 * sx)
    }
    var tones = { timed: C.blue, declared: C.faint, reported: "rgba(232,237,247,0.7)" }
    var edges = map.edges || []
    for (var ei = 0; ei < edges.length; ei++) {
        var e = edges[ei], a = byId[e.from], b = byId[e.to]
        if (!a || !b) continue
        var x1 = X(a.x + a.width), y1 = Y(a.y + boxH / 2), x2 = X(b.x), y2 = Y(b.y + boxH / 2), mid = (x1 + x2) / 2
        c.strokeStyle = tones[e.grade] || tones.reported; c.lineWidth = e.grade === "timed" ? 2 : 1.4
        c.setLineDash(e.grade === "declared" ? [4, 4] : [])
        c.beginPath(); c.moveTo(x1, y1); c.bezierCurveTo(mid, y1, mid, y2, x2, y2); c.stroke()
        c.setLineDash([])
        if (e.requests > 0) {
            var label = String(e.requests).replace(/\B(?=(\d{3})+(?!\d))/g, ",")
            text(c, label, mid, (y1 + y2) / 2 - 4, C.muted, detailSize, "normal", 60, "center")
        }
    }
    var engineTone = { green: C.green, amber: C.amber, red: C.red, grey: C.faint }
    for (var ni = 0; ni < map.nodes.length; ni++) {
        var n = map.nodes[ni], nx = X(n.x), ny = Y(n.y), nw = n.width * sx, nh = boxH * sy
        c.globalAlpha = n.dim ? 0.5 : 1
        c.fillStyle = "#151C2E"; rounded(c, nx, ny, nw, nh, 7); c.fill()
        c.strokeStyle = n.kind === "proxy" ? C.blue : n.kind === "engine" ? (engineTone[n.tone] || C.line) : "rgba(232,237,247,0.18)"
        c.lineWidth = 1; rounded(c, nx, ny, nw, nh, 7); c.stroke()
        text(c, n.title, nx + 8, n.detail ? ny + nh / 2 - 1 : ny + nh / 2 + titleSize / 3, C.ink, titleSize, "bold", nw - 14)
        if (n.detail) text(c, n.detail, nx + 8, ny + nh / 2 + detailSize + 1, C.muted, detailSize, "normal", nw - 14)
        c.globalAlpha = 1
    }
    // What the lines mean.
    var lx = pad, kinds = [["reported", "reported"], ["timed", "timed by the proxy"], ["declared", "declared, nothing seen yet"]]
    for (var k = 0; k < kinds.length; k++) {
        if (!edges.some(function (e) { return e.grade === kinds[k][0] })) continue
        c.strokeStyle = tones[kinds[k][0]]; c.lineWidth = kinds[k][0] === "timed" ? 2 : 1.4
        c.setLineDash(kinds[k][0] === "declared" ? [4, 4] : [])
        c.beginPath(); c.moveTo(lx, legendY - 4); c.lineTo(lx + 16, legendY - 4); c.stroke()
        c.setLineDash([])
        lx += 22 + text(c, kinds[k][1], lx + 22, legendY, C.muted, 10.5) + 18
    }
    return Math.min(area.full - 4, mapEnd + 22) + 3
}

// The Performance lens: its panels across the card, a row per building or machine.
function performance(c, card, W, H, pad, area) {
    var y = area.top + 6
    if (card.subject) { text(c, card.subject, pad, y + 14, C.muted, 12.5, "normal", W - pad * 2); y += 28 }
    var used = panels(c, card.panels, pad, y, W - pad * 2, W > H * 1.2 ? 3 : 2, 0.44)
    if (!used) { text(c, "Every panel is left out.", pad, y + 30, C.faint, 15); return y + 36 }
    return y + used
}

// Paints `answer` ({ card, scene }) at `scale` (2 for the saved picture), `clock` moving the room's parts, and
// returns where its lowest part ends, in layout points. A card shrink() made smaller is laid out at the size it came at
// (`area.full` is the bottom there) and framed at the size it has now (`area.bottom`, and its width).
function paint(c, answer, scale, clock) {
    var card = answer && answer.card
    if (!card) return 0
    var size = logical(card), W = size.width, H = size.height, pad = 22
    c.save()
    c.setTransform(scale, 0, 0, scale, 0, 0)
    var area = frame(c, card, W, H, pad)
    // Only the body counts for where the card ends, not the frame it is cut to.
    if (c.quiet) c.right = 0
    // Wide or not goes by the size laid out at too: a wide card shrunk stays wide, a square one stays square.
    var laidOut = Math.max(H, (answer.layoutHeight || 0) / 2), laidOutW = Math.max(W, (answer.layoutWidth || 0) / 2)
    area.full = laidOut - footH - pad * 0.6
    var end = body(c, answer, card, laidOutW, laidOut, pad, area, clock)
    c.restore()
    return end
}

function body(c, answer, card, W, H, pad, area, clock) {
    if (card.kind === "room") { room(c, card, answer.scene, W, H, pad, area, clock); return area.bottom }
    if (card.kind === "gizmo") return gizmo(c, answer, W, H, pad, area, clock)
    if (card.kind === "topology") return topology(c, card, W, H, pad, area)
    if (card.kind === "performance") return performance(c, card, W, H, pad, area)

    var wide = W > H * 1.2, y = area.top + 10, colW = wide ? (W - pad * 2) * 0.52 : W - pad * 2, rightX = pad + colW + 26
    var rightW = W - pad - rightX
    // Something in the right column on a wide card; without it the left column's text may run on across.
    var sided = wide && (card.series || (card.panels || []).length || card.table)
    if (card.subject) { text(c, card.subject, pad, y + 20, C.ink, 20, "bold", sided ? colW : W - pad * 2); y += 30 }
    y += chips(c, card.chips, pad, y, colW) + 12
    if (card.headline) {
        var hx = pad + valueWithMark(c, card.headline, pad, y + 54, 56)
        // With nothing in the right column the label may run on across it.
        var labelEnd = sided ? pad + colW : W - pad
        text(c, " " + card.headline.label, hx, y + 54, C.muted, 15, "normal", labelEnd - hx)
        y += 70
    }
    // The lines wrap, up to four rows each; a short card's first line is its title.
    var lines = card.lines || []
    for (var i = 0; i < lines.length; i++) {
        var first = i === 0 && !card.headline && card.kind !== "doctor"
        // Beside a chart, bars or a table the lines keep to the left column.
        var lineW = sided ? colW : W - pad * 2
        var rowsOf = wrap(c, lines[i], lineW, 15, first ? "bold" : "normal", 4)
        for (var li = 0; li < rowsOf.length; li++) {
            text(c, rowsOf[li], pad, y + 16, first ? C.ink : C.muted, 15, first ? "bold" : "normal", lineW)
            y += 21
        }
        y += 6
    }

    // What's left: a wide card puts the chart, bars and table on the right; a square or tall one stacks them.
    // Sizes come from the room the card was laid out with, so a shrunk card draws them as before.
    var bottom = area.full
    if (card.tiles && card.tiles.length) {
        var tilesW = wide && (card.series || card.panels.length || card.table) ? colW : W - pad * 2
        var perRow = Math.max(2, Math.floor(tilesW / 130)), tileRows = Math.ceil(card.tiles.length / perRow)
        // Room below for the figures' rows, when they go under the tiles.
        var below = (card.figures || []).length * 24 + 10
        var tileH = Math.max(50, Math.min(88, (bottom - y - below) / tileRows - 10))
        y += tiles(c, card.tiles, pad, y, tilesW, tileH, perRow) + 14
    }
    var ry = wide ? area.top + 10 : y
    var sideX = wide ? rightX : pad, sideW = wide ? rightW : W - pad * 2
    if (card.series && !wide) { y += series(c, card.series, pad, y, W - pad * 2, Math.min(110, (bottom - y) * 0.5)) + 12; ry = y }
    else if (card.series) ry += series(c, card.series, sideX, ry, sideW, Math.min(120, (bottom - ry) * 0.5)) + 14
    if (card.panels && card.panels.length) {
        var used = panels(c, card.panels, wide ? sideX : pad, wide ? ry : y, wide ? sideW : W - pad * 2, card.kind === "performance" ? 2 : 1)
        if (wide) ry += used + 12; else y += used + 12
    }
    if (card.table) {
        var tu = table(c, card.table, wide ? sideX : pad, wide ? ry : y, wide ? sideW : W - pad * 2)
        if (wide) ry += tu + 12; else y += tu + 12
    }
    // The figures' rows: on a wide card at the foot of the left column, level with the bottom of the card.
    var figs = card.figures || [], figsH = figs.length * 24
    if (figs.length) rows(c, figs, pad, wide ? Math.max(y, area.bottom - figsH - 4) : y, colW, 24)
    // A card with nothing measured says so rather than showing an empty frame.
    if (!card.headline && !figs.length && !(card.tiles || []).length && !card.series && !(card.panels || []).length && !card.table && !lines.length) {
        text(c, "Nothing measured " + (card.span ? card.span.charAt(0).toLowerCase() + card.span.slice(1) : "") + " yet.", pad, y + 30, C.faint, 15)
        return y + 36
    }
    // Each step above leaves a gap of 12 or so under itself; the lowest part ends that much higher.
    return Math.max(figs.length ? y + figsH + 4 : y - 12, wide ? ry - 12 : 0)
}

// The card as a page to keep or put on a website: one HTML file with no script and nothing to load, the
// picture inside it (`png`, a data: URL) and the card's figures as text beside it, for anyone who can't see the
// picture. The card itself rides in the head as JSON, as in the picture, so a friend's Tokenmeter can read it
// back (App/ShareCompare.swift). "<" inside the JSON is written \u003c so nothing in it can end the block.
function escapeHTML(value) {
    return String(value === undefined || value === null ? "" : value).replace(/&/g, "&amp;").replace(/</g, "&lt;")
        .replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;")
}

function page(card, png) {
    var e = escapeHTML
    var json = JSON.stringify(card).replace(/</g, "\\u003c").replace(/>/g, "\\u003e").replace(/&/g, "\\u0026")
    var title = "Tokenmeter · " + card.title + (card.subject ? ": " + card.subject : "")
    function figure(f) {
        return "<div><dt>" + e(f.label) + "</dt><dd>" + e(f.value) + (f.unit ? " " + e(f.unit) : "")
            + (f.grade ? " <span class=g>" + e(gradeWords[f.grade] || f.grade) + "</span>" : "") + "</dd></div>"
    }
    var figures = [card.headline].concat(card.tiles || [], card.figures || []).filter(function (f) { return f })
    var parts = []
    parts.push("<!doctype html>\n<html lang=en><head><meta charset=utf-8>")
    parts.push("<meta name=viewport content=\"width=device-width, initial-scale=1\">")
    parts.push("<meta http-equiv=Content-Security-Policy content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'\">")
    parts.push("<title>" + e(title) + "</title>")
    parts.push("<meta name=description content=\"" + e([card.subject].concat(card.chips || []).filter(function (s) { return s }).join(" · ")) + "\">")
    parts.push("<meta name=generator content=Tokenmeter>")
    parts.push("<script type=\"application/json\" id=\"tokenmeter-share\">" + json + "</script>")
    parts.push("<style>body{margin:0;background:#0B1020;color:#E8EDF7;font:16px/1.5 Inter,'Noto Sans',system-ui,sans-serif}"
               + "main{max-width:880px;margin:0 auto;padding:24px 16px 40px}img{width:100%;height:auto;border-radius:12px;display:block}"
               + "h1{font-size:20px;margin:22px 0 4px}p{color:#93A0BA;margin:4px 0}dl{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:8px 18px;margin:16px 0}"
               + "dt{color:#93A0BA;font-size:13px}dd{margin:0;font-weight:600}.g{color:#6C7A94;font-weight:400;font-size:12px}"
               + "table{border-collapse:collapse;margin:12px 0;width:100%}td,th{text-align:left;padding:4px 8px;border-bottom:1px solid #1F2940;font-size:14px}"
               + "footer{color:#6C7A94;font-size:13px;margin-top:20px}</style></head><body><main>")
    parts.push("<img src=\"" + e(png) + "\" alt=\"" + e(title) + "\" width=" + (card.width || 1600) + " height=" + (card.height || 900) + ">")
    parts.push("<h1>" + e(card.title) + (card.subject ? ": " + e(card.subject) : "") + "</h1>")
    if ((card.chips || []).length) parts.push("<p>" + e(card.chips.join(" · ")) + "</p>")
    if (figures.length) parts.push("<dl>" + figures.map(figure).join("") + "</dl>")
    ;(card.lines || []).forEach(function (line) { parts.push("<p>" + e(line) + "</p>") })
    if (card.table && card.table.rows.length) {
        parts.push("<table>" + card.table.rows.map(function (row, i) {
            var cell = i === 0 ? "th" : "td"
            return "<tr>" + row.map(function (v) { return "<" + cell + ">" + e(v) + "</" + cell + ">" }).join("") + "</tr>"
        }).join("") + "</table>")
    }
    ;(card.panels || []).forEach(function (panel) {
        parts.push("<p><b>" + e(panel.title) + ":</b> " + e(panel.rows.map(function (r) { return r.label + " " + (r.value || r.note || "") }).join(", ")) + "</p>")
    })
    var foot = [card.footer, card.span, card.date].filter(function (s) { return s }).join(" · ")
    parts.push("<footer>" + e(foot) + (foot ? "<br>" : "") + "Made with Tokenmeter. A picture of one moment: no link back to any machine, nothing on this page loads or runs.</footer>")
    parts.push("</main></body></html>\n")
    return parts.join("\n")
}
