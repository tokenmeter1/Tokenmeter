import QtQuick
import QtCore

// Reads the tokenmeter service's live state on a timer: the status endpoint's JSON, schema 1 (StatusReport in
// App/StatusJSON.swift), the same JSON the Mac app serves. Every page and the tray widget
// bind to one of these.
QtObject {
    id: backend

    // Where the service answers. `mock` instead names a folder of sample answers (status.json, usage.json,
    // engines.json), for working on the pages without a service.
    property string base: "http://127.0.0.1:7733"
    property string mock: ""
    readonly property string url: mock ? mock + "/status.json" : base + "/status?history=1" + (watching ? "" : "&watch=0")
    property int interval: 2000
    // Off while nobody can see what this reads (the app's window minimized or closed to the notification area).
    property bool running: true
    // Whether someone is looking at what this reads. A reader that only feeds a small icon (the widget while it is
    // folded) says it isn't, and the service is then free to rest when no server is up.
    property bool watching: true
    // Whether to also read the usage history and the saved engines; the tray widget shows neither.
    property bool detailed: true

    // The last answer, parsed; null until the service answers.
    property var snapshot: null
    property bool connected: false
    property string error: ""

    readonly property var servers: snapshot && snapshot.servers ? snapshot.servers : []
    readonly property var history: snapshot && snapshot.history ? snapshot.history : []
    // Memory, GPU and power: memoryTotalGB, memoryAvailableGB, memoryPressure, swapUsedGB, gpuPercent,
    // gpuMemoryGB, and powerWatts, cpuWatts and gpuWatts where the machine says what it draws.
    readonly property var system: snapshot && snapshot.system ? snapshot.system : ({})
    // Today's tokens: requests, prompt (cached included), cached, output.
    readonly property var today: snapshot && snapshot.today ? snapshot.today : ({})
    readonly property int todayTokens: (today.prompt || 0) + (today.output || 0)
    readonly property string hostName: snapshot ? (snapshot.chip || snapshot.host || "") : ""
    readonly property var online: servers.filter(function (s) { return s.status === "online" })
    readonly property real totalThroughput: sum("generationTPS")
    // Every server id in the history, so a chart line keeps its colour and name after its server stops.
    readonly property var seenIds: {
        var ids = {}
        for (var i = 0; i < history.length; i++) for (var id in history[i].throughput) ids[id] = true
        for (var j = 0; j < servers.length; j++) ids[servers[j].id] = true
        return Object.keys(ids)
    }

    // Tokens by day ("yyyy-MM-dd"), every server together and per server ("host:port"); see `GET /usage`.
    property var usage: ({ days: {}, servers: {}, streak: 0 })
    // The servers added by hand, and the kinds of engine that can be added; see `GET /engines`.
    property var engines: []

    // The Monitor cards folded down to their header, one key per line, kept across launches.
    property var folds: keptSettings("MonitorCards", "collapsed")
    function isFolded(key) { return folds.collapsed.split("\n").indexOf(key) >= 0 }
    function toggleFold(key) {
        var keys = folds.collapsed.split("\n").filter(function (k) { return k !== "" })
        var at = keys.indexOf(key)
        if (at >= 0) keys.splice(at, 1); else keys.push(key)
        folds.collapsed = keys.join("\n")
    }
    // The lines switched off in the Monitor's GPU Load chart (a machine's address, "here" or "memory"), one per
    // line of text, kept across launches. Kept as the ones switched off, so a machine added later shows.
    property var gpuChart: keptSettings("GPUChart", "hidden")

    // A Settings object with one text property `name` in `category` of ~/.config/tokenmeter-kde.conf. QtCore's Settings
    // where Qt has it (6.5 and later); Qt.labs.settings, which newer Qt calls deprecated, only on older Qt. Both
    // write the same INI file, so what was saved before stays.
    function keptSettings(category, name) {
        var file = String(StandardPaths.writableLocation(StandardPaths.ConfigLocation)) + "/tokenmeter-kde.conf"
        var body = '; category: "' + category + '"; property string ' + name + ': "" }'
        try {
            return Qt.createQmlObject('import QtCore; Settings { location: "' + file + '"' + body, backend, "KeptSettings")
        } catch (e) {
            return Qt.createQmlObject('import Qt.labs.settings; Settings { fileName: "' + file.replace(/^file:\/\//, "") + '"' + body,
                                      backend, "KeptSettings")
        }
    }
    // The time range each history page shows, kept across launches, and the one picked last on any of them: Usage,
    // Performance, Sessions and Dig Deeper open on that one when they offer it, so "Last 7 Days" follows from page to
    // page. A page that doesn't offer it (Sessions has no "All") keeps the one last picked on it. Named as the Usage
    // page names them ("today", "last7Days", …), with "hour" and "days14" for the two only Dig Deeper and Sessions have.
    // As JSON: { shared, pages: { page: range } }. A page named with `alone` (the Monitor's chart) is only remembered.
    property var rangesKept: mock === "" ? keptSettings("Ranges", "kept") : null
    property var ranges: {
        try { var read = JSON.parse(rangesKept ? rangesKept.kept : ""); if (read && read.pages) return read } catch (e) {}
        return { shared: "", pages: {} }
    }
    function rangeFor(page, offered, fallback, alone) {
        if (!alone && offered.indexOf(ranges.shared) >= 0) return ranges.shared
        return offered.indexOf(ranges.pages[page]) >= 0 ? ranges.pages[page] : fallback
    }
    function setRange(page, range, alone) {
        var pages = {}
        for (var key in ranges.pages) pages[key] = ranges.pages[key]
        pages[page] = range
        var next = { shared: alone ? ranges.shared : range, pages: pages }
        ranges = next
        if (rangesKept) rangesKept.kept = JSON.stringify(next)
    }
    // The Share sheet's size and each kind of card's boxes, as JSON ({ size, boxes: { kind: { off, on } } }).
    property var shareKept: keptSettings("Share", "kept")
    function gpuLineShown(id) { return gpuChart.hidden.split("\n").indexOf(id) < 0 }
    function setGPULineShown(id, shown) {
        var ids = gpuChart.hidden.split("\n").filter(function (k) { return k !== "" && k !== id })
        if (!shown) ids.push(id)
        gpuChart.hidden = ids.join("\n")
    }
    property var kinds: []

    // Gizmo's incident drills (App/Drills.swift): the drill being played (GET /drill's brief), or null. While one is,
    // the Machine Room and Sessions read the drill's own recording on the /drill/ routes instead of this machine's,
    // nothing can be changed, and the window shows the drill bar.
    property var drill: null
    // When it started (ms), the figure pinned as the evidence ({ anchor, label }), how many hints were shown, and the
    // reveal once a verdict is given.
    property real drillStarted: 0
    property var drillPin: null
    property int drillHints: 0
    property var drillReveal: null
    property bool drillLookAgain: false
    property bool drillLookedAgain: false
    // The drills there are (GET /drills), for Gizmo's page.
    property var drills: []
    // Gizmo's case file: a line for each drill solved, by id, and whether all were solved with the evidence.
    property var drillCases: ({})
    property bool investigator: false
    function loadDrills() {
        get("/drills", function (answer) {
            backend.drills = answer.drills || []
            backend.drillCases = answer.cases || {}
            backend.investigator = answer.investigator === true
        })
    }
    function startDrill(id) {
        get("/drill?drill=" + encodeURIComponent(id), function (brief) {
            backend.drillPin = null
            backend.drillHints = 0
            backend.drillReveal = null
            backend.drillLookAgain = false
            backend.drillLookedAgain = false
            backend.drillStarted = Date.now()
            backend.drill = brief
        })
    }
    function leaveDrill() {
        backend.drill = null
        backend.drillPin = null
        backend.drillReveal = null
    }
    function pin(anchor, label) {
        if (!backend.drill || backend.drillReveal) return
        backend.drillPin = backend.drillPin && backend.drillPin.anchor === anchor ? null : { anchor: anchor, label: label }
    }
    function pinned(anchor) { return backend.drill !== null && backend.drillPin !== null && backend.drillPin.anchor === anchor }
    function answerDrill(verdict) {
        if (!backend.drill) return
        var id = backend.drill.id
        get("/drill/reveal?drill=" + encodeURIComponent(id) + "&verdict=" + verdict
            + (backend.drillPin ? "&pin=" + encodeURIComponent(backend.drillPin.anchor) : ""), function (answer) {
            if (!backend.drill || backend.drill.id !== id) return
            // A wrong verdict is answered "look again" once; the second gives the answer whatever it is.
            if (!answer.right && !backend.drillLookedAgain) { backend.drillLookedAgain = true; backend.drillLookAgain = true; return }
            backend.drillLookAgain = false
            answer.seconds = Math.round((Date.now() - backend.drillStarted) / 1000)
            backend.drillReveal = answer
            // Solved: into Gizmo's case file (the one change a drill makes, and to Gizmo, never to the figures).
            if (answer.right) backend.recordDrill(id, answer.seconds, answer.pinRight)
        })
    }
    // A drill's page asks the drill's routes for what it would ask the service: "/room/campus?at=…" becomes
    // "/drill/room/campus?drill=queue&at=…". Every other path is left as it is.
    readonly property var drillPaths: ["/room/campus", "/xray", "/xray/session", "/xray/trace"]
    function drillPath(path) {
        if (!backend.drill) return path
        var mark = path.indexOf("?"), bare = mark < 0 ? path : path.slice(0, mark), query = mark < 0 ? "" : path.slice(mark + 1)
        if (backend.drillPaths.indexOf(bare) < 0) return path
        return "/drill" + bare + "?drill=" + encodeURIComponent(backend.drill.id) + (query !== "" ? "&" + query : "")
    }
    // A drill's figure as a drawer row names it (Drills.anchor): "facility.activity.waiting".
    function drillAnchor(kind, section, row) {
        return kind + "." + section + "." + String(row).toLowerCase().replace(/[^a-z0-9]+/g, " ").trim().split(" ").join("-")
    }

    function get(path, done) {
        path = drillPath(path)
        var request = new XMLHttpRequest()
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE) return
            if (request.status !== 200 && !(request.status === 0 && request.responseText.length > 0)) return
            try { done(JSON.parse(request.responseText)) } catch (e) {}
        }
        // A sample answer is the same whatever the query asks for.
        request.open("GET", mock ? mock + path.split("?")[0] + ".json" : base + path)
        request.send()
    }

    // Asks the service to change something. `done(error, answer)` gets "" and the parsed answer when it worked.
    // A drill solved, for Gizmo's case file; sent past the drill's lock on changes, and the list read again.
    function recordDrill(id, seconds, pinned) {
        if (mock) return
        var request = new XMLHttpRequest()
        request.onreadystatechange = function () { if (request.readyState === XMLHttpRequest.DONE) backend.loadDrills() }
        request.open("POST", base + "/gizmo")
        request.send(JSON.stringify({ action: "drill", value: { id: id, seconds: seconds, pinned: pinned } }))
    }
    function send(method, path, body, done) {
        if (mock) { if (done) done("Sample data can't be changed.", null); return }
        if (drill && method !== "GET") { if (done) done("This is a drill: a sample recording, so nothing in it can be changed.", null); return }
        var request = new XMLHttpRequest()
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE) return
            var ok = request.status === 200 || request.status === 204
            var answer = null
            if (ok && request.responseText) { try { answer = JSON.parse(request.responseText) } catch (e) {} }
            if (done) done(ok ? "" : backend.refusal(request.status, request.responseText, method, path), answer)
        }
        request.open(method, base + path)
        request.send(typeof body === "string" ? body : JSON.stringify(body))
    }

    // Why a change didn't go through, in words that say what to do: the service's own reason when it gave one,
    // otherwise what the answer (or its absence) means. An empty answer is not "the service isn't running"
    // when the window is talking to it.
    function refusal(status, text, method, path) {
        var said = (text || "").trim()
        if (said !== "") return said
        if (status === 0) return backend.connected
            ? "The Tokenmeter service didn't answer this time. Try again in a moment; if it keeps happening, its log says why (journalctl --user -u tokenmeter)."
            : "The Tokenmeter service isn't running, so this can't be changed. Start it, and try again."
        if (status === 404 || status === 405) return "This Tokenmeter service is older than the window and can't do this yet. Update the service (run Linux/install.sh again, or update the Flatpak), then restart it."
        if (status === 403) return "The Tokenmeter service only takes changes from this computer."
        if (status === 413) return "That was too large for the Tokenmeter service to take."
        if (status >= 500) return "The Tokenmeter service failed while doing this (error " + status + "). Its log says why: journalctl --user -u tokenmeter."
        return "The Tokenmeter service refused this (" + method + " " + path.split("?")[0] + " answered " + status + ")."
    }

    // What Tokenmeter noticed: open findings, the last day's resolved ones, the models still learning their
    // normal, the Doctor's findings and the sensitivity; see `GET /insights`.
    property var insights: ({ open: [], recent: [], learning: [], doctor: [], sensitivity: "normal" })
    function refreshInsights() { get("/insights", function (answer) { backend.insights = answer }) }
    function markNormal(id) { send("POST", "/insights/normal", { id: id }, function (error, answer) { if (answer) backend.insights = answer }) }
    // The History tab: findings' moments and the changes seen (restarts, versions, context sizes, new models,
    // machines that stopped answering), newest first, and how many days are kept; see `GET /insights/history`.
    property var insightsHistory: ({ days: 90, choices: [30, 90, 180, 365], events: [] })
    function refreshHistory() { get("/insights/history", function (answer) { backend.insightsHistory = answer }) }
    // Visibility: how much of each engine, here and on the connected machines, Tokenmeter can see; see
    // `GET /insights/visibility`.
    property var visibility: ({ engines: 0, machines: 0, rows: [], unlocks: [], never: [] })
    function refreshVisibility() { get("/insights/visibility", function (answer) { backend.visibility = answer }) }
    function setRetention(days) { send("POST", "/insights/retention", { days: days }, function (error, answer) { if (answer) backend.insightsHistory = answer }) }
    function setSensitivity(level) { send("POST", "/insights/sensitivity", { level: level }, function (error, answer) { if (answer) backend.insights = answer }) }

    // What coding agents reported lately, and the agents that can be taught to report; see `GET /agents`.
    property var agents: ({ reporters: [], folder: "", waiting: [], replies: [] })
    function refreshAgents() { get("/agents", function (answer) { backend.agents = answer }) }
    // What agents are running now and what ended lately (`GET /agents/live`): the Monitor's Agents Live card.
    property var live: null
    function refreshLive() { get("/agents/live", function (answer) { backend.live = answer }) }

    // What each page says when it is empty, and its buttons; see `GET /empty` and EmptyState.qml.
    property var emptyPages: ({})
    function refreshEmpty() { get("/empty", function (answer) { backend.emptyPages = answer }) }
    // A page's button asking the window to do a command palette action ("connect-agent", "settings:proxy"…).
    signal actionRequested(string action)
    // A Share button: the window opens the Share sheet (ShareSheet.qml) for a card of this `kind` (`GET /share/card`).
    signal shareRequested(string kind, var params)
    function share(kind, params) { shareRequested(kind, params || {}) }

    // What the status report leaves out about the Monitor's servers: each one's extra figures and latest
    // requests, named requests, and the order the cards were arranged in; see `GET /monitor`.
    property var details: ({ servers: [], named: [], order: [] })
    function refreshDetails() { get("/monitor", function (answer) { backend.details = answer }) }
    function detail(id) {
        var list = details.servers || []
        for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i]
        return null
    }
    // The card's place: what its order is saved under, and what the hour and day charts file its speed under.
    function place(server) {
        var found = detail(server.id)
        return found ? found.place : server.id
    }
    // The servers in the order the cards were arranged; one not placed yet comes after the rest.
    readonly property var orderedServers: {
        var order = details.order || []
        function rank(server) {
            var index = order.indexOf(backend.place(server))
            return index < 0 ? order.length : index
        }
        return servers.map(function (server, index) { return { server: server, rank: rank(server), index: index } })
            .sort(function (a, b) { return a.rank !== b.rank ? a.rank - b.rank : a.index - b.index })
            .map(function (entry) { return entry.server })
    }
    // Lookups by key, for the Monitor's Repeaters, which go over StableKeys so their cards are kept from one
    // refresh to the next. Each gives something to draw even for a key that has just gone, until its card does.
    function serverWithId(id) {
        for (var i = 0; i < servers.length; i++) if (servers[i].id === id) return servers[i]
        return { id: id }
    }
    function remoteCard(key) {
        for (var i = 0; i < remoteCards.length; i++) if (remoteCards[i].key === key) return remoteCards[i]
        return { key: key, machineName: "", server: { id: key } }
    }
    function machineAt(address) {
        for (var i = 0; i < machines.length; i++) if (machines[i].address === address) return machines[i]
        return { address: address }
    }
    // Puts the card at `from` where the card at `to` is and saves the order. Places of servers that aren't
    // running keep their turn, so a card comes back where it was.
    function moveCard(from, to) {
        var saved = (details.order || []).slice()
        var keys = saved.concat(orderedServers.map(place).filter(function (key) { return saved.indexOf(key) < 0 }))
        var a = keys.indexOf(from), b = keys.indexOf(to)
        if (from === to || a < 0 || b < 0) return
        keys.splice(a, 1)
        keys.splice(b, 0, from)
        // Shown at once; the service's answer then says the same.
        backend.details = { servers: details.servers || [], named: details.named || [], order: keys }
        send("POST", "/monitor", { order: keys }, function (error, answer) { if (answer) backend.details = answer })
    }

    // The Machines section's machines: this one first ("here"), then every other machine added in Settings, each
    // { id, name, chip, address, local, online, supported, watts, cpu, gpu, memory }; see `GET /servers`.
    property var serverList: []
    function refreshServers() { get("/servers", function (answer) { backend.serverList = answer.servers || [] }) }
    // The sidebar's rows go over these keys, so they are kept from one refresh to the next.
    property StableKeys serverKeys: StableKeys { values: backend.serverList.length > 0 ? backend.serverList.map(function (s) { return s.id }) : ["here"] }
    function serverRow(id) {
        for (var i = 0; i < serverList.length; i++) if (serverList[i].id === id) return serverList[i]
        return { id: id, name: "", address: id === "here" ? "" : id, local: id === "here", online: id === "here" && connected }
    }

    // Other machines running Tokenmeter, added in Settings, each with its last status report; see `GET /machines`.
    property var machines: []
    function refreshMachines() { get("/machines", function (answer) { backend.machines = answer.machines || [] }) }
    // The mesh this machine is in: its members, the machines asking to join it (now, put away with Not Now, and
    // ignored) and the ones this machine asks; see `GET /mesh`. Decisions go to `POST /mesh`.
    property var mesh: ({ members: [], requests: [], later: [], ignored: [], asking: [], found: [] })
    function refreshMesh() { get("/mesh", function (answer) { backend.mesh = answer }) }
    function decideMesh(decision, done) {
        send("POST", "/mesh", decision, function (error, answer) {
            if (answer) backend.mesh = answer
            refreshMachines()
            if (done) done(error)
        })
    }

    // The engines saved on those machines, which each lists in its status report (without any API key): shown
    // beside this machine's own, marked as remote, and never edited or removed from here. Each is { key,
    // machine (the address it was added by), machineName, online, engine { id, kind, kindName, name, host,
    // port }, address ("studio:8080"), servers (that machine's servers the engine stands for) }.
    readonly property var sharedEngines: {
        var local = ["127.0.0.1", "localhost", "::1"], list = []
        for (var i = 0; i < machines.length; i++) {
            var machine = machines[i], report = machine.report
            if (!report || !report.engines) continue
            for (var j = 0; j < report.engines.length; j++) {
                var engine = report.engines[j], here = local.indexOf(engine.host) >= 0
                var servers = (report.servers || []).filter(function (server) {
                    return server.port === engine.port && (server.host === engine.host || (here && local.indexOf(server.host) >= 0))
                }).map(function (server) {
                    // The report's times are written out; the cards count in seconds.
                    var copy = Object.assign({}, server)
                    if (typeof copy.startedAt === "string") copy.startedAt = Date.parse(copy.startedAt) / 1000
                    return copy
                })
                list.push({ key: "remote:" + machine.address + "/" + engine.id, machine: machine.address, machineName: report.host || machine.address,
                            online: machine.online === true, engine: engine, address: (here ? report.host : engine.host) + ":" + engine.port, servers: servers })
            }
        }
        return list
    }

    // The charts' last hour or day, one point a minute, with the name of each line; see `GET /history`.
    function readHistory(span, done) { get("/history?span=" + span, done) }

    // Whose history the Usage and Performance pages show: "all" (this computer and every machine that shares
    // its usage history, with nothing counted twice), "here", or one machine's address.
    property string machine: "all"
    // The machines that share their usage history, each { address, name }.
    readonly property var sharers: machines.filter(function (m) { return m.sharesHistory === true }).map(function (m) {
        return { address: m.address, name: m.report && m.report.host ? m.report.host : m.address }
    })
    // `machine` as it can be shown now: a machine that stopped sharing reads as all of them.
    readonly property string machineScope: machine === "all" || machine === "here"
        || sharers.some(function (s) { return s.address === machine }) ? machine : "all"
    onMachineScopeChanged: refreshUsage()
    // The count of machines sharing changes what "all" adds up.
    readonly property int sharing: sharers.length
    onSharingChanged: refreshUsage()

    // The other machines' servers, for cards on the Monitor next to this computer's: each { key, address,
    // machineName, server }. A server this computer watches itself is left out (the service says which, in `cards`).
    readonly property var remoteCards: {
        var list = []
        for (var i = 0; i < machines.length; i++) {
            var machine = machines[i], report = machine.report
            if (!report || machine.online !== true) continue
            var cards = machine.cards || []
            for (var j = 0; j < (report.servers || []).length; j++) {
                var server = report.servers[j]
                if (cards.indexOf(server.id) < 0) continue
                var copy = Object.assign({}, server)
                if (typeof copy.startedAt === "string") copy.startedAt = Date.parse(copy.startedAt) / 1000
                copy.requests = (copy.requests || []).map(function (row) {
                    var request = Object.assign({}, row)
                    request.time = seconds(request.time)
                    return request
                })
                list.push({ key: machine.address + "/" + server.id, address: machine.address, machineName: report.host || machine.address, server: copy })
            }
        }
        return list
    }

    // The whole mesh at once, for the tray widget: this computer's servers and every connected machine's, the
    // speed and today's tokens added up, and the models with the same name on several machines as one row.
    // The widget isn't `detailed`, so it reads the machines itself (`readsMachines`); the app's pages already do.
    property bool readsMachines: false
    property Timer machinesTimer: Timer {
        interval: backend.watching ? 5000 : 15000
        running: backend.running && backend.readsMachines && !backend.detailed && backend.connected
        repeat: true
        triggeredOnStart: true
        onTriggered: backend.refreshMachines()
    }
    // This computer's own name, as the other machines list it ("fedora"), not its chip.
    readonly property string machineName: snapshot && snapshot.host ? snapshot.host : "This computer"
    // The connected machines that answer, each { address, name, report }.
    readonly property var meshMachines: machines.filter(function (m) { return m.online === true && m.report }).map(function (m) {
        return { address: m.address, name: m.report.host || m.address, report: m.report }
    })
    // Every server, each { key, server, machine ("" here), machineName, address (where clients reach it) }.
    readonly property var meshServers: servers.map(function (s) {
        return { key: s.id, server: s, machine: "", machineName: machineName, address: s.host || "127.0.0.1" }
    }).concat(remoteCards.map(function (c) {
        return { key: c.key, server: c.server, machine: c.address, machineName: c.machineName, address: reachable(c.server.host, c.address) }
    }))
    readonly property var meshOnline: meshServers.filter(function (e) { return e.server.status === "online" })
    readonly property real meshThroughput: {
        var total = 0
        for (var i = 0; i < meshServers.length; i++) total += meshServers[i].server.generationTPS || 0
        return total
    }
    // Today on every machine, each counting only its own requests.
    readonly property var meshToday: {
        var sum = { requests: today.requests || 0, tokens: todayTokens }
        for (var i = 0; i < meshMachines.length; i++) {
            var t = meshMachines[i].report.today || {}
            sum.requests += t.requests || 0
            sum.tokens += (t.prompt || 0) + (t.output || 0)
        }
        return sum
    }
    // One row per model, the same model on several machines (or servers) together: { model, servers (the
    // meshServers entries, online first), online, throughput, active, written }.
    readonly property var meshModels: {
        var rows = [], byName = {}
        for (var i = 0; i < meshServers.length; i++) {
            var entry = meshServers[i], s = entry.server
            var name = s.model && s.model !== "No model loaded" ? s.model : ""
            var key = name === "" ? "\u0000" + entry.key : name.toLowerCase()
            var row = byName[key]
            if (!row) { row = byName[key] = { model: name, servers: [], online: 0, throughput: 0, active: 0, written: null }; rows.push(row) }
            row.servers.push(entry)
            if (s.status === "online") row.online++
            row.throughput += s.generationTPS || 0
            row.active += s.activeRequests || 0
            if (s.tokensGenerated !== undefined && s.tokensGenerated !== null) row.written = (row.written || 0) + s.tokensGenerated
        }
        for (var j = 0; j < rows.length; j++) rows[j].servers.sort(function (a, b) { return (b.server.status === "online") - (a.server.status === "online") })
        // Serving models first, the busiest on top; then the rest as they came.
        return rows.map(function (r, index) { return { row: r, index: index } }).sort(function (a, b) {
            var x = a.row.online > 0 && a.row.model !== "", y = b.row.online > 0 && b.row.model !== ""
            if (x !== y) return x ? -1 : 1
            if (a.row.throughput !== b.row.throughput) return b.row.throughput - a.row.throughput
            return a.index - b.index
        }).map(function (e) { return e.row })
    }
    // A server on another machine's loopback is reached at that machine's address.
    function reachable(host, machineAddress) {
        var h = String(host || "")
        if (h !== "" && h !== "localhost" && h !== "::1" && h !== "[::1]" && h.indexOf("127.") !== 0 && h !== "0.0.0.0") return h
        var address = String(machineAddress || "")
        if (address.charAt(0) === "[") return address.slice(1, address.indexOf("]"))
        return address.split(":").length === 2 ? address.split(":")[0] : address
    }
    // The combined speed over the last five minutes, { t, v }, sampled here at every report: the widget's chart
    // line for the whole mesh, and what the gauge's needle reads against (the status history covers this
    // computer only). Only kept while connected machines answer.
    property var meshSamples: []
    function sampleMesh() {
        if (!readsMachines) return
        var now = Date.now() / 1000
        meshSamples = meshSamples.filter(function (p) { return now - p.t < 300 && p.t <= now })
            .concat(meshMachines.length > 0 ? [{ t: now, v: meshThroughput }] : [])
    }
    onSnapshotChanged: sampleMesh()
    onMachinesChanged: sampleMesh()
    readonly property real meshLevel: {
        var peak = 0
        for (var i = 0; i < meshSamples.length; i++) peak = Math.max(peak, meshSamples[i].v)
        for (var j = 0; j < history.length; j++) {
            var total = 0
            for (var id in history[j].throughput) total += history[j].throughput[id]
            peak = Math.max(peak, total)
        }
        return peak > 0 ? Math.min(1, meshThroughput / peak) : 0
    }

    function refreshUsage() { get("/usage?machine=" + encodeURIComponent(machineScope), function (answer) { backend.usage = answer }) }

    function refreshEngines() {
        get("/engines", function (answer) { backend.engines = answer.engines || []; backend.kinds = answer.kinds || [] })
    }

    // Adds an engine, or changes the one with `engine.id`. `done(error)` gets "" when it worked.
    function saveEngine(engine, done) { change("POST", "/engines", JSON.stringify(engine), done) }
    function deleteEngine(id, done) { change("DELETE", "/engines?id=" + id, "", done) }

    function change(method, path, body, done) {
        send(method, path, body, function (error) {
            if (error === "") { refreshEngines(); refresh() }
            if (done) done(error)
        })
    }

    // The speed now against the fastest in the last five minutes, 0 to 1, for the gauge's needle.
    readonly property real level: {
        var peak = 0
        for (var i = 0; i < history.length; i++) {
            var total = 0
            for (var id in history[i].throughput) total += history[i].throughput[id]
            peak = Math.max(peak, total)
        }
        return peak > 0 ? Math.min(1, totalThroughput / peak) : 0
    }

    function sum(field) {
        var total = 0
        for (var i = 0; i < servers.length; i++) total += servers[i][field] || 0
        return total
    }

    function slots() {
        var busy = 0, total = 0
        for (var i = 0; i < online.length; i++) {
            var s = online[i]
            if (s.slots === undefined || s.slots === null) continue
            busy += Math.min(s.slots, s.activeRequests || 0)
            total += s.slots
        }
        return { busy: busy, total: total }
    }

    // Seconds since 1970 from the report's ISO 8601 times, so the pages do arithmetic on plain numbers.
    function seconds(iso) { return iso === undefined || iso === null ? undefined : Date.parse(iso) / 1000 }

    function normalized(report) {
        var servers = report.servers || []
        for (var i = 0; i < servers.length; i++) {
            servers[i].startedAt = seconds(servers[i].startedAt)
            var requests = servers[i].requests || []
            for (var r = 0; r < requests.length; r++) requests[r].time = seconds(requests[r].time)
        }
        var history = report.history || []
        for (var j = 0; j < history.length; j++) history[j].time = seconds(history[j].time)
        return report
    }

    function refresh() {
        // With the feed the status report comes when it changes; asking again answers at once.
        if (feeding) { revision = -1; ask(); return }
        var request = new XMLHttpRequest()
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE) return
            if (request.status === 200 || (request.status === 0 && request.responseText.length > 0)) {
                try {
                    backend.snapshot = normalized(JSON.parse(request.responseText))
                    backend.connected = true
                    backend.error = ""
                    return
                } catch (e) { backend.error = "The Tokenmeter service sent something unreadable." }
            } else {
                backend.error = "The Tokenmeter service isn't running."
            }
            backend.connected = false
        }
        request.open("GET", backend.url)
        request.send()
    }

    // MARK: The feed
    //
    // One request for everything that is read again and again (`GET /feed`): it names what to read and the hash of
    // each answer it already has, the service holds it until something changed, and answers with only that. Before,
    // each was read whole on a timer of its own: twenty requests every ten seconds on the Monitor page. A service
    // from before the feed answers 404, and the timers below take over as they did.

    // False for sample data, and once the service turns out not to have the feed.
    property bool feeding: mock === ""
    // What is read: by a name of the reader's choosing, { path, hash, done }. `done` gets the parsed answer.
    property var feedSlots: ({})
    // The revision the service last gave: it holds the next request until it has a newer one.
    property int revision: -1
    property var feedRequest: null
    property real feedAsked: 0
    // The newest history sample this has, in seconds, so the service sends only what came after.
    property real historyUntil: 0

    // Reads `path` through the feed under `name`, from now until `unwatch(name)`. Naming it again with another
    // path reads that instead.
    function watch(name, path, done) {
        var slot = feedSlots[name]
        if (slot && slot.path === path) { slot.done = done; return }
        feedSlots[name] = { path: path, hash: "", done: done }
        if (feeding && running) ask()
    }
    function unwatch(name) {
        if (feedSlots[name] === undefined) return
        delete feedSlots[name]
    }

    // The status report as the feed gives it: the history is only what is new, added to what is already here.
    function takeStatus(report) {
        var fresh = normalized(report).history || []
        var kept = snapshot && snapshot.history ? snapshot.history : []
        if (fresh.length > 0) {
            var from = fresh[fresh.length - 1].time - 300
            kept = kept.filter(function (sample) { return sample.time >= from && sample.time < fresh[0].time }).concat(fresh)
            historyUntil = fresh[fresh.length - 1].time
        }
        report.history = kept
        snapshot = report
        connected = true
        error = ""
    }

    function statusPath() { return "/status?history=1" + (historyUntil > 0 ? "&since=" + (historyUntil + 0.999) : "") }

    function ask() {
        if (!feeding || !running) return
        if (feedRequest) { var old = feedRequest; feedRequest = null; old.abort() }
        feedSlots["status"] = { path: statusPath(), hash: "", done: takeStatus }
        var names = Object.keys(feedSlots), query = "r=" + revision + "&wait=10" + (watching ? "" : "&watch=0")
        for (var i = 0; i < names.length; i++) {
            query += "&p=" + encodeURIComponent(feedSlots[names[i]].path) + "&h=" + feedSlots[names[i]].hash
        }
        var request = new XMLHttpRequest()
        feedRequest = request
        feedAsked = Date.now()
        request.onreadystatechange = function () {
            if (request.readyState !== XMLHttpRequest.DONE || backend.feedRequest !== request) return
            backend.feedRequest = null
            if (request.status === 404 || request.status === 405) {
                // A service from before the feed: the timers read everything, as they did.
                backend.feeding = false
                return
            }
            if (request.status === 200) {
                try {
                    var answer = JSON.parse(request.responseText)
                    backend.revision = answer.revision
                    for (var n = 0; n < answer.answers.length; n++) {
                        var slot = backend.feedSlots[names[answer.answers[n].index]]
                        if (!slot) continue
                        slot.hash = answer.answers[n].hash
                        slot.done(answer.answers[n].body)
                    }
                } catch (e) { backend.error = "The Tokenmeter service sent something unreadable." }
            } else if (request.status !== 204) {
                backend.connected = false
                backend.error = "The Tokenmeter service isn't running."
                backend.revision = -1
                backend.historyUntil = 0
                for (var name in backend.feedSlots) backend.feedSlots[name].hash = ""
                feedPause.interval = 2000
                feedPause.restart()
                return
            }
            // Asked again at once, but never more than a few times a second whatever the service answers.
            feedPause.interval = Math.max(1, 300 - (Date.now() - backend.feedAsked))
            feedPause.restart()
        }
        request.open("GET", base + "/feed?" + query)
        request.send()
    }

    property Timer feedPause: Timer { repeat: false; onTriggered: backend.ask() }
    onRunningChanged: {
        if (!feeding) return
        if (running) { ask(); return }
        feedPause.stop()
        if (feedRequest) { var old = feedRequest; feedRequest = null; old.abort() }
    }
    onWatchingChanged: if (feeding && running) ask()
    onFeedingChanged: if (feeding && running) ask()
    Component.onCompleted: {
        if (detailed) {
            feedSlots["agents"] = { path: "/agents", hash: "", done: function (answer) { backend.agents = answer } }
            feedSlots["live"] = { path: "/agents/live", hash: "", done: function (answer) { backend.live = answer } }
            feedSlots["details"] = { path: "/monitor", hash: "", done: function (answer) { backend.details = answer } }
            feedSlots["machines"] = { path: "/machines", hash: "", done: function (answer) { backend.machines = answer.machines || [] } }
            feedSlots["mesh"] = { path: "/mesh", hash: "", done: function (answer) { backend.mesh = answer } }
            feedSlots["servers"] = { path: "/servers", hash: "", done: function (answer) { backend.serverList = answer.servers || [] } }
            feedSlots["insights"] = { path: "/insights", hash: "", done: function (answer) { backend.insights = answer } }
        }
        if (feeding && running) ask()
    }

    // Usage and engines change slowly; a look every half minute keeps the pages current.
    property Timer slowTimer: Timer {
        interval: 30000
        running: backend.running && backend.detailed
        repeat: true
        triggeredOnStart: true
        onTriggered: { backend.refreshUsage(); backend.refreshEngines() }
    }

    // A request an agent is waiting on should show soon after it starts, and a finished one in its table. (Read by
    // the feed where the service has it.)
    property Timer agentTimer: Timer {
        interval: 5000
        running: backend.running && backend.detailed && !backend.feeding
        repeat: true
        triggeredOnStart: true
        onTriggered: { backend.refreshAgents(); backend.refreshLive(); backend.refreshDetails(); backend.refreshMachines(); backend.refreshServers(); backend.refreshInsights() }
    }

    property Timer timer: Timer {
        interval: backend.interval
        running: backend.running && !backend.feeding
        repeat: true
        triggeredOnStart: true
        onTriggered: backend.refresh()
    }
}
