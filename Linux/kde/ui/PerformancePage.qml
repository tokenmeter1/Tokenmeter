import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Usage.js" as Usage
import "Look"

// How fast the servers answer, worked out by the service from every finished request it has seen and from how
// long each server was busy (`GET /performance`). Speeds are the middle request ("typical") and a slow one,
// rather than averages a single long request can skew. The same figures as the Mac app's Performance page.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    // The range picked last, here or on another history page that offers it (Backend.ranges).
    readonly property string range: backend ? backend.rangeFor("performance", ["all", "thisMonth", "last30Days", "last7Days", "last3Days", "today"], "last30Days") : "last30Days"
    // One server's requests (its key, as the service lists it in `serverChoices`), or "" for every server's.
    property string server: ""
    // The service's answer; null until it comes.
    property var report: null

    function load() {
        backend.get("/performance?range=" + range + "&machine=" + encodeURIComponent(backend.machineScope)
                    + "&server=" + encodeURIComponent(server), function (answer) { page.report = answer })
    }
    Connections { target: backend; function onMachineScopeChanged() { page.load() } }
    onActiveChanged: if (active) load()
    onRangeChanged: load()
    onServerChanged: load()
    Component.onCompleted: load()
    // The command palette's Watch Live.
    function watchLive() { liveCard.watch(true) }
    Timer { interval: page.reading ? 2000 : 15000; running: page.active; repeat: true; onTriggered: page.load() }
    // Just after the service started, or while it moves an earlier version's history into its database.
    readonly property bool reading: report !== null && report.reading === true

    readonly property var all: report ? report.all : ({})
    readonly property bool empty: report !== null && report.logged === 0
    readonly property bool quiet: report !== null && report.logged > 0 && report.rows === 0
    function speed(value, digits) { return Format.has(value) ? value.toFixed(digits === undefined ? 1 : digits) : "—" }
    function percent(value) { return Format.has(value) ? Math.round(value * 100) + "%" : "—" }
    function tokens(value) { return Format.has(value) ? Format.compactTokens(Math.floor(value)) : "—" }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            spacing: 2
            Layout.fillWidth: true
            Label { text: "Performance"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: "How fast your models answer, from every request Tokenmeter has seen finish. Kept on this computer for "
                      + (page.report ? page.report.keepDays : 90) + " days, and only sent to another machine if you share your usage history in Settings."
                      + (backend.sharers.length > 0 ? " Machines that share theirs are counted in here too." : "")
            }
        }

        // Each answer streaming through an Engine Proxy now, piece by piece; switched on here, never saved.
        LiveWaterfallCard {
            objectName: "figure:performance.live"
            id: liveCard
            Layout.fillWidth: true
            backend: page.backend
            active: page.active
        }

        Card {
            Layout.fillWidth: true
            visible: page.reading
            Column {
                width: parent.width; spacing: 6; topPadding: 18; bottomPadding: 18
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: "Reading History"; font.pixelSize: Look.px(18); font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "The service is reading the requests it has saved. The figures fill in within a few seconds; after an update that moves the history into its new store, it can take a little longer, once."
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: (page.empty && !page.reading) || page.report === null
            Column {
                width: parent.width; spacing: 6; topPadding: 26; bottomPadding: 26
                visible: page.report === null
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: "Waiting for the Service"; font.pixelSize: Look.px(18); font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "The Tokenmeter service hasn't answered yet."
                }
            }
            EmptyState {
                width: parent.width
                visible: page.report !== null
                backend: page.backend; name: "performance"
                fallbackTitle: "No Requests Yet"
                fallbackText: "Send a model a request from any client. Each one that finishes while the Tokenmeter service runs is timed here from now on."
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: page.report !== null && (!page.empty || backend.sharers.length > 0)
            spacing: 0
            Repeater {
                model: Usage.ranges
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.range === modelData.id
                    onClicked: backend.setRange("performance", modelData.id)
                    flat: !checked
                }
            }
            Item { Layout.fillWidth: true }
            Label { text: Format.grouped(page.all.requests || 0) + " requests"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); rightPadding: 10 }
            // A picture of the speed over this range, to post.
            ShareButton { text: "Share Speed"; visible: !page.empty; onClicked: backend.share("speed", { range: page.range }) }
            Item { implicitWidth: 8 }
            ComboBox {
                id: serverPicker
                // Every server's requests together, or one server's, like the Usage page's choice of machine.
                readonly property var choices: [{ id: "", name: "All Servers" }].concat(page.report ? page.report.serverChoices || [] : [])
                visible: choices.length > 1
                model: choices
                textRole: "name"
                implicitWidth: 240
                currentIndex: Math.max(0, choices.findIndex(function (choice) { return choice.id === (page.report ? page.report.server || "" : page.server) }))
                onActivated: function (index) { page.server = choices[index].id }
                ToolTip.visible: hovered && !popup.visible
                ToolTip.delay: 600
                ToolTip.text: "All Servers puts every server's requests together; pick one to see only how fast it answers."
            }
            MachinePicker { backend: page.backend }
        }

        Card {
            Layout.fillWidth: true
            visible: page.quiet
            Label {
                width: parent.width; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; opacity: Look.dim(0.7)
                property var entry: Usage.ranges.find(function (r) { return r.id === page.range })
                text: "Nothing finished " + (entry ? entry.phrase : "") + ". Pick a longer range."
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.report !== null && page.report.rows > 0
            columns: Math.max(1, Math.floor((page.columnWidth + 14) / 194))
            columnSpacing: 14; rowSpacing: 14
            Repeater {
                model: !page.report ? [] : [
                    { label: "First Token", value: Format.duration(page.all.typicalFirstToken),
                      detail: Format.has(page.all.slowFirstToken) ? "slow ones wait " + Format.duration(page.all.slowFirstToken) : "typical wait",
                      tip: "How long a request waits for its first token: the middle request, and one in twenty waits longer than the slow figure." },
                    { label: "Writing Speed", value: Format.has(page.all.typicalWrite) ? page.all.typicalWrite.toFixed(1) + " tok/s" : "—",
                      detail: Format.has(page.all.slowWrite) ? "slow ones " + page.all.slowWrite.toFixed(1) + " tok/s" : "typical request",
                      tip: "Tokens written per second: the middle request, and one in twenty is slower than the slow figure." },
                    { label: "Reading Speed", value: Format.has(page.all.typicalRead) ? page.all.typicalRead.toFixed(0) + " tok/s" : "—",
                      detail: "prompt tokens per second", tip: "How fast prompts are read, leaving out tokens the cache already held." },
                    { label: "Prompt and Reply", value: Format.has(page.all.averagePrompt) ? page.tokens(page.all.averagePrompt) + " → " + page.tokens(page.all.averageReply || 0) : "—",
                      detail: Format.has(page.all.promptPerReply) ? page.all.promptPerReply.toFixed(0) + " read per token written" : "average request",
                      tip: "The average prompt and reply in tokens, and how many tokens are read for each one written." },
                    { label: "Cache Saved", value: Format.duration(page.report.cacheSavedSeconds),
                      detail: Format.compactTokens(page.all.cached || 0) + " tokens not read again",
                      tip: "The time reading the cached prompt tokens would have taken at each model's reading speed." }
                ].concat(Format.has(page.report.tokensPerWattHour) ? [
                    { label: "Energy", value: page.tokens(page.report.tokensPerWattHour) + " tok/Wh",
                      detail: page.report.wattHours.toFixed(1) + " Wh while writing",
                      tip: "Tokens written for each watt-hour the processor and graphics cards drew while a server was busy. The display, memory and drives are not counted." }
                ] : [])
                Card {
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    padding: 16
                    objectName: "figure:" + ({ "First Token": "performance.firstToken", "Writing Speed": "performance.writeSpeed", "Reading Speed": "performance.readSpeed", "Prompt and Reply": "performance.promptReply", "Cache Saved": "performance.cacheSaved", "Energy": "performance.energy" })[modelData.label]
                    Column {
                        width: parent.width; spacing: 4
                        Label { text: modelData.label; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Label { text: modelData.value; font.pixelSize: Look.px(22); font.weight: Font.DemiBold; width: parent.width; elide: Text.ElideRight }
                        Label { text: modelData.detail; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; elide: Text.ElideRight }
                    }
                    HoverHandler { id: tileHover }
                    ToolTip.visible: tileHover.hovered
                    ToolTip.text: modelData.tip
                    ToolTip.delay: 600
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.report !== null && page.report.rows > 0
            columns: page.columnWidth > 700 ? 2 : 1
            columnSpacing: 14; rowSpacing: 14
            Card {
                objectName: "figure:performance.speedOverTime"
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 12
                    Label { text: "Writing Speed by Day (tok/s)"; font.bold: true }
                    LineChart {
                        about: "Writing speed by day, in tokens a second"
                        width: parent.width; height: 210
                        days: true; placeholder: "No timed requests yet"
                        // A line per model, in the order the service lists them.
                        series: {
                            var points = page.report ? page.report.trend : [], names = [], lines = {}
                            for (var i = 0; i < points.length; i++) {
                                var point = points[i]
                                if (!(point.model in lines)) { lines[point.model] = []; names.push(point.model) }
                                lines[point.model].push({ t: Usage.dateOf(point.day).getTime() / 1000, v: point.speed })
                            }
                            return names.map(function (name, index) {
                                return { name: name, color: Format.series(palette.window)[index % 8], points: lines[name] }
                            })
                        }
                    }
                    Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: "The typical request of each day, for the five most used models." }
                }
            }
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 12
                    Label { text: "Writing Speed by Prompt Length (tok/s)"; font.bold: true }
                    BarChart {
                        about: "Writing speed by prompt length, in tokens a second"
                        id: lengths
                        width: parent.width; height: 210
                        plain: true; unit: " tok/s"; barWidth: 64
                        readonly property var timed: (page.report ? page.report.buckets : []).filter(function (b) { return Format.has(b.typicalWrite) })
                        bars: timed.map(function (b) {
                            return { label: b.label + (Format.has(b.typicalFirstToken) ? ", first token " + Format.duration(b.typicalFirstToken) : ""), value: b.typicalWrite, tick: b.label }
                        })
                        Label { anchors.centerIn: parent; text: "No timed requests yet"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); visible: lengths.timed.length === 0 }
                    }
                    Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: "The typical request in each range of prompt tokens. Speed falls as the context fills; hover a bar for its wait for the first token." }
                }
            }
        }

        Card {
            objectName: "figure:performance.models"
            Layout.fillWidth: true
            visible: page.report !== null && page.report.rows > 0
            Column {
                width: parent.width; spacing: 12
                Label { text: "Models Compared"; font.bold: true }
                Table {
                    width: parent.width
                    columns: [
                        { title: "Model", weight: 3.2 }, { title: "Requests", right: true }, { title: "Write tok/s", right: true, bold: true },
                        { title: "Slow", weight: 0.8, right: true }, { title: "Read tok/s", right: true }, { title: "First Token", right: true },
                        { title: "Slow", weight: 0.8, right: true }, { title: "Cache", weight: 0.8, right: true },
                        { title: "Prompt → Reply", weight: 1.5, right: true }, { title: "Tok/Wh", weight: 0.9, right: true }
                    ]
                    rows: (page.report ? page.report.models : []).map(function (m) {
                        return [m.name, Format.grouped(m.requests), page.speed(m.typicalWrite), page.speed(m.slowWrite), page.speed(m.typicalRead, 0),
                                Format.duration(m.typicalFirstToken), Format.duration(m.slowFirstToken), page.percent(m.cacheRate),
                                Format.has(m.averagePrompt) ? page.tokens(m.averagePrompt) + " → " + page.tokens(m.averageReply || 0) : "—",
                                page.tokens(m.tokensPerWattHour)]
                    })
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Write and read speeds and first token are the middle request; Slow is the one request in twenty at the bad end. Prompt → Reply is the average tokens read and written per request."
                }
            }
        }

        Card {
            objectName: "figure:performance.clients"
            Layout.fillWidth: true
            readonly property var clients: page.report ? page.report.clients : []
            visible: page.report !== null && page.report.rows > 0 && (clients.length > 1 || (clients.length === 1 && clients[0].name !== "Unidentified"))
            Column {
                width: parent.width; spacing: 12
                Label { text: "By Client"; font.bold: true }
                Table {
                    width: parent.width
                    columns: [
                        { title: "Client", weight: 3 }, { title: "Requests", right: true }, { title: "Avg. Prompt", right: true },
                        { title: "Avg. Reply", right: true }, { title: "Read per Written", weight: 1.3, right: true },
                        { title: "Cache", right: true }, { title: "Write tok/s", right: true }
                    ]
                    rows: (page.report ? page.report.clients : []).map(function (c) {
                        return [c.name, Format.grouped(c.requests), page.tokens(c.averagePrompt), page.tokens(c.averageReply),
                                Format.has(c.promptPerReply) ? c.promptPerReply.toFixed(0) + " : 1" : "—", page.percent(c.cacheRate), page.speed(c.typicalWrite)]
                    })
                }
            }
        }

        // How requests ended (since 0.9.7): on their own, cut off at the length limit, aborted or failed, over the
        // range, by day, by model and by who asked. From the finish reason saved with each request.
        Card {
            id: reliabilityCard
            objectName: "figure:performance.reliability"
            name: "Reliability"
            Layout.fillWidth: true
            readonly property var ended: page.report && page.report.reliability ? page.report.reliability : null
            readonly property var tones: Format.tones(palette.window)
            visible: page.report !== null && page.report.rows > 0 && ended !== null
            function share(value) { return !Format.has(value) ? "—" : value <= 0 ? "0%" : value < 0.0995 ? (value * 100).toFixed(1) + "%" : Math.round(value * 100) + "%" }
            function rows(list) {
                return list.map(function (e) {
                    return [e.name, Format.grouped(e.known), Format.grouped(e.finished),
                            e.cut > 0 ? { text: Format.grouped(e.cut), color: reliabilityCard.tones.amber } : "0",
                            e.aborted > 0 ? { text: Format.grouped(e.aborted), color: reliabilityCard.tones.amber } : "0",
                            e.failed > 0 ? { text: Format.grouped(e.failed), color: reliabilityCard.tones.red } : "0",
                            reliabilityCard.share(e.share)]
                })
            }
            readonly property var columnsFor: function (first) {
                return [{ title: first, weight: 3 }, { title: "Known", right: true }, { title: "Finished", right: true }, { title: "Cut Off", right: true },
                        { title: "Aborted", right: true }, { title: "Failed", right: true }, { title: "Not Finished", weight: 1.2, right: true, bold: true }]
            }
            Column {
                width: parent.width; spacing: 12
                Label { text: "Reliability"; font.bold: true }
                Label { width: parent.width; wrapMode: Text.Wrap; text: reliabilityCard.ended ? reliabilityCard.ended.said : "" }
                // The whole range as one bar: finished, cut off, aborted, failed.
                StackedBar {
                    width: parent.width
                    visible: reliabilityCard.ended !== null && reliabilityCard.ended.all.known > 0
                    parts: reliabilityCard.ended ? [{ value: reliabilityCard.ended.all.finished, color: reliabilityCard.tones.green },
                                                    { value: reliabilityCard.ended.all.cut, color: reliabilityCard.tones.amber },
                                                    { value: reliabilityCard.ended.all.aborted, color: reliabilityCard.tones.slate },
                                                    { value: reliabilityCard.ended.all.failed, color: reliabilityCard.tones.red }] : []
                }
                Flow {
                    width: parent.width; spacing: 16
                    visible: reliabilityCard.ended !== null && reliabilityCard.ended.all.known > 0
                    Repeater {
                        model: reliabilityCard.ended ? [{ name: "Finished", value: reliabilityCard.ended.all.finished, color: reliabilityCard.tones.green },
                                                        { name: "Cut off at the length limit", value: reliabilityCard.ended.all.cut, color: reliabilityCard.tones.amber },
                                                        { name: "Aborted", value: reliabilityCard.ended.all.aborted, color: reliabilityCard.tones.slate },
                                                        { name: "Failed", value: reliabilityCard.ended.all.failed, color: reliabilityCard.tones.red }] : []
                        Row {
                            spacing: 6
                            Rectangle { width: 8; height: 8; radius: 4; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                            Label { text: modelData.name + " " + Format.grouped(modelData.value); font.pixelSize: Look.px(11); opacity: Look.dim(0.75) }
                        }
                    }
                }
                Label {
                    text: "Not Finished by Day (%)"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    visible: dayBars.visible
                }
                BarChart {
                    id: dayBars
                    about: "Share of answers that didn't finish on their own, by day, in percent"
                    width: parent.width; implicitHeight: 130
                    visible: reliabilityCard.ended !== null && reliabilityCard.ended.days.length > 1
                    plain: true; unit: "%"
                    tint: reliabilityCard.tones.amber
                    bars: (reliabilityCard.ended ? reliabilityCard.ended.days : []).map(function (d, index, all) {
                        var every = Math.max(1, Math.ceil(all.length / 8))
                        return { label: d.name + " · " + d.known + " known", value: (d.share || 0) * 100, tick: index % every === 0 ? d.name.slice(5) : "" }
                    })
                }
                Table {
                    width: parent.width
                    visible: rows.length > 0
                    columns: reliabilityCard.columnsFor("Model")
                    rows: reliabilityCard.rows(reliabilityCard.ended ? reliabilityCard.ended.models : [])
                }
                Table {
                    width: parent.width
                    visible: rows.length > 1 || (rows.length === 1 && rows[0][0] !== "Unidentified")
                    columns: reliabilityCard.columnsFor("Client")
                    rows: reliabilityCard.rows(reliabilityCard.ended ? reliabilityCard.ended.clients : [])
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "From the finish reason saved with each request, where the engine, the Engine Proxy or a coding agent gave one. Cut off means the answer reached its length limit and may be incomplete; aborted, that the client went away or cancelled; failed, an error or a timeout. Requests that don't say how they ended are left out of the shares."
                }
            }
        }

        Card {
            objectName: "figure:performance.servers"
            Layout.fillWidth: true
            visible: page.report !== null && page.report.servers.length > 0
            Column {
                width: parent.width; spacing: 12
                Label { text: "Server Activity"; font.bold: true }
                Table {
                    width: parent.width
                    columns: [
                        { title: "Server", weight: 4 }, { title: "Online", right: true }, { title: "Busy", right: true },
                        { title: "Busy Share", right: true }, { title: "Energy", right: true }, { title: "Tok/Wh", right: true }
                    ]
                    rows: (page.report ? page.report.servers : []).map(function (s) {
                        return [s.name, Format.duration(s.up), Format.duration(s.busy),
                                !Format.has(s.busyShare) ? "—" : s.busyShare > 0 && s.busyShare < 0.01 ? "<1%" : Math.round(s.busyShare * 100) + "%",
                                s.wattHours > 0.01 ? s.wattHours.toFixed(1) + " Wh" : "—", page.tokens(s.tokensPerWattHour)]
                    })
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Counted while the Tokenmeter service runs. Busy is the time a server had a request in hand; Energy is what the processor and graphics cards drew in that time, where the machine says."
                }
            }
        }

        HistoryCards {
            Layout.fillWidth: true
            visible: page.report !== null && page.report.rows > 0
            backend: page.backend
            active: page.active
            server: page.server
        }

        // How the answers through an Engine Proxy streamed: the wait to start, stalls, cancelled and failed.
        Card {
            Layout.fillWidth: true
            visible: !!(page.report && page.report.streams)
            Column {
                width: parent.width; spacing: 6
                Label { text: "How Answers Streamed"; font.bold: true }
                Label {
                    width: parent.width; wrapMode: Text.Wrap
                    text: page.report && page.report.streams ? page.report.streams.sentence : ""
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "From the Engine Proxy's heartbeat of each streamed answer. A stall is a quiet stretch over 2 s and ten times the stream's usual beat. A piece is not a token, and passing it on is not proof the client got it. Cancelled and failed requests stay out of the speeds above."
                }
            }
        }

        Card {
            objectName: "figure:performance.grades"
            id: evidenceCard
            Layout.fillWidth: true
            readonly property var coverage: page.report && page.report.coverage ? page.report.coverage : null
            readonly property int total: coverage ? coverage.measured + coverage.timed + coverage.averaged + coverage.inferred + coverage.unknown : 0
            visible: total > 0
            Column {
                width: parent.width; spacing: 10
                Label { text: "How These Timings Were Measured"; font.bold: true }
                Row {
                    spacing: 26
                    Repeater {
                        model: [
                            { key: "measured", label: "Measured", tip: "The engine reported it for this request." },
                            { key: "timed", label: "Timed", tip: "Clocked from outside the engine, by Tokenmeter's Engine Proxy or a coding agent." },
                            { key: "averaged", label: "Averaged", tip: "The engine's totals between two readings, shared over the requests that finished in between." },
                            { key: "inferred", label: "Inferred", tip: "Worked out from other figures." },
                            { key: "unknown", label: "Unknown", tip: "Nothing reports it for this request." }
                        ]
                        Column {
                            readonly property int count: evidenceCard.coverage ? evidenceCard.coverage[modelData.key] : 0
                            visible: count > 0
                            spacing: 2
                            Row {
                                spacing: 5
                                ConfidenceDot {
                                    figure: ({ grade: modelData.key, availability: { state: "reported" }, source: "", method: modelData.tip })
                                    name: modelData.label; size: 7; anchors.verticalCenter: parent.verticalCenter
                                }
                                Label { text: modelData.label; font.pixelSize: Look.px(11); color: Format.grades(palette.window)[modelData.key].word }
                            }
                            Label { text: Format.grouped(count); font.pixelSize: Look.px(18); font.bold: true }
                            Label { text: Math.round(count / Math.max(1, evidenceCard.total) * 100) + "%"; font.pixelSize: Look.px(10); opacity: Look.dim(0.6) }
                            ToolTip.text: modelData.tip
                            ToolTip.visible: tipHover.hovered
                            HoverHandler { id: tipHover }
                        }
                    }
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Measured: the engine reported the request's own times. Timed: Tokenmeter's Engine Proxy or a coding agent clocked it. Averaged: the engine reports totals, so requests that finished between two readings share them. Inferred: worked out from the prompt time."
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11)
                    visible: page.report !== null && !!page.report.proxyHint
                    text: page.report && page.report.proxyHint ? page.report.proxyHint : ""
                }
            }
        }
    }
}
