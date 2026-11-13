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

var palette = ["#3fb950", "#3b82f6", "#a855f7", "#f59e0b", "#ec4899", "#14b8a6", "#ef4444", "#eab308"]

// One colour per server, stable while the set of servers seen stays the same.
function serverColor(id, ids) {
    var sorted = ids.slice().sort()
    return palette[Math.max(0, sorted.indexOf(id)) % palette.length]
}

function statusColor(status) {
    switch (status) {
    case "online": return "#3fb950"
    case "loading": case "stopping": return "#f59e0b"
    case "failed": return "#ef4444"
    default: return "#8b8b8b"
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
