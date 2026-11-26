import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The Tuning Lab's batch test (`GET /lab`): pick a server, run the same requests every time, and put two runs side
// by side (`GET /lab/compare`). Tokenmeter never changes the server: you change one thing, run it again and compare.
// The same as the Mac app's Tuning Lab page.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    property bool active: false
    property var lab: null
    property var comparison: null
    // Up to two runs, the first picked is A.
    property var picked: []
    property string server: ""
    property string basis: "synthetic"
    property string mode: "full"
    // The long prompt's size for fixed sizes, in tokens, and the most requests sent at once (0: none).
    property int promptTokens: 8000
    property int concurrency: 4
    property string error: ""
    // A setting Tokenmeter can't read that you changed, and what a run would record with it (`GET /lab/preview`).
    property string stated: ""
    property string statedValue: ""
    property var preview: null
    // A Doctor finding that brought you here ("Test in Tuning Lab"), and the setting it points at.
    property var finding: null

    // From the Doctor: the setting to test preselected, and the server whose model the finding is about.
    function ask(found) {
        finding = found
        var list = lab ? lab.servers || [] : []
        for (var i = 0; i < list.length; i++)
            if (found.subject && list[i].title.indexOf(found.subject) === 0) { server = list[i].id; break }
        var statable = page.statable.map(function (pair) { return pair[0] })
        stated = found.lab && statable.indexOf(found.lab) >= 0 ? found.lab : ""
        statedValue = ""
        preview = null
    }
    // From the Machine Room: a picked stretch to send again ("Test a Workload Like This").
    function askWorkload(from, to) { workloads.setUp(from, to); load() }
    function settingTitle(key) {
        var all = lab ? lab.stated || [] : []
        for (var i = 0; i < all.length; i++) if (all[i][0] === key) return all[i][1]
        return key
    }
    function setShare(share) {
        backend.send("POST", "/lab/profiles", JSON.stringify({ share: share }), function () { page.load() })
    }

    readonly property var choice: {
        var list = lab ? lab.servers || [] : []
        for (var i = 0; i < list.length; i++) if (list[i].id === server) return list[i]
        return list.length > 0 ? list[0] : null
    }
    readonly property var runs: lab ? lab.runs || [] : []
    readonly property var progress: lab ? lab.progress || null : null

    // A friend's card beside yours (`POST /share/compare`): picked, dropped on the page, or kept before.
    readonly property var cardHelper: typeof sharePicture !== "undefined" ? sharePicture : null
    property var friend: null
    property string friendData: ""
    property string friendError: ""
    property var friends: []
    function loadFriends() { backend.get("/share/friends", function (answer) { page.friends = answer.cards || [] }) }
    function compareCard(data, keep) {
        if (!data) return
        friendError = ""
        backend.send("POST", "/share/compare", { data: data, keep: keep }, function (problem, answer) {
            page.friendError = problem
            if (!problem && answer) { page.friend = answer; page.friendData = data; if (keep) page.loadFriends() }
        })
    }
    function openKept(id) {
        friendError = ""
        backend.get("/share/friends?id=" + encodeURIComponent(id), function (answer) { page.friend = answer; page.friendData = "" })
    }
    function removeKept(id) {
        backend.send("DELETE", "/share/friends?id=" + encodeURIComponent(id), "", function () {
            if (page.friend && page.friend.kept === id) page.friend = null
            page.loadFriends()
        })
    }
    readonly property var differenceTint: ({ better: tones.green, worse: tones.amber })

    function load() {
        loadFriends()
        backend.get("/lab?machine=" + encodeURIComponent(backend.machineScope), function (answer) {
            page.lab = answer
            var ids = (answer.runs || []).map(function (run) { return run.id })
            var kept = page.picked.filter(function (id) { return ids.indexOf(id) >= 0 })
            if (kept.length !== page.picked.length) page.picked = kept
            if (page.picked.length === 0 && ids.length >= 2) page.picked = [ids[1], ids[0]]
            else if (page.picked.length === 0 && ids.length === 1) page.picked = [ids[0]]
            page.compare()
        })
    }
    function compare() {
        if (picked.length !== 2) { comparison = null; return }
        var a = picked[0], b = picked[1]
        backend.get("/lab/compare?machine=" + encodeURIComponent(backend.machineScope) + "&a=" + encodeURIComponent(a) + "&b=" + encodeURIComponent(b),
                    function (answer) { if (page.picked[0] === a && page.picked[1] === b) page.comparison = answer })
    }
    function toggle(id) {
        var list = picked.slice()
        var at = list.indexOf(id)
        if (at >= 0) list.splice(at, 1)
        else { list.push(id); if (list.length > 2) list.shift() }
        // A is the earlier run.
        list.sort(function (x, y) { return new Date(run(x).started) - new Date(run(y).started) })
        picked = list
        compare()
    }
    function run(id) {
        for (var i = 0; i < runs.length; i++) if (runs[i].id === id) return runs[i]
        return null
    }
    // "4k", "512k" for the quick sizes; other sizes in full.
    function tokensText(n) { return n >= 1024 && n % 1024 === 0 ? (n / 1024) + "k" : Number(n).toLocaleString(Qt.locale("en_US"), "f", 0) }
    // The long prompt a run would send: cut to fit the server's context, as the service does.
    readonly property int sentPrompt: {
        var asked = Math.min(Math.max(promptTokens, 500), lab ? lab.largestPrompt : 1048576)
        var context = choice && choice.context ? choice.context : 0
        if (context <= 0) return asked
        if (promptTokens === 8000) return Math.min(8000, Math.max(500, Math.min(32000, Math.floor(context * 0.7))))
        return Math.min(asked, Math.max(500, context - 16 - Math.max(256, Math.floor(context / 20))))
    }
    // How many requests each at-once test sends: doubling up to the number picked (Full) or that many (Quick).
    readonly property var levels: {
        if (concurrency < 2) return []
        if (mode === "quick") return [concurrency]
        var out = []
        for (var n = 2; n < concurrency; n *= 2) out.push(n)
        out.push(concurrency)
        return out
    }
    // Standard Run v1: the full test at its fixed sizes, so the run can be set beside anyone's (`LabRecipe`).
    function startStandard() {
        basis = "synthetic"; mode = "full"; promptTokens = 8000; concurrency = 4; stated = ""; statedValue = ""
        start()
    }
    function start() {
        if (!choice) return
        error = ""
        backend.send("POST", "/lab/run", { server: choice.id, basis: basis, mode: mode, note: noteField.text, setting: stated, value: statedValue,
                                          prompt: basis === "synthetic" ? promptTokens : null, concurrency: concurrency },
                     function (problem, answer) {
            page.error = problem
            if (!problem) { noteField.text = ""; page.stated = ""; page.statedValue = ""; valueField.text = ""; page.lab = answer; page.load() }
        })
    }
    // The run's settings and the one-change check: from GET /lab, or asked again once you name a setting.
    readonly property var shownPreview: preview && stated !== "" && statedValue !== "" ? preview : choice ? choice.preview : null
    function askPreview() {
        if (!choice || stated === "" || statedValue === "") { preview = null; return }
        var id = choice.id, key = stated, value = statedValue
        backend.get("/lab/preview?server=" + encodeURIComponent(id) + "&setting=" + encodeURIComponent(key) + "&value=" + encodeURIComponent(value),
                    function (answer) { if (page.stated === key && page.statedValue === value) page.preview = answer })
    }
    onStatedChanged: askPreview()
    onStatedValueChanged: askPreview()
    onServerChanged: askPreview()
    // The settings you can name: those Tokenmeter doesn't read from this server.
    readonly property var statable: {
        var all = lab ? lab.stated || [] : []
        var read = (choice && choice.preview ? choice.preview.settings : []).filter(function (s) { return s.source === "read" }).map(function (s) { return s.key })
        return [["", "Nothing else"]].concat(all.filter(function (pair) { return read.indexOf(pair[0]) < 0 }))
    }
    readonly property var verdictTint: ({ one: page.tones.green, none: page.tones.amber, several: page.tones.amber, first: page.tones.blue })
    function settingText(setting) { return setting.title + " " + setting.value + (setting.source === "stated" ? " (you said)" : "") }
    function changesText(run) { return (run.changes || []).map(function (c) { return changeText(c) }).join("; ") }
    function changeText(c) {
        return Format.has(c.before) && Format.has(c.after) ? c.title + " " + c.before + " → " + c.after
             : Format.has(c.after) ? c.title + " set to " + c.after : c.title + " no longer known (was " + c.before + ")"
    }
    function stop() { backend.send("POST", "/lab/cancel", "", function () { page.load() }) }
    function remove(id) { backend.send("DELETE", "/lab/run?id=" + encodeURIComponent(id), "", function () { page.load() }) }

    onActiveChanged: if (active) load()
    Connections { target: page.backend; function onMachineScopeChanged() { page.picked = []; page.load() } }
    Component.onCompleted: load()
    Timer { interval: page.progress ? 1500 : 15000; running: page.active; repeat: true; onTriggered: page.load() }

    function value(number, unit) {
        if (!Format.has(number)) return "—"
        if (unit === "s") return number < 1 ? Math.round(number * 1000) + " ms" : number.toFixed(number < 10 ? 2 : 1) + " s"
        if (unit === "tok/s") return (number < 100 ? number.toFixed(1) : Math.round(number)) + " tok/s"
        if (unit === "%") return Math.round(number) + "%"
        if (unit === "J") return (number < 1 ? number.toFixed(3) : number < 10 ? number.toFixed(1) : Math.round(number)) + " J"
        if (unit === "W") return Math.round(number) + " W"
        return number.toFixed(1) + " " + unit
    }
    function spread(figure) { return value(figure.low, figure.unit) + " – " + value(figure.high, figure.unit) }
    function when(iso) {
        var d = new Date(iso), now = new Date()
        function two(n) { return (n < 10 ? "0" : "") + n }
        return (d.toDateString() === now.toDateString() ? "Today" : d.toLocaleDateString(Qt.locale(), "d MMM")) + " " + two(d.getHours()) + ":" + two(d.getMinutes())
    }
    function headline(run) {
        var reply = (run.results || []).filter(function (r) { return r.test === "reply" })[0]
        var speed = reply ? (reply.figures || []).filter(function (f) { return f.key === "writeSpeed" })[0] : null
        var chat = (run.results || []).filter(function (r) { return r.test === "short" })[0]
        var first = chat ? (chat.figures || []).filter(function (f) { return f.key === "firstToken" })[0] : null
        return (first ? value(first.median, "s") + " first token" : "") + (first && speed ? " · " : "") + (speed ? value(speed.median, "tok/s") : "")
    }
    readonly property var verdictColors: ({ better: page.tones.green, worse: page.tones.red, same: page.tones.grey, unknown: page.tones.grey })
    function verdictText(row) {
        if (row.verdict === "same") return "No real difference"
        if (row.verdict === "unknown") return "—"
        var change = Format.has(row.change) ? Math.abs(row.change * 100) : null
        return (row.verdict === "better" ? "Better" : "Worse") + (change !== null ? " by " + (change < 10 ? change.toFixed(1) : Math.round(change)) + "%" : "")
    }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    // A Tokenmeter PNG or page dropped anywhere on the Lab is set beside yours.
    DropArea {
        width: page.width; height: Math.max(page.height, page.contentHeight)
        enabled: page.cardHelper !== null
        onDropped: function (drop) { if (drop.hasUrls) page.compareCard(page.cardHelper.readCard(drop.urls[0].toString()), false) }
    }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                spacing: 2
                Layout.fillWidth: true
                Label { text: "Tuning Lab"; font.pixelSize: Look.px(26); font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "The same batch of requests every time, so you can change one thing on your server, run it again and see what it did. Tokenmeter never changes the server itself."
                }
            }
            MachinePicker { backend: page.backend }
        }

        Card {
            objectName: "figure:lab.run"
            Layout.fillWidth: true
            accent: page.progress ? page.tones.blue : "transparent"
            ColumnLayout {
                width: parent.width; spacing: 10
                Label { text: "Batch Test"; font.bold: true }
                // Brought here from a Doctor finding: what to change, then run.
                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    visible: page.finding !== null && !page.progress
                    Rectangle { Layout.alignment: Qt.AlignTop; Layout.topMargin: 5; implicitWidth: 8; implicitHeight: 8; radius: 4; color: page.tones.amber }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        text: page.finding ? "From the Doctor: " + page.finding.title + ". Run the test once as the server is now, then change "
                              + (page.finding.lab === "other" ? "one thing" : page.settingTitle(page.finding.lab)) + " on the server and run it again"
                              + (page.stated !== "" ? ", naming its new value below." : ".") : ""
                    }
                    Button { text: "Dismiss"; flat: true; font.pixelSize: Look.px(11); onClicked: page.finding = null }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    visible: page.lab !== null && (page.lab.servers || []).length === 0 && !page.progress
                    text: "No server with a model loaded is up on " + (page.backend.machineScope === "here" ? "this computer"
                          : page.backend.machineScope === "all" || page.backend.machineScope === "" ? "this computer or the connected machines"
                          : "that machine") + ". Start one, or add one under Engines."
                }
                GridLayout {
                    Layout.fillWidth: true
                    visible: !page.progress && page.choice !== null
                    columns: 2; columnSpacing: 14; rowSpacing: 8
                    Label { text: "Server"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    ComboBox {
                        Layout.fillWidth: true
                        model: page.lab ? page.lab.servers || [] : []
                        objectName: "figure:lab.server"
                        textRole: "label"
                        currentIndex: Math.max(0, (page.lab ? page.lab.servers || [] : []).findIndex(function (s) { return page.choice && s.id === page.choice.id }))
                        onActivated: function (index) { page.server = page.lab.servers[index].id }
                    }
                    Label { text: "Request sizes"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    RowLayout {
                        spacing: 4
                        Button { text: "Fixed"; checkable: true; highlighted: checked; checked: page.basis === "synthetic"; onClicked: page.basis = "synthetic"; font.pixelSize: Look.px(12) }
                        Button {
                            text: "Like Your Traffic"; checkable: true; highlighted: checked; checked: page.basis === "traffic"; onClicked: page.basis = "traffic"; font.pixelSize: Look.px(12)
                            enabled: page.choice !== null && page.choice.traffic >= (page.lab ? page.lab.minimumTraffic : 10)
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: enabled ? "Prompt and answer sizes taken from this server's logged requests over 14 days. No prompt text is kept; the words are the lab's own."
                                : "Needs at least " + (page.lab ? page.lab.minimumTraffic : 10) + " logged requests for this model."
                        }
                        Label {
                            leftPadding: 8; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                            text: page.basis === "synthetic" ? "200 and " + page.tokensText(page.sentPrompt) + " prompt tokens, 64 and 512 written"
                                : "Sized like " + (page.choice ? page.choice.traffic : 0) + " recent requests"
                        }
                    }
                    // The long prompt's size: only for fixed sizes; sizes like your traffic take theirs from your requests.
                    Label { text: "Long prompt"; font.pixelSize: Look.px(12); opacity: page.basis === "synthetic" ? 0.6 : 0.3 }
                    RowLayout {
                        Layout.fillWidth: true; spacing: 4
                        enabled: page.basis === "synthetic"
                        opacity: enabled ? 1 : 0.45
                        TextField {
                            id: promptField
                            implicitWidth: 90; font.pixelSize: Look.px(12)
                            horizontalAlignment: Text.AlignRight
                            validator: IntValidator { bottom: 1; top: page.lab ? page.lab.largestPrompt : 1048576 }
                            text: String(page.promptTokens)
                            onEditingFinished: { var n = parseInt(text); if (n > 0) page.promptTokens = n; text = String(page.promptTokens) }
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: "Tokens in the long prompt the Long Prompt tests send. 8,000 is the usual size."
                        }
                        Label { text: "tokens"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); rightPadding: 6 }
                        Repeater {
                            model: page.lab ? page.lab.promptChoices || [] : []
                            Button {
                                text: page.tokensText(modelData); checkable: true; highlighted: checked; font.pixelSize: Look.px(12)
                                implicitWidth: Math.max(46, implicitContentWidth + 16)
                                checked: page.promptTokens === modelData
                                onClicked: { page.promptTokens = modelData; promptField.text = String(modelData) }
                                ToolTip.visible: hovered && page.choice && page.choice.context > 0 && modelData > page.choice.context
                                ToolTip.text: "Larger than this server's context; it will be cut to fit."
                            }
                        }
                        Label {
                            Layout.fillWidth: true; leftPadding: 8; font.pixelSize: Look.px(11); elide: Text.ElideRight
                            readonly property bool cut: page.basis === "synthetic" && page.sentPrompt < page.promptTokens
                            color: cut ? page.tones.amber : palette.text
                            opacity: cut ? 1 : 0.55
                            text: page.basis !== "synthetic" ? "Taken from your traffic"
                                : page.sentPrompt < page.promptTokens ? "Cut to " + page.tokensText(page.sentPrompt) + " to fit this server's " + page.tokensText(page.choice.context) + " context"
                                : page.choice && page.choice.context > 0 ? "This server's context: " + page.tokensText(page.choice.context) : ""
                        }
                    }
                    Label { text: "At once"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    RowLayout {
                        spacing: 4
                        Repeater {
                            model: [0].concat(page.lab ? page.lab.concurrencyChoices || [] : [])
                            Button {
                                text: modelData === 0 ? "Off" : String(modelData); checkable: true; highlighted: checked; font.pixelSize: Look.px(12)
                                implicitWidth: Math.max(40, implicitContentWidth + 16)
                                checked: page.concurrency === modelData
                                onClicked: page.concurrency = modelData
                            }
                        }
                        Label {
                            leftPadding: 8; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                            text: page.levels.length === 0 ? "No requests sent together"
                                : page.levels.length === 1 ? page.levels[0] + " requests sent together"
                                : page.levels.join(", ") + " requests sent together, to see where more stops paying"
                        }
                    }
                    Label { text: "Length"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    RowLayout {
                        spacing: 4
                        Button { text: "Full"; checkable: true; highlighted: checked; checked: page.mode === "full"; onClicked: page.mode = "full"; font.pixelSize: Look.px(12) }
                        Button { text: "Quick"; checkable: true; highlighted: checked; checked: page.mode === "quick"; onClicked: page.mode = "quick"; font.pixelSize: Look.px(12) }
                        Label {
                            leftPadding: 8; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                            text: (4 + page.levels.length) + " tests, " + (page.mode === "full" ? "five repeats each after a warm-up. A few minutes of full load."
                                : "three repeats each after a warm-up.")
                        }
                    }
                    Label { text: "Settings"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6); Layout.alignment: Qt.AlignTop }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        text: page.shownPreview ? page.shownPreview.settings.map(page.settingText).join("  ·  ") : ""
                    }
                    Label { text: "You changed"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    RowLayout {
                        Layout.fillWidth: true; spacing: 8
                        ComboBox {
                            implicitWidth: 180
                            model: page.statable.map(function (pair) { return pair[1] })
                            currentIndex: Math.max(0, page.statable.findIndex(function (pair) { return pair[0] === page.stated }))
                            onActivated: function (index) { page.stated = page.statable[index][0] }
                            ToolTip.visible: hovered; ToolTip.delay: 500
                            ToolTip.text: "A setting Tokenmeter can't read from this server. It's kept with this run and the ones after, until you name it again."
                        }
                        TextField {
                            id: valueField
                            Layout.fillWidth: true; enabled: page.stated !== ""
                            placeholderText: page.stated === "" ? "Settings Tokenmeter reads are noticed by themselves" : "Its new value, such as \"on\" or \"q8_0\""
                            onTextEdited: page.statedValue = text.trim()
                        }
                    }
                    Label { text: "Note"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    TextField {
                        id: noteField
                        Layout.fillWidth: true
                        placeholderText: "Anything to remember about this run (optional)"
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    visible: !page.progress && page.shownPreview !== null
                    color: page.shownPreview ? page.verdictTint[page.shownPreview.verdict] || palette.text : palette.text
                    text: page.shownPreview ? (page.shownPreview.verdict === "one" ? "✓ " : page.shownPreview.verdict === "first" ? "" : "⚠ ") + page.shownPreview.message : ""
                }
                Repeater {
                    model: page.progress ? page.progress.checks || [] : page.choice ? page.choice.checks || [] : []
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.amber; text: "⚠ " + modelData }
                }
                RowLayout {
                    Layout.fillWidth: true
                    visible: !page.progress
                    Button { text: "Run Test"; highlighted: true; enabled: page.choice !== null; onClicked: page.start() }
                    Button {
                        text: "Standard Run v1"; enabled: page.choice !== null; onClicked: page.startStandard()
                        ToolTip.visible: hovered
                        ToolTip.text: "The full test at its fixed sizes, the same on anyone's machine, so its card can be set beside theirs"
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.red
                        text: page.error || (page.lab && page.lab.problem ? page.lab.problem : "")
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true; spacing: 6
                    visible: page.progress !== null
                    Label {
                        text: page.progress ? "Testing " + page.progress.model + " on " + page.progress.engine + ": " + page.progress.step : ""
                        font.pixelSize: Look.px(13)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        ProgressBar {
                            Layout.fillWidth: true
                            from: 0; to: page.progress ? page.progress.total : 1; value: page.progress ? page.progress.done : 0
                        }
                        Button { text: "Stop"; onClicked: page.stop() }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
                    text: "Temperature 0 and fixed answer lengths. The lab's requests are kept out of Usage, Gizmo and the Performance history. It measures speed and energy only, not how good the answers are."
                }
            }
        }

        WorkloadSection {
            objectName: "figure:lab.workload"
            id: workloads
            Layout.fillWidth: true
            backend: page.backend
            lab: page.lab
            tones: page.tones
            onChanged: page.load()
        }

        Card {
            objectName: "figure:lab.results"
            Layout.fillWidth: true
            ColumnLayout {
                width: parent.width; spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Runs"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Label { text: "Pick two to compare; A is the earlier."; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); visible: page.runs.length > 1 }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    visible: page.runs.length === 0
                    text: "No runs yet. Run the test once before you change anything, so later runs have something to compare with."
                }
                RowLayout {
                    Layout.fillWidth: true; Layout.leftMargin: 8; Layout.rightMargin: 8; spacing: 12
                    visible: page.runs.length > 0
                    Label { text: ""; Layout.preferredWidth: 22 }
                    Label { text: "When"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 100 }
                    Label { text: "Model"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 200 }
                    Label { text: "What changed"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.fillWidth: true }
                    Label { text: "Short chat · long reply"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 210; horizontalAlignment: Text.AlignRight }
                    Label { text: ""; Layout.preferredWidth: 24 }
                }
                Repeater {
                    model: page.runs
                    Rectangle {
                        readonly property int slot: page.picked.indexOf(modelData.id)
                        Layout.fillWidth: true
                        implicitHeight: 34; radius: 6
                        color: slot >= 0 ? Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.18)
                             : hover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                        HoverHandler { id: hover }
                        TapHandler { onTapped: page.toggle(modelData.id) }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 12
                            Rectangle {
                                Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11
                                color: slot === 0 ? page.tones.blue : slot === 1 ? page.tones.pink : "transparent"
                                border.width: slot >= 0 ? 0 : 1
                                border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.3)
                                Label { anchors.centerIn: parent; text: slot === 0 ? "A" : slot === 1 ? "B" : ""; color: page.tones.onTone; font.pixelSize: Look.px(11); font.bold: true }
                            }
                            Label { text: page.when(modelData.started); font.pixelSize: Look.px(12); Layout.preferredWidth: 100 }
                            Label {
                                Layout.preferredWidth: 200; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                                text: modelData.model + " · " + modelData.engine + (modelData.machine ? " · " + modelData.machine : "")
                            }
                            Label {
                                Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                                readonly property string what: modelData.note || page.changesText(modelData)
                                text: (modelData.noisy || []).length > 0 ? "⚠ " + what : (what || "—")
                                color: (modelData.noisy || []).length > 0 ? page.tones.amber : palette.text
                                opacity: what ? 1 : 0.5
                                ToolTip.visible: tipHover.hovered && (modelData.noisy || []).length > 0
                                ToolTip.text: (modelData.noisy || []).join("\n")
                                HoverHandler { id: tipHover }
                            }
                            Label {
                                Layout.preferredWidth: 210; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12); font.family: "monospace"
                                text: page.headline(modelData) + (modelData.mode === "quick" ? " (quick)" : "")
                            }
                            ShareButton {
                                visible: modelData.recipe === "standard-v1" && !modelData.machine
                                onClicked: backend.share("standard", { run: modelData.id })
                            }
                            ToolButton {
                                Layout.preferredWidth: 24; text: "✕"; font.pixelSize: Look.px(11); opacity: 0.6
                                visible: !modelData.machine
                                onClicked: page.remove(modelData.id)
                                ToolTip.visible: hovered; ToolTip.text: "Delete this run"
                            }
                        }
                    }
                }
            }
        }

        // A friend's card beside yours. Their figures are a file anyone can edit, so they are never verified.
        Card {
            Layout.fillWidth: true
            visible: !page.progress
            ColumnLayout {
                width: parent.width; spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Compare With a Card"; font.bold: true; Layout.fillWidth: true }
                    Button {
                        text: "Compare With a Card…"; font.pixelSize: Look.px(12); visible: page.cardHelper !== null
                        onClicked: page.compareCard(page.cardHelper.pickCard(), false)
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    visible: page.friend === null
                    text: "Drop a friend's Tokenmeter PNG or page on the Tuning Lab, or pick one. Tokenmeter reads only the figures inside it and sets them beside yours; a Standard Run v1 card beside your own Standard Run compares like for like."
                }
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.red; text: page.friendError; visible: text !== "" }
                ColumnLayout {
                    id: friendView
                    Layout.fillWidth: true; spacing: 6
                    visible: page.friend !== null
                    readonly property var result: page.friend ? page.friend.comparison : null
                    RowLayout {
                        Layout.fillWidth: true
                        Label { text: friendView.result ? friendView.result.title : ""; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                        Label {
                            text: friendView.result ? friendView.result.verdict : ""; font.pixelSize: Look.px(12)
                            color: friendView.result && friendView.result.comparable ? page.tones.green : page.tones.amber
                            Layout.maximumWidth: column.width * 0.55; elide: Text.ElideRight
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true; spacing: 12
                        Label { text: "Test"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: column.width * 0.28 }
                        Label { text: friendView.result ? friendView.result.mine : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); elide: Text.ElideRight; Layout.preferredWidth: column.width * 0.24 }
                        Label { text: friendView.result ? friendView.result.theirs : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); elide: Text.ElideRight; Layout.preferredWidth: column.width * 0.24 }
                        Label { text: "Difference"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }
                    }
                    Repeater {
                        model: page.friend ? page.friend.comparison.rows : []
                        RowLayout {
                            Layout.fillWidth: true; spacing: 12
                            Label { text: modelData.label; font.pixelSize: Look.px(12); elide: Text.ElideRight; Layout.preferredWidth: column.width * 0.28 }
                            Label { text: modelData.mine; font.pixelSize: Look.px(12); elide: Text.ElideRight; Layout.preferredWidth: column.width * 0.24 }
                            Label { text: modelData.theirs; font.pixelSize: Look.px(12); elide: Text.ElideRight; Layout.preferredWidth: column.width * 0.24 }
                            Label {
                                text: modelData.difference; font.pixelSize: Look.px(12); Layout.fillWidth: true; horizontalAlignment: Text.AlignRight
                                color: page.differenceTint[modelData.tone] || palette.text; opacity: modelData.tone === "none" ? 0.5 : 1
                            }
                        }
                    }
                    Repeater {
                        model: page.friend ? page.friend.comparison.notes : []
                        Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7); text: modelData }
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); textFormat: Text.StyledText
                        text: "<b><font color='" + page.tones.amber + "'>Not verified:</font></b> a card is a file anyone can edit, so treat its figures as what someone says. Nothing from it is kept unless you press Keep Beside My Runs."
                    }
                    RowLayout {
                        Button {
                            text: "Keep Beside My Runs"; highlighted: true; font.pixelSize: Look.px(12)
                            visible: page.friend !== null && !page.friend.kept && page.friendData !== ""
                            onClicked: page.compareCard(page.friendData, true)
                        }
                        Button { text: "Close"; font.pixelSize: Look.px(12); onClicked: { page.friend = null; page.friendData = "" } }
                    }
                }
                Label { text: "Kept beside your runs"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); visible: page.friends.length > 0; topPadding: 4 }
                Repeater {
                    model: page.friends
                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                            text: [modelData.title, modelData.subject].concat(modelData.chips || []).filter(function (part) { return part }).join(" · ")
                        }
                        Label { text: modelData.date || ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Button { text: "Compare"; font.pixelSize: Look.px(12); onClicked: page.openKept(modelData.id) }
                        ToolButton {
                            text: "✕"; font.pixelSize: Look.px(11); opacity: 0.6; onClicked: page.removeKept(modelData.id)
                            ToolTip.visible: hovered; ToolTip.text: "Stop keeping this card"
                        }
                    }
                }
            }
        }

        // What to change next, from the latest run on the server picked.
        Card {
            Layout.fillWidth: true
            visible: !page.progress && page.choice !== null && (page.choice.suggestions || []).length > 0
            accent: page.tones.violet
            ColumnLayout {
                width: parent.width; spacing: 8
                Label { text: "Try Next"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    text: "From the last run on " + (page.choice ? page.choice.title : "") + ". Change one of these, then run the test again."
                }
                Repeater {
                    model: page.choice ? page.choice.suggestions || [] : []
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 2; Layout.topMargin: 4
                        Label { text: modelData.title; font.pixelSize: Look.px(13); font.weight: Font.DemiBold }
                        Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: 0.8; text: modelData.why }
                        Label {
                            visible: !!modelData.term; font.pixelSize: Look.px(12); font.family: "monospace"; opacity: 0.8
                            text: modelData.term ? "In " + page.choice.title.split(" · ").slice(-1)[0] + ": " + modelData.term : ""
                        }
                    }
                }
            }
        }

        // The best of this server's runs for three goals, and how to get back to each.
        Card {
            objectName: "figure:lab.profiles"
            id: profilesCard
            Layout.fillWidth: true
            visible: !page.progress && page.choice !== null && page.runs.filter(function (r) { return !r.machine && r.server === page.choice.server }).length > 0
            accent: page.tones.blue
            readonly property var profiles: page.choice ? page.choice.profiles || [] : []
            ColumnLayout {
                width: parent.width; spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Label { text: "Profiles"; font.bold: true; Layout.fillWidth: true }
                    Label { text: "Quietest keeps"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                    ComboBox {
                        implicitWidth: 90; font.pixelSize: Look.px(12)
                        readonly property var shares: [0.5, 0.6, 0.7, 0.8, 0.9, 1]
                        model: shares.map(function (v) { return Math.round(v * 100) + "%" })
                        currentIndex: Math.max(0, shares.findIndex(function (v) { return page.lab && Math.abs(v - page.lab.quietShare) < 0.01 }))
                        onActivated: function (index) { page.setShare(shares[index]) }
                        ToolTip.visible: hovered; ToolTip.delay: 500
                        ToolTip.text: "How much of the fastest writing speed the quietest profile must keep."
                    }
                    Label { text: "of the fastest"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                    text: profilesCard.profiles.length === 0
                          ? "Once " + (page.choice ? page.choice.title : "this server") + " has " + (page.lab ? page.lab.minimumRuns : 2)
                            + " runs, the lab picks the one with the fastest response, the best throughput and the quietest acceptable speed, with what to set to return to it."
                          : "The best of the runs on " + (page.choice ? page.choice.title : "") + " for each goal. Clean runs are preferred."
                }
                Repeater {
                    model: profilesCard.profiles
                    ColumnLayout {
                        id: profileBox
                        Layout.fillWidth: true; spacing: 2; Layout.topMargin: 4
                        readonly property var info: modelData
                        readonly property var target: page.run(info.run)
                        RowLayout {
                            spacing: 8
                            Label { text: profileBox.info.title; font.pixelSize: Look.px(13); font.weight: Font.DemiBold }
                            Label {
                                font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                                text: "Run of " + page.when(profileBox.info.started) + (profileBox.target && profileBox.target.note ? " · " + profileBox.target.note : "")
                            }
                            Label { visible: profileBox.info.noisy; text: "⚠ noisy"; font.pixelSize: Look.px(11); color: page.tones.amber }
                            Button { text: "Show Run"; flat: true; font.pixelSize: Look.px(11); onClicked: { page.picked = [profileBox.info.run]; page.compare() } }
                        }
                        Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: 0.8; text: profileBox.info.why }
                        Label {
                            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); font.family: "monospace"
                            visible: profileBox.info.recipe !== undefined && profileBox.info.recipe !== null
                            text: !profileBox.info.recipe ? "" : profileBox.info.recipe.length === 0 ? "The server is set this way now."
                                  : profileBox.info.recipe.map(function (c) { return "Set " + c.title + " to " + c.after + (Format.has(c.before) ? " (now " + c.before + ")" : "") }).join("\n")
                        }
                    }
                }
            }
        }

        // Two runs side by side.
        Card {
            Layout.fillWidth: true
            visible: page.comparison !== null
            ColumnLayout {
                width: parent.width; spacing: 8
                Label { text: "A Against B"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(13)
                    text: page.comparison ? page.comparison.headline : ""
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                    readonly property var b: page.comparison ? page.run(page.comparison.b) : null
                    visible: b !== null && !!b.note
                    text: b && b.note ? "B's note: " + b.note : ""
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    visible: page.comparison !== null && (page.comparison.changes || []).length > 0
                    text: page.comparison ? "Settings from A to B: " + (page.comparison.changes || []).map(page.changeText).join("; ") : ""
                }
                Repeater {
                    model: page.comparison ? page.comparison.warnings : []
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.amber; text: "⚠ " + modelData }
                }
                Repeater {
                    model: {
                        var tests = []
                        var rows = page.comparison ? page.comparison.rows : []
                        for (var i = 0; i < rows.length; i++) if (tests.indexOf(rows[i].testTitle) < 0) tests.push(rows[i].testTitle)
                        return tests
                    }
                    ColumnLayout {
                        id: group
                        Layout.fillWidth: true; Layout.topMargin: 6; spacing: 4
                        readonly property string test: modelData
                        Label { text: group.test; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                        Repeater {
                            model: (page.comparison ? page.comparison.rows : []).filter(function (row) { return row.testTitle === group.test })
                            RowLayout {
                                Layout.fillWidth: true; spacing: 12
                                Label { text: modelData.title; font.pixelSize: Look.px(12); Layout.preferredWidth: 220; elide: Text.ElideRight }
                                Label {
                                    text: page.value(modelData.a, modelData.unit); font.pixelSize: Look.px(12); font.family: "monospace"
                                    Layout.preferredWidth: 120; horizontalAlignment: Text.AlignRight
                                    ToolTip.visible: aHover.hovered && Format.has(modelData.aLow)
                                    ToolTip.text: "A's repeats: " + page.value(modelData.aLow, modelData.unit) + " – " + page.value(modelData.aHigh, modelData.unit)
                                    HoverHandler { id: aHover }
                                }
                                Label {
                                    text: page.value(modelData.b, modelData.unit); font.pixelSize: Look.px(12); font.family: "monospace"
                                    Layout.preferredWidth: 120; horizontalAlignment: Text.AlignRight
                                    ToolTip.visible: bHover.hovered && Format.has(modelData.bLow)
                                    ToolTip.text: "B's repeats: " + page.value(modelData.bLow, modelData.unit) + " – " + page.value(modelData.bHigh, modelData.unit)
                                    HoverHandler { id: bHover }
                                }
                                Label {
                                    Layout.fillWidth: true; font.pixelSize: Look.px(12)
                                    text: page.verdictText(modelData); color: page.verdictColors[modelData.verdict]
                                }
                                Label { text: modelData.grade; font.pixelSize: Look.px(11); opacity: Look.dim(0.5) }
                            }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5); Layout.topMargin: 6
                    text: "Medians of the repeats. A gap no wider than the two runs' own spread (hover a figure for it), or under 3%, is no real difference. Energy is what the machine's power meter covers (the chip on a Mac; CPU packages and GPU cards on Linux) above its idle before the run."
                }
            }
        }

        // One run's figures, with their spread.
        Card {
            id: runCard
            Layout.fillWidth: true
            visible: page.picked.length === 1 && page.run(page.picked[0]) !== null
            readonly property var shown: page.picked.length === 1 ? page.run(page.picked[0]) : null
            ColumnLayout {
                width: parent.width; spacing: 8
                Label { text: "Run Figures"; font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                    readonly property var shown: runCard.shown
                    text: shown ? shown.model + " on " + shown.engine + ", " + shown.repeats + " repeats per test. " + (shown.shape.note || "")
                          + (Format.has(shown.idleWatts) ? " Idle draw " + Math.round(shown.idleWatts) + " W." : "") : ""
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    visible: runCard.shown !== null && (runCard.shown.settings || []).length > 0
                    text: runCard.shown ? "Settings: " + (runCard.shown.settings || []).map(page.settingText).join("  ·  ") : ""
                }
                ColumnLayout {
                    id: recipeBox
                    Layout.fillWidth: true; spacing: 2
                    readonly property var recipe: runCard.shown && page.lab && page.lab.recipes ? page.lab.recipes[runCard.shown.id] : undefined
                    visible: recipe !== undefined
                    Label { text: "To Get Back Here"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; Layout.topMargin: 4 }
                    Label {
                        visible: recipeBox.recipe !== undefined && recipeBox.recipe.length === 0
                        font.pixelSize: Look.px(12); opacity: Look.dim(0.7); text: "The server is set as it was for this run."
                    }
                    Repeater {
                        model: recipeBox.recipe || []
                        Label {
                            font.pixelSize: Look.px(12); font.family: "monospace"
                            text: "Set " + modelData.title + " to " + modelData.after + (Format.has(modelData.before) ? " (now " + modelData.before + ")" : " (now unknown)")
                                  + (modelData.source === "stated" ? "  · as you said" : "")
                        }
                    }
                }
                Repeater {
                    model: runCard.shown ? runCard.shown.results : []
                    ColumnLayout {
                        id: result
                        Layout.fillWidth: true; Layout.topMargin: 6; spacing: 4
                        readonly property var info: modelData
                        Label { text: result.info.title || ""; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                        Label {
                            visible: !!result.info.problem; color: page.tones.red; font.pixelSize: Look.px(12); Layout.fillWidth: true; wrapMode: Text.Wrap
                            text: result.info.problem || ""
                        }
                        Repeater {
                            model: result.info.figures
                            RowLayout {
                                Layout.fillWidth: true; spacing: 12
                                Label { text: modelData.title; font.pixelSize: Look.px(12); Layout.preferredWidth: 220 }
                                Label { text: page.value(modelData.median, modelData.unit); font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 120; horizontalAlignment: Text.AlignRight }
                                Label { text: page.spread(modelData); font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.fillWidth: true }
                                Label { text: modelData.grade; font.pixelSize: Look.px(11); opacity: Look.dim(0.5) }
                            }
                        }
                    }
                }
            }
        }
    }
}
