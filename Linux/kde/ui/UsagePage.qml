import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Usage.js" as Usage
import "Look"

// Tokens over time: every server's use, or one saved engine's when `engine` is set.
Flickable {
    id: page
    property Backend backend
    // A saved engine from `backend.engines`, or null for all use.
    property var engine: null
    // The range picked last, here or on another history page that offers it (Backend.ranges).
    readonly property string range: backend ? backend.rangeFor("usage", ["all", "thisMonth", "last30Days", "last7Days", "last3Days", "today"], "all") : "all"
    // Whether this page is the one showing; cloud prices are only asked for then.
    property bool active: true

    // What this range's tokens would cost in the cloud (`GET /costs`); null until the service answers.
    property var costs: null
    function loadCosts() {
        if (!active) return
        backend.get("/costs?range=" + range + "&machine=" + encodeURIComponent(backend.machineScope)
                    + (engine ? "&server=" + encodeURIComponent(engine.usageKey) : ""), function (answer) { page.costs = answer })
    }
    Connections { target: backend; function onMachineScopeChanged() { Qt.callLater(page.loadCosts) } }
    function priceAs(id) { backend.send("POST", "/costs", { model: id }, function () { page.loadCosts() }) }
    // Several of these change together when the page opens; one question covers them.
    onRangeChanged: Qt.callLater(loadCosts)
    onEngineChanged: Qt.callLater(loadCosts)
    onActiveChanged: { Qt.callLater(loadCosts); Qt.callLater(loadReading) }
    Component.onCompleted: { Qt.callLater(loadCosts); Qt.callLater(loadReading); Qt.callLater(loadBattery) }
    // The cost ledger (`GET /spend`): what each key or model spent (reported) and would cost (calculated) in the
    // last 24 hours, on this machine. Not for one engine's page.
    property var spend: null
    property string spendBy: "key"
    function loadSpend() {
        if (!active || engine) return
        backend.get("/spend?hours=24&by=" + spendBy, function (answer) { if (answer) page.spend = answer })
    }
    onSpendByChanged: loadSpend()
    function nameKey(key, name) { backend.send("POST", "/spend", { action: "name", key: key, name: name }, function () { page.loadSpend() }) }
    property string spendProblem: ""
    function changeSpend(change) {
        backend.send("POST", "/spend", change, function (error, answer) {
            page.spendProblem = error || ""
            page.loadSpend()
        })
    }
    Timer { interval: 60000; running: page.active && !page.engine; repeat: true; triggeredOnStart: true; onTriggered: page.loadSpend() }

    // This machine's stretches on battery (`GET /battery`), for the On Battery card; none on a machine without one.
    property var battery: null
    function loadBattery() { backend.get("/battery", function (answer) { page.battery = answer }) }
    // Prices arrive a moment after they are first asked for, and use grows meanwhile.
    Timer { interval: page.costs && page.costs.loading ? 2000 : 30000; running: page.active; repeat: true; onTriggered: page.loadCosts() }

    Dialog {
        id: picker
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: 520; height: 520
        modal: true
        title: "Price Use As"
        standardButtons: Dialog.Close
        property var found: []
        property int count: 0
        function search() {
            backend.get("/costs/models?q=" + encodeURIComponent(query.text), function (answer) { picker.found = answer.models || []; picker.count = answer.count || 0 })
        }
        onOpened: { query.text = ""; search(); query.forceActiveFocus() }
        ColumnLayout {
            anchors.fill: parent
            spacing: 8
            TextField { id: query; Layout.fillWidth: true; placeholderText: "Search " + picker.count + " models"; onTextEdited: picker.search() }
            ListView {
                Layout.fillWidth: true; Layout.fillHeight: true
                clip: true
                model: picker.found
                ScrollBar.vertical: ScrollBar {}
                delegate: ItemDelegate {
                    width: ListView.view.width
                    highlighted: page.costs !== null && page.costs.model.id === modelData.id
                    onClicked: { page.priceAs(modelData.id); picker.close() }
                    contentItem: RowLayout {
                        spacing: 10
                        Column {
                            Layout.fillWidth: true
                            Label { text: modelData.name; elide: Text.ElideRight; width: parent.width }
                            Label { text: modelData.id; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); elide: Text.ElideRight; width: parent.width }
                        }
                        Label { text: Format.perMillion(modelData.input) + " in · " + Format.perMillion(modelData.output) + " out"; font.pixelSize: Look.px(11); font.family: "monospace"; opacity: Look.dim(0.7) }
                    }
                }
            }
            Label {
                font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: page.costs && page.costs.live ? "Prices per million tokens, from OpenRouter." : "Only built-in prices until OpenRouter can be reached."
            }
        }
    }

    readonly property var history: engine ? (backend.usage.servers[engine.usageKey] || {}) : (backend.usage.days || {})
    readonly property var shown: Usage.within(history, range)
    readonly property var all: Usage.sum(shown)
    readonly property bool empty: Usage.sum(history).requests === 0

    // The shown tokens against written works ("That's Like Reading"), in the service's words; see `GET /reading`.
    property var reading: null
    readonly property string readingKey: (all.prompt || 0) + "/" + (all.output || 0)
    function loadReading() {
        if (!active || !(all.requests > 0)) return
        var asked = readingKey
        backend.get("/reading?prompt=" + (all.prompt || 0) + "&output=" + (all.output || 0), function (answer) {
            if (page.readingKey === asked || backend.mock) page.reading = answer
        })
    }
    onReadingKeyChanged: Qt.callLater(loadReading)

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
            Label { text: engine ? engine.name : "Usage"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: engine ? engine.server + ":" + engine.port + ". Every token this server read and wrote, counted on this computer."
                             : backend.sharers.length === 0 ? "Every token your local models read and wrote. Counted on this computer, and kept here unless you share it with another machine in Settings."
                             : backend.machineScope === "all" ? "Every token local models read and wrote, on this computer and the machines that share their usage history."
                             : backend.machineScope === "here" ? "Every token your local models read and wrote, counted on this computer."
                             : "Every token local models read and wrote on " + ((backend.sharers.find(function (s) { return s.address === backend.machineScope }) || {}).name || backend.machineScope) + ", as that machine counted them."
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.empty
            EmptyState {
                width: parent.width
                visible: !engine
                backend: page.backend; name: "usage"
                fallbackTitle: "No Usage Yet"
                fallbackText: "Load a model and send it requests from any client. Every request is counted here while the Tokenmeter service runs."
            }
            Column {
                width: parent.width; spacing: 6; topPadding: 26; bottomPadding: 26
                visible: !!engine
                Label { anchors.horizontalCenter: parent.horizontalCenter; text: "No Usage Yet"; font.pixelSize: Look.px(18); font.bold: true }
                Label {
                    width: Math.min(parent.width, 560); anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: engine ? "Nothing from " + engine.server + ":" + engine.port + " yet. Each request it serves while the Tokenmeter service runs is counted here."
                                 : "Load a model and send it requests from any client. Every request is counted here while the Tokenmeter service runs."
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            // Also shown for a machine that has counted nothing yet, so another can be picked.
            visible: !page.empty || (backend.sharers.length > 0 && !page.engine)
            spacing: 0
            Repeater {
                model: Usage.ranges
                Button {
                    text: modelData.title
                    checkable: true; autoExclusive: true
                    checked: page.range === modelData.id
                    onClicked: backend.setRange("usage", modelData.id)
                    flat: !checked
                }
            }
            Item { Layout.fillWidth: true }
            Label { text: Usage.span(page.history, page.range); font.pixelSize: Look.px(11); opacity: Look.dim(0.6); rightPadding: 10 }
            // A picture of this range's top tiles, for the machines picked, to post.
            ShareButton { visible: !page.empty && !page.engine; onClicked: backend.share("usage", { range: page.range, machine: backend.machineScope }) }
            // The last seven days in one picture, whatever range the page shows.
            ShareButton {
                objectName: "shareWeek"
                Layout.leftMargin: 6
                text: "Week in Review"
                visible: !page.empty && !page.engine
                onClicked: backend.share("week", { machine: backend.machineScope })
            }
            ShareButton {
                text: "Share On Battery"
                visible: !page.engine && page.battery !== null && (page.battery.sessions || []).length > 0
                onClicked: backend.share("battery", {})
            }
            Item { implicitWidth: 8; visible: !page.empty && !page.engine }
            MachinePicker { backend: page.backend; visible: backend.sharers.length > 0 && !page.engine }
        }

        Card {
            Layout.fillWidth: true
            visible: !page.empty && page.all.requests === 0
            Label {
                width: parent.width; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter; opacity: Look.dim(0.7)
                property var entry: Usage.ranges.find(function (r) { return r.id === page.range })
                text: "Nothing was counted " + (entry ? entry.phrase : "") + ". Pick a longer range to see earlier use."
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.all.requests > 0
            columns: Math.max(1, Math.floor((page.columnWidth + 14) / 194))
            columnSpacing: 14; rowSpacing: 14
            Repeater {
                model: [
                    { label: "Tokens", value: Format.compactTokens(page.all.total), detail: Format.compactTokens(page.all.prompt) + " read · " + Format.compactTokens(page.all.output) + " written" },
                    { label: "Requests", value: Number(page.all.requests).toLocaleString(Qt.locale(), "f", 0), detail: Usage.plural(page.all.activeDays, "day") + " active" },
                    { label: "Prompt Cache", value: page.all.prompt > 0 ? Math.min(100, Math.round(page.all.cached / page.all.prompt * 100)) + "%" : "—", detail: Format.compactTokens(page.all.cached) + " tokens reused" },
                    { label: "Streak", value: Usage.plural(Usage.currentStreak(page.history), "day"), detail: "longest " + Usage.plural(Usage.longestStreak(page.history), "day") },
                    { label: "Busiest Day", value: page.all.busiest ? Format.compactTokens(page.all.busiest.tokens) : "—", detail: page.all.busiest ? Usage.shortDate(Usage.dateOf(page.all.busiest.day), true) : "" }
                ]
                Card {
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    padding: 16
                    objectName: "figure:" + ({ "Tokens": "usage.tokens", "Requests": "usage.requests", "Prompt Cache": "usage.cache", "Streak": "usage.streak", "Busiest Day": "usage.busiest" })[modelData.label]
                    Column {
                        width: parent.width; spacing: 4
                        Label { text: modelData.label; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Label { text: modelData.value; font.pixelSize: Look.px(24); font.weight: Font.DemiBold }
                        Label { text: modelData.detail; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; elide: Text.ElideRight }
                    }
                }
            }
        }

        Card {
            objectName: "figure:usage.chart"
            Layout.fillWidth: true
            visible: page.all.requests > 0
            Column {
                width: parent.width; spacing: 12
                Label { text: page.range === "today" ? "Tokens by Hour" : "Tokens by Day"; font.bold: true }
                BarChart { about: page.range === "today" ? "Tokens by hour" : "Tokens by day"; width: parent.width; bars: Usage.bars(page.history, page.range) }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.all.requests > 0 && page.reading !== null
            Column {
                width: parent.width; spacing: 10
                Label { text: "That’s Like Reading"; font.bold: true }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(20); font.weight: Font.DemiBold
                    text: page.reading ? page.reading.headline : ""
                }
                Column {
                    width: Math.min(parent.width, 520); spacing: 4
                    visible: page.reading !== null && Format.has(page.reading.next)
                    Rectangle {
                        width: parent.width; height: 6; radius: 3
                        color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                        Rectangle { width: parent.width * Math.max(0, Math.min(1, page.reading ? page.reading.progress || 0 : 0)); height: 6; radius: 3; color: Format.tones(palette.window).violet }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: page.reading && page.reading.next ? page.reading.percent + " of the way to " + page.reading.next : ""
                    }
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                    visible: text !== ""
                    text: page.reading ? [page.reading.wrote ? "Your models wrote " + page.reading.wrote : "", page.reading.read ? "They read " + page.reading.read : ""]
                                           .filter(function (line) { return line !== "" }).join("\n") : ""
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
                    text: page.reading ? "That’s " + page.reading.time + " at 250 words a minute, counting about 1.3 tokens per English word." : ""
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.all.requests > 0
            columns: page.columnWidth > 700 ? 2 : 1
            columnSpacing: 14; rowSpacing: 14
            Repeater {
                model: [{ title: "By Model", items: Usage.ranked(page.all.models) }, { title: "By Client", items: Usage.ranked(page.all.clients) }]
                Card {
                    id: breakdown
                    objectName: modelData.title === "By Model" ? "figure:usage.models" : "figure:usage.clients"
                    Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                    property var items: modelData.items
                    property real most: items.length > 0 ? items[0].tokens : 1
                    Column {
                        width: parent.width; spacing: 10
                        Label { text: modelData.title; font.bold: true }
                        Label { text: "Nothing yet."; opacity: Look.dim(0.6); visible: breakdown.items.length === 0 }
                        Repeater {
                            model: breakdown.items.slice(0, 12)
                            Column {
                                width: parent.width; spacing: 4
                                RowLayout {
                                    width: parent.width
                                    Label { text: modelData.name; elide: Text.ElideMiddle; Layout.fillWidth: true }
                                    Label { text: Format.compactTokens(modelData.tokens); font.family: "monospace"; font.pixelSize: Look.px(12) }
                                }
                                Rectangle {
                                    width: parent.width; height: 5; radius: 2.5
                                    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.1)
                                    Rectangle { width: parent.width * modelData.tokens / breakdown.most; height: 5; radius: 2.5; color: palette.highlight }
                                }
                            }
                        }
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.all.requests > 0 && page.costs !== null
            columns: page.columnWidth > 700 ? 2 : 1
            columnSpacing: 14; rowSpacing: 14

            Card {
                objectName: "figure:usage.cloud"
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                Column {
                    width: parent.width; spacing: 10
                    RowLayout {
                        width: parent.width
                        Label { text: "On a Cloud API"; font.bold: true; Layout.fillWidth: true }
                        ShareButton { visible: !page.engine && page.costs !== null; onClicked: backend.share("cloud", { range: page.range, machine: backend.machineScope }) }
                        ComboBox {
                            id: menu
                            Layout.preferredWidth: 230
                            // The newest models of the big labs, the chosen one if it isn't among them, and the way to the rest.
                            readonly property var options: {
                                if (!page.costs) return []
                                var list = page.costs.featured.slice()
                                if (!list.some(function (m) { return m.id === page.costs.model.id })) list.unshift(page.costs.model)
                                return list.concat([{ id: "", name: "More Models…" }])
                            }
                            model: options
                            textRole: "name"; valueRole: "id"
                            currentIndex: page.costs ? indexOfValue(page.costs.model.id) : -1
                            onActivated: {
                                if (currentValue === "") { currentIndex = indexOfValue(page.costs.model.id); picker.open() }
                                else page.priceAs(currentValue)
                            }
                        }
                    }
                    Label { text: page.costs ? Format.dollars(page.costs.cost) : ""; font.pixelSize: Look.px(34); font.bold: true }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                        text: page.costs ? "is what these tokens would have cost on " + page.costs.model.name + ". On your computer they cost nothing beyond electricity." : ""
                    }
                    RowLayout {
                        width: parent.width
                        Label {
                            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
                            text: {
                                if (!page.costs) return ""
                                var model = page.costs.model
                                var rates = Format.perMillion(model.input) + " input, "
                                    + (Format.has(model.cachedInput) ? Format.perMillion(model.cachedInput) + " cached input, " : "")
                                    + Format.perMillion(model.output) + " output per million tokens"
                                var source = page.costs.live ? "OpenRouter prices, updated " + Format.ago(page.costs.updated)
                                                             : "Built-in Anthropic list prices (October 2026) until OpenRouter can be reached"
                                return source + ": " + rates + ". Tokenizers differ, so this is an estimate."
                                    + (page.costs.failure ? " " + page.costs.failure + "; showing the last prices fetched." : "")
                            }
                        }
                        Waiting { visible: page.costs !== null && page.costs.loading; height: 22 }
                        Button {
                            text: "Fetch Prices"; flat: true; font.pixelSize: Look.px(11)
                            visible: page.costs !== null && !page.costs.loading
                            ToolTip.visible: hovered; ToolTip.text: "Fetch prices from OpenRouter again"
                            onClicked: backend.send("POST", "/costs", { refresh: true }, function () { page.loadCosts() })
                        }
                    }
                }
            }

            Card {
                id: twins
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                readonly property var rows: page.costs ? page.costs.twins : []
                readonly property var matched: rows.filter(function (r) { return Format.has(r.twin) })
                Column {
                    width: parent.width; spacing: 10
                    Label { text: "Your Models in the Cloud"; font.bold: true }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                        visible: twins.matched.length === 0
                        text: page.costs && page.costs.live ? "None of your models has a match on OpenRouter."
                                                            : "Matching your models needs OpenRouter's model list, which hasn't been fetched yet."
                    }
                    Label { visible: twins.matched.length > 0; text: page.costs ? Format.dollars(page.costs.twinsCost) : ""; font.pixelSize: Look.px(20); font.weight: Font.DemiBold }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                        visible: twins.matched.length > 0
                        text: "is what the same models would have cost from the cheapest OpenRouter host."
                    }
                    Table {
                        width: parent.width
                        visible: twins.rows.length > 0
                        columns: [{ title: "Model", weight: 3 }, { title: "Tokens", weight: 1.1, right: true }, { title: "Cloud Model", weight: 4 }, { title: "Cost", weight: 1.1, right: true }]
                        rows: twins.rows.slice(0, 12).map(function (r) {
                            return [r.local, Format.compactTokens(r.tokens),
                                    Format.has(r.twin) ? (r.closest ? "≈ " : "") + r.twin : { text: "No cloud match", color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.45) },
                                    Format.has(r.twin) ? Format.dollars(r.cost) + (r.estimated ? "*" : "") : "—"]
                        })
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
                        text: "Matched by Hugging Face repo or model name, ignoring quantization."
                            + (twins.matched.some(function (r) { return r.closest }) ? " ≈ No exact match, so the closest model was used (e.g. the base model of a variant)." : "")
                            + (twins.matched.some(function (r) { return r.estimated }) ? " * Includes use from before input and output were counted per model, split like your overall use." : "")
                    }
                }
            }
        }
        // Spend by Key: Spent (what an engine such as LiteLLM reported) and Would Cost (the cloud twin's price)
        // side by side, never added together.
        Card {
            id: spendCard
            objectName: "figure:usage.spend"
            Layout.fillWidth: true
            visible: !page.engine && page.spend !== null
            readonly property var rows: page.spend ? page.spend.rows || [] : []
            readonly property var keys: page.spend && page.spend.by === "key" ? rows.filter(function (r) { return Format.has(r.key) }) : []
            ColumnLayout {
                width: parent.width
                spacing: 10
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Spend by " + (page.spendBy === "key" ? "Key" : "Model"); font.bold: true; Layout.fillWidth: true }
                    Label { text: "Last 24 hours" + (page.spend && page.spend.machine ? " on " + page.spend.machine : ""); opacity: Look.dim(0.6); font.pixelSize: Look.px(12) }
                    TabButton { text: "By Key"; checked: page.spendBy === "key"; checkable: true; width: implicitWidth; onClicked: page.spendBy = "key" }
                    TabButton { text: "By Model"; checked: page.spendBy === "model"; checkable: true; width: implicitWidth; onClicked: page.spendBy = "model" }
                }
                RowLayout {
                    spacing: 40
                    ColumnLayout {
                        spacing: 0
                        Label { text: page.spend && Format.has(page.spend.spent) ? Format.dollars(page.spend.spent) : "–"; font.pixelSize: Look.px(20); font.weight: Font.DemiBold }
                        Label {
                            text: "Spent, reported"; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                            ToolTip.visible: spentHover.hovered; ToolTip.delay: 400
                            ToolTip.text: "Money an engine says each request cost: LiteLLM's spend for cloud models behind it."
                            HoverHandler { id: spentHover }
                        }
                    }
                    ColumnLayout {
                        spacing: 0
                        Label { text: page.spend && Format.has(page.spend.wouldCost) ? Format.dollars(page.spend.wouldCost) : "–"; font.pixelSize: Look.px(20); font.weight: Font.DemiBold; color: Format.tones(palette.window).blue }
                        Label {
                            text: "Would cost, calculated"; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                            ToolTip.visible: wouldHover.hovered; ToolTip.delay: 400
                            ToolTip.text: "Your local models' tokens at their cloud twin's price. Nothing was paid; this is what the same work would cost from an API."
                            HoverHandler { id: wouldHover }
                        }
                    }
                }
                // What the cost rules found: a spike with the factors that multiply to it, a new key, a cap reached.
                Repeater {
                    model: page.spend ? page.spend.notices || [] : []
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: noticeColumn.implicitHeight + 16
                        radius: 6
                        color: "transparent"
                        border.color: modelData.severity === "critical" ? Format.tones(palette.window).red : Format.tones(palette.window).amber
                        ColumnLayout {
                            id: noticeColumn
                            x: 10; y: 8; width: parent.width - 20
                            spacing: 4
                            Label { text: modelData.title; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                            Label { text: modelData.text; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12) }
                            Label {
                                visible: (modelData.factors || []).length > 0
                                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); font.family: "monospace"
                                text: (modelData.factors || []).map(function (f) { return f.name + " " + f.factor.toFixed(1) + "×" }).join("  ·  ")
                            }
                            Label {
                                visible: text !== ""
                                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                                text: (modelData.details || []).concat(modelData.who ? [modelData.who] : []).join("; ")
                            }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    visible: spendCard.rows.length === 0
                    text: "Nothing in the last 24 hours. Keys show once requests come through LiteLLM or the Engine Proxy; other requests count under their client's name."
                }
                Table {
                    Layout.fillWidth: true
                    visible: spendCard.rows.length > 0
                    columns: [{ title: page.spendBy === "key" ? "Key" : "Model", weight: 3 }, { title: "Requests", weight: 1.1, right: true },
                              { title: "Tokens", weight: 1.1, right: true }, { title: "Spent", weight: 1.1, right: true },
                              { title: "Would Cost", weight: 1.2, right: true }, { title: page.spendBy === "key" ? "Models" : "Keys", weight: 3.5 }]
                    rows: spendCard.rows.slice(0, 15).map(function (r) {
                        return [r.name + (Format.has(r.key) && r.key !== r.name ? "  (" + r.key + ")" : ""), String(r.requests),
                                Format.compactTokens(r.prompt + r.output), Format.has(r.spent) ? Format.dollars(r.spent) : "–",
                                Format.has(r.wouldCost) ? Format.dollars(r.wouldCost) : "–", (r.with || []).slice(0, 3).join(", ")]
                    })
                }
                RowLayout {
                    Layout.fillWidth: true
                    visible: spendCard.keys.length > 0
                    spacing: 8
                    Label { text: "Name a Key" }
                    ComboBox {
                        id: keyBox
                        Layout.preferredWidth: 220
                        model: spendCard.keys.map(function (r) { return r.key })
                    }
                    TextField { id: keyName; Layout.fillWidth: true; placeholderText: "CI bot" }
                    Button {
                        text: "Save Name"
                        enabled: page.backend.connected && keyBox.currentIndex >= 0
                        onClicked: { page.nameKey(keyBox.currentText, keyName.text); keyName.text = "" }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    visible: spendCard.keys.length > 0
                    spacing: 8
                    Label { text: "Daily Cap" }
                    ComboBox {
                        id: capKey
                        Layout.preferredWidth: 220
                        model: spendCard.keys.map(function (r) { return r.key })
                    }
                    TextField { id: capDollars; Layout.preferredWidth: 90; placeholderText: "$20"; inputMethodHints: Qt.ImhFormattedNumbersOnly }
                    Button {
                        text: "Set Cap"
                        enabled: page.backend.connected && capKey.currentIndex >= 0 && capDollars.text !== ""
                        onClicked: { page.changeSpend({ action: "cap", key: capKey.currentText, dollars: parseFloat(capDollars.text.replace("$", "")) || 0 }); capDollars.text = "" }
                    }
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                        readonly property var caps: page.spend && page.spend.settings ? page.spend.settings.caps || {} : {}
                        text: Object.keys(caps).length ? Object.keys(caps).sort().map(function (k) { return k + " " + Format.dollars(caps[k]) }).join(", ") : "No caps. A cap warns at 80% and 100%; it can't stop spending."
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    visible: page.spend !== null && page.spend.settings !== undefined
                    readonly property var rules: page.spend && page.spend.settings ? page.spend.settings : ({ factor: 3, floor: 1, newKey: 5, alert: true })
                    Label { text: "A Spike Is" }
                    ComboBox {
                        model: ["2×", "3×", "5×"]
                        currentIndex: Math.max(0, [2, 3, 5].indexOf(parent.rules.factor))
                        onActivated: page.changeSpend({ action: "rules", factor: [2, 3, 5][currentIndex] })
                    }
                    Label { text: "the usual and " + Format.dollars(parent.rules.floor) + " above it, over 10 requests; a new key over " + Format.dollars(parent.rules.newKey) + " in its first hour."; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12) }
                    Switch {
                        text: "Alert"
                        checked: parent.rules.alert !== false
                        enabled: page.backend.connected
                        onToggled: page.changeSpend({ action: "rules", alert: checked })
                    }
                }
                Label { visible: page.spendProblem !== ""; text: page.spendProblem; color: Format.tones(palette.window).red; Layout.fillWidth: true; wrapMode: Text.Wrap }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
                    text: (page.spend ? page.spend.priced + " " : "") + "A key is LiteLLM's alias for it, or a fingerprint of it (the Engine Proxy never keeps the key itself); other requests count under their client's name."
                        + (page.spend && (page.spend.priceChanges || []).length ? " Price changes this week: " + page.spend.priceChanges.join("; ") + "." : "")
                }
            }
        }
    }
}
