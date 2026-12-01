import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Dig Deeper: a machine's slowest requests lately (`GET /dig`), and the one picked laid out as a timeline beside
// what the machine was doing, with where its extra seconds went (`GET /dig/request`). Every figure says how it
// was obtained; what nothing explains stays unexplained. The same as the Mac app's Dig Deeper sheet.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    property bool active: false
    // "here" or a machine's address.
    property string machineId: "here"
    property string machineName: ""
    // How far back the list goes: the range picked last, here or on another history page that offers it (Backend.ranges).
    readonly property var rangeDays: ({ hour: 1 / 24, today: 1, last3Days: 3, last7Days: 7 })
    readonly property real days: backend ? rangeDays[backend.rangeFor("dig", Object.keys(rangeDays), "today")] : 1
    property var list: null
    property string picked: ""
    property var report: null
    // What the list is searched by (model, server or date), sent to `GET /dig` as q.
    property string search: ""
    // The column the list is sorted by ("" keeps the slowest first), and which way.
    property string sortKey: ""
    property bool ascending: false
    signal backRequested()

    function load() {
        var asked = search
        backend.get("/dig?id=" + encodeURIComponent(machineId) + "&days=" + days + (asked ? "&q=" + encodeURIComponent(asked) : ""), function (answer) {
            if (asked !== page.search) return
            page.list = answer
            var requests = answer ? answer.requests || [] : []
            if (requests.length > 0 && !requests.some(function (r) { return r.id === page.picked })) page.pick(requests[0].id)
            else if (requests.length === 0) { page.picked = ""; page.report = null }
        })
    }
    function pick(id) {
        picked = id
        backend.get("/dig/request?id=" + encodeURIComponent(machineId) + "&request=" + encodeURIComponent(id), function (answer) {
            if (page.picked === id) page.report = answer
        })
    }
    onActiveChanged: if (active) load()
    onMachineIdChanged: { report = null; picked = ""; load() }
    onDaysChanged: load()
    onSearchChanged: searchDelay.restart()
    Timer { id: searchDelay; interval: 250; onTriggered: page.load() }

    // A first click sorts newest, biggest and slowest first (models from A); a second click turns it round.
    function sortBy(key) {
        if (sortKey === key) ascending = !ascending
        else { sortKey = key; ascending = key === "model" }
    }
    readonly property var evidenceRank: Format.gradeOrder
    // The same order as DigDeeper.sorted on the Mac: ties keep their slowest-first place.
    function sorted(list) {
        if (!sortKey) return list
        var key = sortKey, up = ascending, rank = evidenceRank
        function compare(a, b) {
            switch (key) {
            case "finished": return new Date(a.time) - new Date(b.time)
            case "model": return a.model.localeCompare(b.model, undefined, { sensitivity: "base" })
            case "size": return a.prompt !== b.prompt ? a.prompt - b.prompt : a.output - b.output
            case "took": return a.total - b.total
            case "over":
                var x = Format.has(a.extra) ? a.extra : -Infinity, y = Format.has(b.extra) ? b.extra : -Infinity
                return x === y ? 0 : (x < y ? -1 : 1)
            case "timings":
                var i = rank.indexOf(a.evidence), j = rank.indexOf(b.evidence)
                return (i < 0 ? 9 : i) - (j < 0 ? 9 : j)
            }
            return 0
        }
        return list.map(function (row, index) { return { row: row, index: index } })
                   .sort(function (a, b) { var c = compare(a.row, b.row); return c === 0 ? a.index - b.index : (up ? c : -c) })
                   .map(function (pair) { return pair.row })
    }
    readonly property var rows: sorted(list ? list.requests || [] : [])

    // A column header: click to sort by it, again to turn the order round; an arrow marks the sorted one.
    component SortHeader: Label {
        id: header
        property string key: ""
        property string title: ""
        readonly property bool current: page.sortKey === key
        text: current ? (horizontalAlignment === Text.AlignRight ? (page.ascending ? "▲ " : "▼ ") + title : title + (page.ascending ? " ▲" : " ▼")) : title
        font.pixelSize: Look.px(11); font.bold: current
        opacity: current || headerHover.hovered ? 0.9 : 0.55
        HoverHandler { id: headerHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: page.sortBy(header.key) }
        Accessible.role: Accessible.ColumnHeader
    }
    Component.onCompleted: load()

    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 10) return value.toFixed(1) + " s"
        if (value < 60) return Math.round(value) + " s"
        return Math.floor(value / 60) + " min " + Math.round(value % 60) + " s"
    }
    function clock(iso) {
        var d = new Date(iso)
        function two(n) { return (n < 10 ? "0" : "") + n }
        return two(d.getHours()) + ":" + two(d.getMinutes()) + ":" + two(d.getSeconds())
    }
    function day(iso) {
        var d = new Date(iso), now = new Date()
        return d.toDateString() === now.toDateString() ? "Today" : d.toLocaleDateString(Qt.locale(), "d MMM")
    }
    // The grades' word colours, the same on every page (Format.grades).
    readonly property var gradeColor: {
        var g = Format.grades(palette.window), colors = {}
        for (var key in g) colors[key] = g[key].word
        return colors
    }
    function gradeLabel(grade) { return grade ? grade.charAt(0).toUpperCase() + grade.slice(1) : "Unknown" }
    readonly property var phases: [
        { key: "queue", label: "Queue", color: page.tones.grey },
        { key: "load", label: "Loading", color: page.tones.blueSoft },
        { key: "prefill", label: "Prompt", color: page.tones.blue },
        { key: "decode", label: "Reply", color: page.tones.violet }
    ]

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

        RowLayout {
            Layout.fillWidth: true; spacing: 10
            Button { text: "‹ " + (page.machineName || "Back"); flat: true; onClicked: page.backRequested() }
            Item { Layout.fillWidth: true }
        }
        ColumnLayout {
            spacing: 2
            Layout.fillWidth: true
            Label { text: "Dig Deeper"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: "The slowest requests lately, against what the same model usually takes on the same server. Pick one to see where its time went, what the machine was doing, and how each figure was obtained."
            }
        }

        // The requests to pick from.
        Card {
            Layout.fillWidth: true
            ColumnLayout {
                width: parent.width; spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Slowest Requests"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    TextField {
                        id: searchField
                        Layout.preferredWidth: 240
                        placeholderText: "Search model or date"
                        selectByMouse: true
                        font.pixelSize: Look.px(12)
                        rightPadding: clearSearch.visible ? clearSearch.width + 6 : padding
                        onTextChanged: page.search = text.trim()
                        ToolTip.text: "A model, a server, or a date such as 16 Nov, 2026-11-16, Monday, yesterday or 21:50. Every word must match."
                        ToolTip.visible: hovered && !activeFocus
                        ToolTip.delay: 600
                        Keys.onEscapePressed: text = ""
                        ToolButton {
                            id: clearSearch
                            visible: searchField.text.length > 0
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                            text: "✕"; font.pixelSize: Look.px(10); flat: true
                            implicitWidth: 24; implicitHeight: 24
                            onClicked: searchField.text = ""
                        }
                    }
                    Repeater {
                        model: [{ days: 1 / 24, label: "Last Hour", range: "hour" }, { days: 1, label: "Today", range: "today" }, { days: 3, label: "3 Days", range: "last3Days" }, { days: 7, label: "7 Days", range: "last7Days" }]
                        Button {
                            text: modelData.label; flat: true; font.pixelSize: Look.px(12)
                            checkable: true; checked: Math.abs(page.days - modelData.days) < 0.001
                            onClicked: page.backend.setRange("dig", modelData.range)
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    visible: page.list !== null && (page.list.requests || []).length === 0 && page.search !== ""
                    text: "No request in this time matches \u201C" + page.search + "\u201D. Search by model, server or date, such as 16 Nov, 2026-11-16, Monday or 21:50."
                }
                EmptyState {
                    Layout.fillWidth: true; big: false
                    visible: page.list !== null && (page.list.requests || []).length === 0 && page.search === ""
                    backend: page.backend; name: "dig"
                    fallbackText: "No request with its own timings finished in this time. Engines that report totals only (oMLX, vLLM, llama.cpp) get one when you send your apps through Tokenmeter's Engine Proxy."
                }
                RowLayout {
                    Layout.fillWidth: true; Layout.leftMargin: 8; Layout.rightMargin: 8; spacing: 12
                    visible: page.list !== null && (page.list.requests || []).length > 0
                    Item { implicitWidth: 8 }
                    SortHeader { key: "finished"; title: "Finished"; Layout.preferredWidth: 130 }
                    SortHeader { key: "model"; title: "Model"; Layout.fillWidth: true }
                    SortHeader { key: "size"; title: "Prompt → Reply"; Layout.preferredWidth: 110; horizontalAlignment: Text.AlignRight }
                    SortHeader { key: "took"; title: "Took"; Layout.preferredWidth: 70; horizontalAlignment: Text.AlignRight }
                    SortHeader { key: "over"; title: "Over Usual"; Layout.preferredWidth: 80; horizontalAlignment: Text.AlignRight
                                 ToolTip.text: "Seconds over what this model's usual speeds give for a request of this size"; ToolTip.visible: overHover.hovered
                                 HoverHandler { id: overHover } }
                    SortHeader { key: "timings"; title: "Timings"; Layout.preferredWidth: 70 }
                }
                Repeater {
                    model: page.rows
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 30; radius: 6
                        color: modelData.id === page.picked ? Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.18)
                             : hover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                        HoverHandler { id: hover }
                        TapHandler { onTapped: page.pick(modelData.id) }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 12
                            Rectangle { implicitWidth: 8; implicitHeight: 8; radius: 4; color: modelData.slow ? page.tones.amber : "transparent"; border.color: modelData.slow ? "transparent" : Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.3) }
                            Label { text: page.day(modelData.time) + " " + page.clock(modelData.time); font.pixelSize: Look.px(12); Layout.preferredWidth: 130 }
                            Label { text: modelData.model; font.pixelSize: Look.px(12); elide: Text.ElideRight; Layout.fillWidth: true }
                            Label { text: Format.compactTokens(modelData.prompt) + " → " + Format.compactTokens(modelData.output); font.pixelSize: Look.px(12); opacity: Look.dim(0.7); Layout.preferredWidth: 110; horizontalAlignment: Text.AlignRight }
                            Label { text: page.seconds(modelData.total); font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 70; horizontalAlignment: Text.AlignRight }
                            Label {
                                text: Format.has(modelData.extra) && modelData.extra > 0 ? "+" + page.seconds(modelData.extra) : ""
                                color: modelData.slow ? page.tones.amber : palette.text; opacity: modelData.slow ? 1 : 0.6
                                font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 80; horizontalAlignment: Text.AlignRight
                            }
                            Row {
                                Layout.preferredWidth: 84; spacing: 5
                                ConfidenceDot {
                                    figure: ({ grade: modelData.evidence, availability: { state: "reported" }, source: "", method: Format.gradeMeaning[modelData.evidence] || "" })
                                    name: page.gradeLabel(modelData.evidence); size: 7; anchors.verticalCenter: parent.verticalCenter
                                }
                                Label { text: page.gradeLabel(modelData.evidence); color: page.gradeColor[modelData.evidence] || page.tones.slate; font.pixelSize: Look.px(11) }
                            }
                        }
                    }
                }
            }
        }

        // The picked request.
        Card {
            id: detail
            Layout.fillWidth: true
            visible: page.report !== null
            readonly property var r: page.report || ({})
            readonly property var trace: r.trace || ({})
            readonly property real total: {
                var t = trace.total && Format.has(trace.total.seconds) ? trace.total.seconds : 0
                var sum = 0
                for (var i = 0; i < page.phases.length; i++) {
                    var p = trace[page.phases[i].key]
                    if (p && Format.has(p.seconds)) sum += p.seconds
                }
                return Math.max(t, sum, Format.has(r.expectedTotal) ? r.expectedTotal : 0, 0.001)
            }
            ColumnLayout {
                width: parent.width; spacing: 14

                ColumnLayout {
                    Layout.fillWidth: true; spacing: 2
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight; font.bold: true; font.pixelSize: Look.px(14)
                        text: (detail.r.model || "") + " · " + (detail.r.engine || "") + " · " + (detail.r.server || "")
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.65)
                        text: (detail.r.time ? page.day(detail.r.time) + " " + page.clock(detail.r.time) : "")
                              + " · " + Format.grouped(detail.r.prompt || 0) + " prompt tokens (" + Format.grouped(detail.r.cached || 0) + " cached), "
                              + Format.grouped(detail.r.output || 0) + " written"
                              + (detail.r.client ? " · " + detail.r.client : "") + (detail.r.machine ? " · on " + detail.r.machine : "")
                    }
                }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(15); text: detail.r.headline || "" }
                // How the answer streamed, when it went through an Engine Proxy (proxy-observed).
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    visible: !!detail.r.streamNote
                    text: detail.r.streamNote || ""
                }

                // The timeline: each phase as long as it took, solid where measured or timed, faint where averaged
                // or worked out. Below it, the same request at this model's usual speeds.
                ColumnLayout {
                    Layout.fillWidth: true; spacing: 4
                    Label { text: "This request"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    Item {
                        id: bar
                        Layout.fillWidth: true; implicitHeight: 26
                        Row {
                            Repeater {
                                model: page.phases
                                Rectangle {
                                    readonly property var part: detail.trace[modelData.key] || ({ evidence: "unknown" })
                                    readonly property bool known: Format.has(part.seconds) && part.evidence !== "unknown"
                                    visible: known && part.seconds > 0
                                    width: known ? bar.width * part.seconds / detail.total : 0; height: 26
                                    color: Qt.rgba(Qt.color(modelData.color).r, Qt.color(modelData.color).g, Qt.color(modelData.color).b,
                                                   part.evidence === "measured" || part.evidence === "timed" ? 0.9 : 0.4)
                                    border.color: modelData.color; border.width: part.evidence === "inferred" || part.evidence === "averaged" ? 1 : 0
                                    ToolTip.text: modelData.label + ": " + page.seconds(part.seconds) + " (" + page.gradeLabel(part.evidence) + ")"
                                    ToolTip.visible: phaseHover.hovered
                                    HoverHandler { id: phaseHover }
                                }
                            }
                        }
                    }
                    Label { text: "At this model's usual speeds"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); visible: Format.has(detail.r.expectedTotal) }
                    Item {
                        Layout.fillWidth: true; implicitHeight: 10
                        visible: Format.has(detail.r.expectedTotal)
                        Row {
                            Rectangle { width: parent.parent.width * ((detail.r.typical && Format.has(detail.r.typical.queue)) ? detail.r.typical.queue : 0) / detail.total; height: 10; color: page.tones.grey; opacity: 0.5 }
                            Rectangle { width: parent.parent.width * (Format.has(detail.r.expectedPrefill) ? detail.r.expectedPrefill : 0) / detail.total; height: 10; color: page.tones.blue; opacity: 0.5 }
                            Rectangle { width: parent.parent.width * (Format.has(detail.r.expectedDecode) ? detail.r.expectedDecode : 0) / detail.total; height: 10; color: page.tones.violet; opacity: 0.5 }
                        }
                    }
                    Flow {
                        Layout.fillWidth: true; spacing: 16
                        Repeater {
                            model: page.phases.concat([{ key: "firstToken", label: "First token", color: "transparent" }, { key: "total", label: "Whole request", color: "transparent" }])
                            Row {
                                readonly property var part: detail.trace[modelData.key] || ({ evidence: "unknown" })
                                spacing: 5
                                visible: modelData.key !== "load" || Format.has(part.seconds)
                                Rectangle { width: 10; height: 10; radius: 2; y: 3; color: modelData.color; visible: modelData.color !== "transparent" }
                                Label { text: modelData.label + " " + page.seconds(part.seconds); font.pixelSize: Look.px(12) }
                                Label { text: page.gradeLabel(part.evidence); font.pixelSize: Look.px(11); color: page.gradeColor[part.evidence] || page.tones.slate; y: 1 }
                            }
                        }
                    }
                }

                // The machine around it, on one time axis with the request shaded.
                ColumnLayout {
                    Layout.fillWidth: true; spacing: 6
                    visible: (detail.r.lanes || []).length >= 2
                    Label { text: "The machine at the time" + (detail.r.machine ? " (" + detail.r.machine + ")" : ""); font.bold: true; font.pixelSize: Look.px(13) }
                    Repeater {
                        model: [
                            { key: "pressure", label: "Memory pressure", tint: page.tones.pink, max: 4 },
                            { key: "swap", label: "Swap (GB)", tint: page.tones.rose, max: 0 },
                            { key: "throttled", label: "Throttling", tint: page.tones.red, max: 1 },
                            { key: "cpuTemp", label: "CPU °C", tint: page.tones.blue, max: 110 },
                            { key: "otherCPU", label: "Other programs' CPU %", tint: page.tones.sky, max: 100 },
                            { key: "watts", label: "Watts", tint: page.tones.indigo, max: 0 }
                        ]
                        RowLayout {
                            id: lane
                            readonly property var points: (detail.r.lanes || []).filter(function (l) { return Format.has(l[modelData.key]) })
                            readonly property real from: points.length > 0 ? new Date(points[0].time).getTime() : 0
                            readonly property real to: points.length > 0 ? new Date(points[points.length - 1].time).getTime() : 0
                            visible: points.length >= 2
                            Layout.fillWidth: true; spacing: 10
                            Label { text: modelData.label; font.pixelSize: Look.px(11); opacity: Look.dim(0.7); Layout.preferredWidth: 150 }
                            Item {
                                Layout.fillWidth: true; implicitHeight: 34
                                // The request's span, shaded.
                                Rectangle {
                                    readonly property real from: lane.from
                                    readonly property real to: lane.to
                                    readonly property real end: new Date(detail.r.time).getTime()
                                    readonly property real begin: detail.trace.start ? new Date(detail.trace.start).getTime() : end - detail.total * 1000
                                    x: to > from ? parent.width * Math.max(0, (begin - from) / (to - from)) : 0
                                    width: to > from ? Math.max(2, parent.width * Math.min(1, (end - Math.max(begin, from)) / (to - from))) : 0
                                    height: parent.height; color: Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.12)
                                }
                                Sparkline {
                                    about: modelData.label
                                    anchors.fill: parent
                                    tint: modelData.tint; maximum: modelData.max
                                    values: lane.points.map(function (l) { return l[modelData.key] })
                                }
                            }
                            Label {
                                text: {
                                    var values = lane.points.map(function (l) { return l[modelData.key] })
                                    if (values.length === 0) return ""
                                    var peak = Math.max.apply(null, values)
                                    return modelData.key === "throttled" ? Math.round(peak * 100) + "%" : modelData.key === "pressure"
                                        ? (peak >= 4 ? "critical" : peak >= 2 ? "elevated" : "normal") : peak.toFixed(peak >= 100 ? 0 : 1)
                                }
                                font.pixelSize: Look.px(11); Layout.preferredWidth: 60; horizontalAlignment: Text.AlignRight
                            }
                        }
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: {
                            var n = detail.r.neighbours || []
                            var same = n.filter(function (x) { return x.sameServer }).length
                            return n.length === 0 ? "No other logged request ran at the same time."
                                : same + " other request" + (same === 1 ? "" : "s") + " on the same server and " + (n.length - same) + " on other servers of this machine ran at the same time."
                        }
                    }
                }

                // Where the extra seconds went.
                ColumnLayout {
                    Layout.fillWidth: true; spacing: 8
                    Label { text: "Where the extra time went"; font.bold: true; font.pixelSize: Look.px(13) }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.65)
                        visible: (detail.r.causes || []).length === 0
                        text: Format.has(detail.r.extra) && detail.r.extra < 0.5 ? "It took about as long as a typical request of this model." : "No cause Tokenmeter can check accounts for it."
                    }
                    Repeater {
                        model: detail.r.causes || []
                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: (index + 1) + "."; font.pixelSize: Look.px(13); font.bold: true; Layout.alignment: Qt.AlignTop }
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 2
                                RowLayout {
                                    spacing: 8
                                    Label { text: modelData.title; font.pixelSize: Look.px(13); font.weight: Font.DemiBold }
                                    Label { text: page.seconds(modelData.seconds); font.pixelSize: Look.px(12); font.family: "monospace" }
                                    Rectangle {
                                        implicitWidth: gradeText.implicitWidth + 12; implicitHeight: 18; radius: 9
                                        color: Qt.rgba(Qt.color(page.gradeColor[modelData.evidence]).r, Qt.color(page.gradeColor[modelData.evidence]).g, Qt.color(page.gradeColor[modelData.evidence]).b, 0.15)
                                        Label { id: gradeText; anchors.centerIn: parent; text: page.gradeLabel(modelData.evidence); font.pixelSize: Look.px(10); color: page.gradeColor[modelData.evidence] }
                                    }
                                }
                                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: 0.8; text: modelData.detail }
                            }
                        }
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        visible: Format.has(detail.r.unexplained) && detail.r.unexplained >= 0.3
                        text: "Unexplained: " + page.seconds(detail.r.unexplained) + ". Nothing Tokenmeter checked accounts for this part."
                    }
                }

                Repeater {
                    model: [{ title: "Ruled out", key: "ruledOut" }, { title: "Can't tell", key: "cantTell" }]
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 6
                        visible: (detail.r[modelData.key] || []).length > 0
                        Label { text: modelData.title; font.bold: true; font.pixelSize: Look.px(13) }
                        Repeater {
                            model: detail.r[modelData.key] || []
                            Label {
                                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); textFormat: Text.StyledText
                                text: "<b>" + modelData.title + ".</b> " + modelData.detail
                            }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                    text: "Measured: the engine reported it for this request. Timed: Tokenmeter's Engine Proxy or a coding agent clocked it. Averaged: the engine's totals, shared over the requests that finished together. Inferred: worked out from other figures, such as what was going on at the time. Causes rank by seconds, with inferred ones weighed lower."
                }
            }
        }
    }
}
