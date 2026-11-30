.pragma library

// The token waterfall, as App/LiveWaterfall.swift works it out for the Mac app: the latest answer from
// GET /live/streams merged with what came before (each answer brings only the new pieces), and each request
// turned into a lane. web/app.js does the same for the web dashboard, which gets the ticks without text.

// Swift sends dates as seconds since 2001-01-01.
var reference = 978307200

function empty() { return { on: false, text: false, textShown: false, offAt: null, note: "", seq: null, streams: [] } }

// Takes the next answer into `state` and gives the new state. A request whose pieces don't follow on from what is
// held (a missed answer) makes the next ask a whole one, without `since`.
function merge(state, snapshot) {
    var held = {}
    state.streams.forEach(function (s) { held[s.id] = s })
    var whole = true
    var streams = snapshot.streams.map(function (s) {
        var merged = Object.assign({}, s)
        var before = held[s.id]
        if (before) {
            if (s.from <= before.pieces.length) merged.pieces = before.pieces.slice(0, s.from).concat(s.pieces)
            else { whole = false; merged.pieces = before.pieces }
        } else if (s.from > 0) {
            whole = false
        }
        merged.from = 0
        return merged
    })
    return { on: snapshot.on, text: snapshot.text, textShown: snapshot.textShown,
             offAt: snapshot.offAt === undefined || snapshot.offAt === null ? null : (snapshot.offAt + reference) * 1000,
             note: snapshot.note, seq: whole ? snapshot.seq : null, streams: streams }
}

function seconds(ms) {
    if (ms < 1000) return Math.round(ms) + " ms"
    if (ms < 60000) return (ms / 1000).toFixed(1) + " s"
    return Math.floor(ms / 60000) + " min " + Math.floor(ms / 1000) % 60 + " s"
}

function kTokens(n) {
    if (n >= 999500) return (n / 1e6).toFixed(1) + "M"
    if (n >= 100000) return Math.round(n / 1000) + "k"
    if (n >= 1000) return (n / 1000).toFixed(1) + "k"
    return String(n)
}

// A quiet stretch is a freeze when it is longer than 2 s and ten times the stream's usual time between pieces.
function threshold(median) { return Math.max(2000, (median || 0) * 10) }

// A lane per request, newest first, as it stands at `now` (ms since 1970).
function lanes(state, now) {
    return state.streams.slice().reverse().map(function (s) { return lane(s, now) })
}

function lane(s, now) {
    var started = (s.started + reference) * 1000
    var nowMs = now - started
    var ticks = s.pieces.map(function (p) { return { ms: p[0], kind: p[1] } })
    var gaps = []
    for (var i = 1; i < ticks.length; i++) gaps.push(ticks[i].ms - ticks[i - 1].ms)
    var median = gaps.length ? gaps.slice().sort(function (a, b) { return a - b })[Math.floor(gaps.length / 2)] : null
    var limit = threshold(median)
    var freezes = []
    for (var j = 1; j < ticks.length; j++) {
        if (ticks[j].ms - ticks[j - 1].ms > limit) freezes.push({ ms: ticks[j - 1].ms, length: ticks[j].ms - ticks[j - 1].ms })
    }
    var end = s.endedMs !== undefined && s.endedMs !== null ? s.endedMs : nowMs
    var frozenNow = false
    if (ticks.length && !s.end && end - ticks[ticks.length - 1].ms > limit) {
        freezes.push({ ms: ticks[ticks.length - 1].ms, length: end - ticks[ticks.length - 1].ms })
        frozenNow = true
    }
    var pieces = Object.keys(s.counts || {}).reduce(function (sum, k) { return sum + s.counts[k] }, 0)
    var written = s.output ? kTokens(s.output) + " written" : pieces + " piece" + (pieces === 1 ? "" : "s")
    var status = "", tone = ""
    switch (s.end) {
    case "done": status = "completed · " + written; tone = "green"; break
    case "cancelled": status = "cancelled by the client"; tone = "red"; break
    case "cut": status = "cut off with no finish · " + written; tone = "amber"; break
    case "timeout": status = "timed out"; tone = "red"; break
    case undefined: case null:
        if (!ticks.length && pieces === 0) status = "waiting to start · " + seconds(nowMs)
        else if (frozenNow) { var f = freezes[freezes.length - 1]; status = "frozen " + seconds(f.length) + " at " + seconds(f.ms); tone = "amber" }
        else {
            var kind = ticks.length ? ticks[ticks.length - 1].kind : "a"
            status = (kind === "t" ? "thinking" : kind === "x" ? "calling a tool" : "writing") + " · " + pieces + " piece" + (pieces === 1 ? "" : "s")
            if (freezes.length) { var g = freezes[freezes.length - 1]; status += " · froze " + seconds(g.length) + " at " + seconds(g.ms) }
        }
        break
    default: status = s.end === "error" ? "failed" : s.end; tone = "red"
    }
    var when = ""
    if (s.endedMs !== undefined && s.endedMs !== null) when = "ended " + Math.floor(Math.max(0, nowMs - s.endedMs) / 1000) + " s ago"
    else if (s.firstMs !== undefined && s.firstMs !== null) when = "first piece at " + seconds(s.firstMs)
    var detail = []
    if (s.model) detail.push(s.model)
    if (s.prompt) detail.push(kTokens(s.prompt) + " prompt" + (s.cached !== undefined && s.cached !== null ? ", " + (s.cached > 0 ? kTokens(s.cached) : "0") + " cached" : ""))
    if (s.dropped > 0) detail.push(s.dropped + " more pieces not drawn")
    var text = s.pieces.map(function (p) { return p.length > 3 ? p[3] : "" }).join("")
    var tail = (text.length > 160 ? "…" + text.slice(-160) : text).replace(/\n/g, " ")
    if (s.textCut) tail += " (text stopped at 64 KB)"
    return { id: s.id, title: s.machine ? s.client + " · " + s.machine : s.client, detail: detail.join(" · "), started: started, firstMs: s.firstMs, endedMs: s.endedMs,
             ticks: ticks, freezes: freezes, status: status, when: when, tone: tone, tail: tail }
}

// "turns off in 28 min · nothing is kept", for the switch's line.
function switchLine(state, now) {
    if (!state.on) return "Off. Nothing is kept."
    var minutes = state.offAt ? Math.max(1, Math.ceil((state.offAt - now) / 60000)) : null
    return (minutes ? "turns off in " + minutes + " min · " : "") + "nothing is kept"
}

// The seconds the lanes show, ending now.
var windowMs = 24000

// Where a moment of a lane falls across `width`, from `windowMs` ago to now.
function x(lane, ms, now, width) { return (lane.started + ms - now + windowMs) / windowMs * width }

// Colour names (Format.tones) for each piece's kind.
function colorKey(kind) { return kind === "t" ? "violet" : kind === "x" ? "sky" : "teal" }
