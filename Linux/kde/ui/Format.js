.pragma library
// Number formats shared by every page; they match the Mac app's (compactTokens and shortTokens in App/).

function compactTokens(count) {
    if (count === undefined || count === null) return "—"
    var value = Math.max(0, count)
    if (value < 1000) return String(Math.round(value))
    if (Math.round(value / 1000) < 1000) return (value / 1000).toFixed(0) + "K"
    var units = [[1e6, "M"], [1e9, "B"], [1e12, "T"]]
    for (var i = 0; i < units.length; i++) {
        var scaled = value / units[i][0]
        if (Math.round(scaled * 10) / 10 < 1000 || i === units.length - 1)
            return scaled.toFixed(1).replace(/\.0$/, "") + units[i][1]
    }
}

function shortTokens(count) {
    if (count >= 1024 && count % 1024 === 0) return (count / 1024) + "K"
    return count >= 1000 ? (count / 1000).toFixed(1).replace(/\.0$/, "") + "K" : String(count)
}

function fixed(value, digits) {
    return value === undefined || value === null ? "—" : Number(value).toFixed(digits)
}

function has(value) { return value !== undefined && value !== null }

// A burn rate: "2.4×", "16×", or a dash when there is none.
function burn(value) { return has(value) ? (value >= 10 ? value.toFixed(0) : value.toFixed(1)) + "×" : "–" }

// "3h 12m" since a Unix time in seconds.
function uptime(startedAt) {
    if (!has(startedAt)) return "—"
    var seconds = Math.max(0, Math.floor(Date.now() / 1000 - startedAt))
    return Math.floor(seconds / 3600) + "h " + Math.floor(seconds % 3600 / 60) + "m"
}

function clock(time) {
    var d = new Date(time * 1000)
    function two(n) { return (n < 10 ? "0" : "") + n }
    return two(d.getHours()) + ":" + two(d.getMinutes()) + ":" + two(d.getSeconds())
}

// The state colours, the same on every page as in the Machine Room: violet for a request being answered, blue
// for data and a model loading, green for healthy, amber for a warning, red for something serious and grey
// for what isn't running. The Machine Room is always dark and draws them as they are here under `darkTones`;
// the other pages follow the desktop's theme, so on a light one they take the deeper `lightTones` set, which reads
// on white. Lime is a prefill helper on another machine. Pink, indigo and the paler ones stand for no state: they tell chart lines apart.
var darkTones = {
    violet: "#9675ff", blue: "#48b8ff", green: "#42d6a4", amber: "#ffb45c", red: "#ff6378", grey: "#6c7a94",
    pink: "#f07fd2", indigo: "#7b93ff", sky: "#a6dbff", lilac: "#c9b8ff", rose: "#f7bce6", slate: "#93a0ba",
    lime: "#d4f24a", teal: "#22d3ee", blueSoft: "#2f668c", greySoft: "#465066", onTone: "#101522"
}
var lightTones = {
    violet: "#6b46e5", blue: "#0a76c4", green: "#0a8560", amber: "#a86200", red: "#d92d4f", grey: "#5e6b84",
    pink: "#be2e96", indigo: "#4660d6", sky: "#4d9fd6", lilac: "#9a83ee", rose: "#d873c0", slate: "#6f7b93",
    lime: "#5e7a00", teal: "#0e8597", blueSoft: "#9cc8ea", greySoft: "#c9cfda", onTone: "#ffffff"
}

// The Machine Room's look, which every page of the window wears: the navy ground, the panels on it, the ink and
// the quieter second lines. main.qml hands it to every control as the window's palette, so a page that colours
// itself from `palette` is already in it; `Format.tones(palette.window)` then gives the Room's own state colours.
var room = {
    background: "#101522", sidebar: "#0c111d", surface: "#1a2334", raised: "#222d42", field: "#0d1320",
    ink: "#e8edf7", soft: "#c5ccdb", muted: "#93a0ba", faint: "#5d6a84", line: "#263045", accent: "#48b8ff", onAccent: "#0b111e"
}

// The set for a page whose window has this colour: `Format.tones(palette.window)`.
function tones(window) {
    return window && window.hslLightness !== undefined && window.hslLightness >= 0.5 ? lightTones : darkTones
}

// Chart lines that stand for no state, in the order they are handed out. Green, amber and red are kept for
// what they mean, so a line is never one of them.
function series(window) {
    var t = tones(window)
    return [t.blue, t.violet, t.pink, t.sky, t.rose, t.lilac, t.indigo, t.slate]
}

// One colour per server, stable while the set of servers seen stays the same.
function serverColor(id, ids, window) {
    var sorted = ids.slice().sort(), lines = series(window)
    return lines[Math.max(0, sorted.indexOf(id)) % lines.length]
}

function statusColor(status, window) {
    var t = tones(window)
    switch (status) {
    case "online": return t.green
    case "loading": return t.blue
    case "stopping": return t.amber
    case "failed": return t.red
    default: return t.grey
    }
}

function statusLabel(status) { return status ? status.charAt(0).toUpperCase() + status.slice(1) : "Offline" }

// "420ms", "1.25s", "12.3s", "2m 05s": a wait, short or long.
function duration(seconds) {
    if (!has(seconds)) return "—"
    function two(n) { return (n < 10 ? "0" : "") + n }
    if (seconds < 0.995) return (seconds * 1000).toFixed(0) + "ms"
    if (seconds < 60) return seconds.toFixed(seconds < 10 ? 2 : 1) + "s"
    if (seconds < 3600) return Math.floor(seconds / 60) + "m " + two(Math.floor(seconds) % 60) + "s"
    return Math.floor(seconds / 3600) + "h " + two(Math.floor(seconds % 3600 / 60)) + "m"
}

// "1,234,567".
function grouped(count) {
    var digits = String(Math.abs(Math.round(count))), result = ""
    while (digits.length > 3) {
        result = "," + digits.slice(-3) + result
        digits = digits.slice(0, -3)
    }
    return (count < 0 ? "-" : "") + digits + result
}

// "$0.42", "$12.50", "$1,234".
function dollars(amount) { return amount >= 100 ? "$" + grouped(amount) : "$" + amount.toFixed(2) }

// "$2", "$0.20", "$0.075": a price per million tokens with as many decimals as it needs.
function perMillion(price) {
    if (price === 0) return "free"
    if (price >= 1 && price === Math.round(price)) return "$" + price.toFixed(0)
    if (price >= 0.1) return "$" + price.toFixed(2)
    return "$" + price.toFixed(4).replace(/0+$/, "")
}

// "12 minutes ago", "3 hours ago", "yesterday", from a Unix time in seconds.
function ago(time) {
    var seconds = Math.max(0, Date.now() / 1000 - time)
    if (seconds < 90) return "just now"
    if (seconds < 3600) return Math.round(seconds / 60) + " minutes ago"
    if (seconds < 86400) return Math.round(seconds / 3600) === 1 ? "an hour ago" : Math.round(seconds / 3600) + " hours ago"
    return Math.round(seconds / 86400) === 1 ? "yesterday" : Math.round(seconds / 86400) + " days ago"
}

// Gizmo's colours: a star of each kind, and the hero card's night-blue.
var gizmo = { blue: "#4aa3ff", purple: "#a68cfa", gold: "#f5c442", orange: "#f0873d", night: "#1a1c2e", green: "#3fb950" }

// "Nov 12", from a Unix time in seconds.
function day(time) {
    var d = new Date(time * 1000)
    return ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.getMonth()] + " " + d.getDate()
}

// How a figure is known, drawn the same on every page: a dot says how a figure is known, a dash says it is not
// known and why. White stands for the engine or the machine, blue for Tokenmeter itself, violet for a judgment;
// a solid mark is direct, a ring is derived and a dotted ring is a guess. `mark` is the dot's colour, `word` the
// grade's name in text, `shape` one of "dot", "ring", "dotted" or "square". Same as `GradeStyle` in the Mac
// app (App/ConfidenceViews.swift). The light set is deeper so it reads on white.
var gradeOrder = ["measured", "timed", "averaged", "calculated", "declared", "inferred", "unknown"]
function grades(window) {
    var light = window && window.hslLightness !== undefined && window.hslLightness >= 0.5
    var ink = light ? "#2b3140" : "#e8ecf5", blue = light ? "#1f6fb2" : "#48b8ff", blueWord = light ? "#1f6fb2" : "#8fd3ff"
    var violet = light ? "#6b4fd8" : "#b9a6ff", violetWord = light ? "#6b4fd8" : "#c4b3ff", grey = light ? "#6b7385" : "#a3aec6"
    return {
        measured: { label: "Measured", shape: "dot", mark: ink, word: ink },
        averaged: { label: "Averaged", shape: "ring", mark: ink, word: ink },
        timed: { label: "Timed", shape: "dot", mark: blue, word: blueWord },
        calculated: { label: "Calculated", shape: "ring", mark: blue, word: blueWord },
        inferred: { label: "Inferred", shape: "dotted", mark: violet, word: violetWord },
        declared: { label: "Declared", shape: "square", mark: ink, word: ink },
        unknown: { label: "Unknown", shape: "dash", mark: grey, word: grey }
    }
}

// What each grade means, for a tooltip or the provenance card; the same sentences as `Evidence.meaning`.
var gradeMeaning = {
    measured: "The engine reported it.",
    timed: "Clocked from outside the engine, by Tokenmeter's Engine Proxy or a coding agent.",
    averaged: "The engine's totals between two readings.",
    calculated: "Exact arithmetic by Tokenmeter on figures that are known.",
    declared: "Something you told Tokenmeter.",
    inferred: "An estimate or a judgment, worked out from other figures.",
    unknown: "Nothing reports it."
}

// Why a figure is or isn't there: the dash's colour and its word. Reported shows the grade's dot instead.
function availability(state, window) {
    var light = window && window.hslLightness !== undefined && window.hslLightness >= 0.5
    switch (state) {
    case "reported": return { label: "Reported", color: light ? "#0a8560" : "#7fe8c4" }
    case "stale": return { label: "Last known", color: light ? "#a86200" : "#ffb45c" }
    case "unavailable": return { label: "Didn't answer", color: light ? "#a86200" : "#ffb45c" }
    case "notEnabled": return { label: "Can be switched on", color: light ? "#1f6fb2" : "#8fd3ff", link: true }
    case "notApplicable": return { label: "Not applicable", color: light ? "#6b7385" : "#a3aec6", hidden: true }
    default: return { label: "Not supported", color: light ? "#6b7385" : "#a3aec6" }
    }
}

// A figure summed over the online servers, with how it is known (`Confidence.total` in App/Confidence.swift):
// the sum over the servers that reported it, naming any left out (LM Studio and Ollama keep no token counter),
// so one server that can't say doesn't turn the whole total into a dash. `value` is null only when no online
// server reported it.
// Up with a model loaded: LM Studio, Ollama and Lemonade stay up with none ("No model loaded"), and have nothing
// to serve or add to a total (`ServerSnapshot.hasModel`).
function serving(server) { return server.status === "online" && !!server.model && server.model !== "No model loaded" }

function total(servers, field) {
    var online = servers.filter(serving)
    if (online.length === 0) return { value: null, figure: { grade: "unknown", availability: { state: "notApplicable" }, source: "", method: "No server is online." } }
    var sum = 0, reported = 0, missing = [], never = true
    for (var i = 0; i < online.length; i++) {
        var v = online[i][field]
        var f = online[i].figures ? online[i].figures[field] : null
        var state = f && f.availability ? f.availability.state : ""
        if (v === undefined || v === null) {
            if (state === "notApplicable") continue
            missing.push(online[i].model + " (" + online[i].engine + ")")
            if (state !== "notSupported") never = false
        } else {
            sum += v
            reported++
        }
    }
    var names = missing.join(", ")
    if (reported === 0 && missing.length > 0) return { value: null, figure: { grade: "unknown", availability: { state: never ? "notSupported" : "unavailable" }, source: "",
        method: "None of the online servers reports it: " + names + "." } }
    var counted = missing.length === 0 ? online.length : reported
    var figure = { grade: "calculated", availability: { state: "reported" },
        source: missing.length === 0 ? "every online server" : "the online servers that report it",
        method: "The sum over " + counted + " online server" + (counted === 1 ? "" : "s") + "." }
    if (missing.length > 0) figure.caveat = "Leaves out " + names + ", which " + (missing.length === 1 ? "doesn't" : "don't") + " report it."
    return { value: sum, figure: figure }
}

// The figures a server card shows, in order, with the names the Telemetry tab gives them; the same as
// `ServerFigure` in App/Confidence.swift.
var figureOrder = [
    ["generationTPS", "Generation speed"], ["promptTPS", "Prompt speed"], ["activeRequests", "Active requests"],
    ["deferredRequests", "Waiting requests"], ["slots", "Parallel slots"], ["requestsServed", "Requests served"],
    ["tokensGenerated", "Tokens written"], ["promptTokens", "Prompt tokens read"], ["memoryUsedGB", "Model memory"],
    ["contextUsedFraction", "Context in use"], ["cacheHitRate", "Prompt cache share"], ["firstToken", "First token time"],
    ["requestLatency", "Request time"], ["queueWait", "Queue wait"]
]

// A server's Telemetry lines, [{ figure, label, provenance }]: its own grades when it sent them, else the
// engine kind's table (`kindRows`, from `GET /engines`), else none.
function telemetryRows(server, kindRows) {
    var figures = server && server.figures ? server.figures : null
    if (!figures) return kindRows || []
    var rows = []
    for (var i = 0; i < figureOrder.length; i++) {
        var key = figureOrder[i][0]
        if (figures[key]) rows.push({ figure: key, label: figureOrder[i][1], provenance: figures[key] })
    }
    return rows
}

// How much of an engine Tokenmeter sees: { visible, applicable, switchable, never, missing }, leaving out what
// doesn't apply; the same count as `TelemetryCoverage`.
function coverage(rows) {
    var c = { visible: 0, applicable: 0, switchable: 0, never: 0, missing: 0 }
    for (var i = 0; i < rows.length; i++) {
        var p = rows[i].provenance || {}, state = p.availability ? p.availability.state : "notSupported"
        if (state === "notApplicable") continue
        c.applicable++
        if ((state === "reported" || state === "stale") && p.grade && p.grade !== "unknown") c.visible++
        else if (state === "notEnabled") c.switchable++
        else if (state === "notSupported") c.never++
        else c.missing++
    }
    return c
}

// The colour of one figure's segment in a Telemetry meter: its grade's mark when known, its dash's otherwise.
function segmentColor(provenance, window) {
    var p = provenance || {}, state = p.availability ? p.availability.state : "notSupported"
    if ((state === "reported" || state === "stale") && p.grade && p.grade !== "unknown") return grades(window)[p.grade].mark
    return availability(state, window).color
}

// A model's prefill helper on another machine (oMLX's Prefill Accelerator), as the Mac app's PrefillHelper.line:
// "Prefill offloaded to gpu-box · NVIDIA RTX A6000 · Ethernet · 56 of 58 layers" while a prompt is read with it,
// else "Prefill helper gpu-box: ready · …".
function helperState(h) {
    if (h.reading) return "Reading a prompt"
    var words = { ready: "Ready", working: "Reading a prompt", connecting: "Connecting", offline: "Not answering",
                  error: "Failed", stopped: "Stopped", needs_files: "Needs the model's files",
                  files_missing: "Needs the model's files", copying: "Copying the model's files", files_ready: "Files ready" }
    return words[h.state] || (h.state ? h.state.replace(/_/g, " ") : "Unknown")
}
function helperLine(h) {
    var parts = [h.reading ? "Prefill offloaded to " + h.name : "Prefill helper " + h.name + ": " + helperState(h).toLowerCase()]
    if (h.device) parts.push(h.device)
    var link = { thunderbolt: "Thunderbolt", ethernet: "Ethernet", wifi: "Wi-Fi", "wi-fi": "Wi-Fi" }[String(h.link || "").toLowerCase()]
    if (link || h.link) parts.push(link || h.link)
    if (h.held !== undefined && h.held !== null) parts.push(h.used !== undefined && h.used !== null ? h.used + " of " + h.held + " layers" : h.held + " layers")
    return parts.join(" · ")
}
function helperLast(h) {
    if (!(h.lastTokens > 0) || !(h.lastSeconds > 0)) return ""
    return "Last prompt with it " + grouped(h.lastTokens) + " tok in " + h.lastSeconds.toFixed(1)
         + " s (" + Math.round(h.lastTokens / h.lastSeconds) + " tok/s)"
}

// "214 MB/s", "940 KB/s", as the Mac app's NetworkWords.rate.
function rate(bytesPerSecond) {
    var b = bytesPerSecond || 0
    if (b >= 1e9) return (b / 1e9).toFixed(2) + " GB/s"
    if (b >= 1e6) return (b / 1e6).toFixed(b >= 1e8 ? 0 : 1) + " MB/s"
    if (b >= 1e3) return (b / 1e3).toFixed(0) + " KB/s"
    return b.toFixed(0) + " B/s"
}
// "0.6 ms", "12 ms", "1.2 s".
function millis(ms) {
    if (ms >= 1000) return (ms / 1000).toFixed(1) + " s"
    return ms >= 10 ? ms.toFixed(0) + " ms" : ms.toFixed(1) + " ms"
}
// "5 GbE", "2.5 GbE", "Wi-Fi" for a network card.
function cardLink(card) {
    if (card.wireless) return "Wi-Fi"
    if (!(card.speedMbps > 0)) return ""
    if (card.speedMbps >= 1000) { var g = card.speedMbps / 1000; return (g === Math.round(g) ? g.toFixed(0) : g.toFixed(1)) + " GbE" }
    return card.speedMbps + " Mb/s"
}

// Text for a Label with Text.StyledText: < > & and quotes as entities.
function escape(text) {
    return String(text === undefined || text === null ? "" : text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
}

// Labels for the River chart's surge marks (marks: [{x, ratio}]) on one line between left and right, never
// touching: a label starts just right of its mark (pulled left at the right edge), and surges whose labels would
// touch share one, "3 surges, up to 12.5×", starting at the first. width(text) measures a label. The same as
// TokenRiver.surgeLabels in App/ and surgeLabels in web/app.js.
function surgeText(count, top) {
    return count === 1 ? "Surge " + top.toFixed(1) + "×" : count + " surges, up to " + top.toFixed(1) + "×"
}

function surgeLabels(marks, left, right, width, gap) {
    if (gap === undefined) gap = 8
    function placed(g) {
        g.text = surgeText(g.count, g.top)
        var size = width(g.text)
        g.start = Math.max(left, Math.min(g.anchor + 4, right - size))
        g.end = g.start + size
        return g
    }
    var sorted = marks.slice().sort(function (a, b) { return a.x - b.x })
    var groups = []
    for (var i = 0; i < sorted.length; i++) {
        var g = placed({ anchor: sorted[i].x, count: 1, top: sorted[i].ratio })
        while (groups.length > 0 && g.start < groups[groups.length - 1].end + gap) {
            var last = groups.pop()
            g = placed({ anchor: last.anchor, count: last.count + g.count, top: Math.max(last.top, g.top) })
        }
        groups.push(g)
    }
    return groups.map(function (g) { return { start: g.start, text: g.text, count: g.count } })
}

// Whether version a ("0.8.99") comes before version b ("0.8.100"), part by part as numbers.
function versionBefore(a, b) {
    var x = String(a).split("."), y = String(b).split(".")
    for (var i = 0; i < Math.max(x.length, y.length); i++) {
        var p = parseInt(x[i] || "0", 10) || 0, q = parseInt(y[i] || "0", 10) || 0
        if (p !== q) return p < q
    }
    return false
}

// For screen readers: a number said plainly, and a sentence that sums up a chart of lines ([{ name, points: [{ v }] }])
// by each line's latest value and the range it moved in.
function saidNumber(value) {
    var size = Math.abs(value)
    return size >= 100 ? value.toFixed(0) : size >= 10 ? value.toFixed(1) : String(Math.round(value * 100) / 100)
}
function saidLines(series, suffix) {
    var parts = []
    for (var i = 0; i < series.length; i++) {
        var points = series[i].points || []
        if (points.length === 0) continue
        var low = Infinity, high = -Infinity
        for (var j = 0; j < points.length; j++) { low = Math.min(low, points[j].v); high = Math.max(high, points[j].v) }
        parts.push((series[i].name ? series[i].name + ": " : "") + "now " + saidNumber(points[points.length - 1].v) + suffix
                   + ", between " + saidNumber(low) + " and " + saidNumber(high) + suffix)
    }
    if (parts.length === 0) return "No data yet."
    return (parts.length === 1 ? "" : parts.length + " lines. ") + parts.join(". ") + "."
}
