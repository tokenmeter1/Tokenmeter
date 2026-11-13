.pragma library
// Sums and ranges over the usage history (`GET /usage`), as the Mac app's Usage page counts them.

var ranges = [
    { id: "all", title: "All", phrase: "yet" },
    { id: "thisMonth", title: "This Month", phrase: "this month" },
    { id: "last30Days", title: "Last 30 Days", phrase: "in the last 30 days" },
    { id: "last7Days", title: "Last 7 Days", phrase: "in the last 7 days" },
    { id: "last3Days", title: "Last 3 Days", phrase: "in the last 3 days" },
    { id: "today", title: "Today", phrase: "today" }
]

// "yyyy-MM-dd" in the local time zone, the key days are kept under.
function key(date) {
    function two(n) { return (n < 10 ? "0" : "") + n }
    return date.getFullYear() + "-" + two(date.getMonth() + 1) + "-" + two(date.getDate())
}

function dateOf(day) {
    var parts = day.split("-")
    return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]))
}

function daysAgo(count) {
    var date = new Date()
    date.setHours(0, 0, 0, 0)
    date.setDate(date.getDate() - count)
    return date
}

// The first day of a range, or null for all time. "Last 7 Days" is today and the six before it.
function start(range) {
    switch (range) {
    case "thisMonth": var first = daysAgo(0); first.setDate(1); return first
    case "last30Days": return daysAgo(29)
    case "last7Days": return daysAgo(6)
    case "last3Days": return daysAgo(2)
    case "today": return daysAgo(0)
    default: return null
    }
}

function total(day) { return (day.prompt || 0) + (day.output || 0) }

// Only the days in the range.
function within(days, range) {
    var first = start(range)
    if (!first) return days
    var from = key(first), kept = {}
    for (var day in days) if (day >= from) kept[day] = days[day]
    return kept
}

// Every day together: requests, prompt, cached, output, and tokens by model and by client.
function sum(days) {
    var all = { requests: 0, prompt: 0, cached: 0, output: 0, models: {}, clients: {}, activeDays: 0, busiest: null }
    for (var key in days) {
        var day = days[key]
        all.requests += day.requests || 0; all.prompt += day.prompt || 0
        all.cached += day.cached || 0; all.output += day.output || 0
        for (var model in day.models || {}) all.models[model] = (all.models[model] || 0) + day.models[model]
        for (var client in day.clients || {}) all.clients[client] = (all.clients[client] || 0) + day.clients[client]
        if (total(day) > 0) {
            all.activeDays += 1
            if (!all.busiest || total(day) > all.busiest.tokens) all.busiest = { day: key, tokens: total(day) }
        }
    }
    all.total = all.prompt + all.output
    return all
}

// Days in a row with use, ending today (or yesterday, before today's first request).
function currentStreak(days) {
    var count = 0, offset = 0
    if (!days[key(daysAgo(0))] || total(days[key(daysAgo(0))]) === 0) offset = 1
    while (true) {
        var day = days[key(daysAgo(offset + count))]
        if (!day || total(day) === 0) return count
        count += 1
    }
}

function longestStreak(days) {
    var keys = Object.keys(days).filter(function (k) { return total(days[k]) > 0 }).sort()
    var longest = 0, run = 0, previous = null
    for (var i = 0; i < keys.length; i++) {
        var date = dateOf(keys[i])
        run = previous && Math.round((date - previous) / 86400000) === 1 ? run + 1 : 1
        longest = Math.max(longest, run)
        previous = date
    }
    return longest
}

function plural(count, word) { return count + " " + word + (count === 1 ? "" : "s") }

var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
function shortDate(date, year) { return months[date.getMonth()] + " " + date.getDate() + (year ? ", " + date.getFullYear() : "") }

// "Since Mar 24, 2026", "Nov 4 – Nov 10, 2026", "Nov 10, 2026".
function span(days, range) {
    var today = new Date(), first = start(range)
    if (!first) {
        var keys = Object.keys(days).filter(function (k) { return total(days[k]) > 0 }).sort()
        return keys.length ? "Since " + shortDate(dateOf(keys[0]), true) : ""
    }
    if (range === "today") return shortDate(today, true)
    return shortDate(first, first.getFullYear() !== today.getFullYear()) + " – " + shortDate(today, true)
}

// The bars of the chart: one per hour for a single day, else one per day, oldest first, gaps included.
function bars(days, range) {
    var result = []
    if (range === "today") {
        var hours = (days[key(daysAgo(0))] || {}).hours || []
        for (var hour = 0; hour < 24; hour++) result.push({ label: hour + ":00", value: hours[hour] || 0, tick: hour % 6 === 0 ? hour + ":00" : "" })
        return result
    }
    var first = start(range)
    if (!first) {
        var keys = Object.keys(days).sort()
        first = keys.length ? dateOf(keys[0]) : daysAgo(0)
    }
    var count = Math.round((daysAgo(0) - first) / 86400000) + 1
    var step = Math.max(1, Math.ceil(count / 6))
    for (var i = 0; i < count; i++) {
        var date = new Date(first.getFullYear(), first.getMonth(), first.getDate() + i)
        var day = days[key(date)]
        result.push({ label: shortDate(date, false), value: day ? total(day) : 0, tick: (count - 1 - i) % step === 0 ? shortDate(date, false) : "" })
    }
    return result
}

// [{ name, tokens }], most first.
function ranked(table) {
    return Object.keys(table).map(function (name) { return { name: name, tokens: table[name] } })
        .filter(function (item) { return item.tokens > 0 }).sort(function (a, b) { return b.tokens - a.tokens })
}
