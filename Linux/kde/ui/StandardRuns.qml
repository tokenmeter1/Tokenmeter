import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Standard runs (App/Bench*.swift, `GET /bench`): a versioned recipe run the same way on any installation, with
// prompts fitted to the model's own tokenizer, answers held to their length, and repeats until the figures settle.
// Start When Quiet waits for the machine to settle; Run Anyway starts now and keeps the result as Unofficial.
// Every run is kept: open one to review it, export its card as a PNG, save its signed result file, add a note,
// pick two to compare, or delete it. The same as the Mac app's StandardRunsView.
ColumnLayout {
    id: section
    property Backend backend
    property var tones: Format.darkTones
    property bool active: false
    property var bench: null
    property string server: ""
    property string recipe: "core-v2"
    property string error: ""
    // The run open for review (`GET /bench/run`), and up to two picked to compare, the earlier first.
    property string openId: ""
    property var detail: null
    property var picked: []
    property var comparison: null
    property string saved: ""
    readonly property var helper: typeof sharePicture !== "undefined" ? sharePicture : null
    // Says when the Lab's own batch test can't start because a standard run is going.
    readonly property bool running: bench !== null && !!bench.progress
    // A run going here or on the member picked: the page asks often.
    readonly property bool busy: running || (member !== null && !!member.state.progress)
    signal changed()

    spacing: 14

    // Where a run starts from: "" for this Tokenmeter, else a mesh member's id (`elsewhere` in GET /bench). A
    // member runs it against its own servers, so the times don't include a trip from here.
    property string from: ""
    readonly property var members: bench ? (bench.elsewhere || []).filter(function (m) { return !!m.state }) : []
    readonly property var member: {
        for (var i = 0; i < members.length; i++) if (members[i].id === from) return members[i]
        return null
    }
    readonly property var origin: member ? member.state : bench
    // This machine's runs and the other members', newest first; theirs carry the member (`_member`, `_machine`).
    readonly property var runs: {
        var all = (bench ? bench.runs || [] : []).slice()
        members.forEach(function (m) {
            (m.state.runs || []).forEach(function (r) {
                var copy = Object.assign({}, r); copy._member = m.id; copy._machine = m.name
                copy._why = (m.state.unofficial || {})[r.id] || []
                all.push(copy)
            })
        })
        return all.sort(function (a, b) { return new Date(b.started) - new Date(a.started) })
    }
    readonly property var servers: origin ? origin.servers || [] : []
    readonly property var progress: origin ? origin.progress || null : null
    readonly property string memberProblem: member && member.problem ? member.problem : ""
    // A server on another machine of the mesh that is itself a member: the run is better started there.
    readonly property var suggested: {
        if (from !== "" || !choice || !choice.machine) return null
        for (var i = 0; i < members.length; i++) if (members[i].name === choice.machine) return members[i]
        return null
    }
    readonly property var choice: {
        for (var i = 0; i < servers.length; i++) if (servers[i].id === server) return servers[i]
        return servers.length > 0 ? servers[0] : null
    }
    readonly property var recipeInfo: {
        var list = bench ? bench.recipes || [] : []
        for (var i = 0; i < list.length; i++) if (list[i].id === recipe) return list[i]
        return list.length > 0 ? list[0] : null
    }

    function load() {
        backend.get("/bench", function (answer) {
            var wasRunning = section.running
            section.bench = answer
            var ids = (answer.runs || []).map(function (r) { return r.id })
            var kept = section.picked.filter(function (id) { return ids.indexOf(id) >= 0 })
            if (kept.length !== section.picked.length) { section.picked = kept; section.compare() }
            ids = section.runs.map(function (r) { return r.id })
            if (section.openId !== "" && ids.indexOf(section.openId) < 0) { section.openId = ""; section.detail = null }
            // A run just finished: open it.
            if (wasRunning && !answer.progress && ids.length > 0) section.open(ids[0])
            if (wasRunning !== !!answer.progress) section.changed()
        })
    }
    function start(anyway) {
        if (!choice) return
        error = ""
        backend.send("POST", "/bench/run", { server: choice.id, recipe: recipe, anyway: anyway, note: noteField.text, from: from }, function (problem, answer) {
            section.error = problem
            if (!problem) { noteField.text = ""; section.bench = answer; section.changed() }
        })
    }
    function stop() { backend.send("POST", "/bench/cancel", { from: from }, function () { section.load() }) }
    function open(id) {
        if (openId === id) { openId = ""; detail = null; return }
        openId = id; detail = null; saved = ""
        // Another member's run: reviewed from what it shares; its samples and signature stay there.
        var run = find(id)
        if (run && run._member) { detail = { run: run, signature: "elsewhere", official: run._why.length === 0, unofficialBecause: run._why }; return }
        backend.get("/bench/run?id=" + encodeURIComponent(id), function (answer) { if (section.openId === id) section.detail = answer })
    }
    function remove(id) {
        backend.send("DELETE", "/bench/run?id=" + encodeURIComponent(id), "", function (problem, answer) {
            if (!problem) { section.bench = answer; if (section.openId === id) { section.openId = ""; section.detail = null } }
            section.load()
        })
    }
    function setNote(id, note) {
        backend.send("POST", "/bench/note", { id: id, note: note }, function (problem, answer) { if (!problem) section.bench = answer })
    }
    function saveFile(run) {
        saved = ""
        backend.get("/bench/file?id=" + encodeURIComponent(run.id), function (file) {
            if (!section.helper) { section.saved = "Saving needs the Tokenmeter window. Use tokenmeter bench export instead."; return }
            var path = section.helper.saveText(JSON.stringify(file, null, 2), "tokenmeter-" + run.recipe + "-" + run.started.slice(0, 10) + ".tmbench")
            section.saved = path ? "Saved to " + path : "The file couldn't be saved."
        })
    }
    function toggle(id) {
        var list = picked.slice()
        var at = list.indexOf(id)
        if (at >= 0) list.splice(at, 1)
        else { list.push(id); if (list.length > 2) list.shift() }
        list.sort(function (x, y) { return new Date(find(x).started) - new Date(find(y).started) })
        picked = list
        compare()
    }
    function compare() {
        if (picked.length !== 2) { comparison = null; return }
        var a = picked[1], b = picked[0]
        backend.get("/bench/compare?a=" + encodeURIComponent(a) + "&b=" + encodeURIComponent(b),
                    function (answer) { if (section.picked[1] === a && section.picked[0] === b) section.comparison = answer })
    }
    function find(id) {
        for (var i = 0; i < runs.length; i++) if (runs[i].id === id) return runs[i]
        return null
    }

    onActiveChanged: if (active) load()
    Component.onCompleted: load()
    Timer { interval: section.busy ? 1500 : 20000; running: section.active; repeat: true; onTriggered: section.load() }

    function value(number, unit) {
        if (!Format.has(number)) return "—"
        if (unit === "s") return number < 1 ? Math.round(number * 1000) + " ms" : number.toFixed(number < 10 ? 2 : 1) + " s"
        if (unit === "tok/s") return (number < 100 ? number.toFixed(1) : Number(Math.round(number)).toLocaleString(Qt.locale("en_US"), "f", 0)) + " tok/s"
        if (unit === "%") return Math.round(number) + "%"
        if (unit === "J") return (number < 1 ? number.toFixed(3) : number < 10 ? number.toFixed(1) : Math.round(number)) + " J"
        if (unit === "W") return Math.round(number) + " W"
        return number.toFixed(1) + " " + unit
    }
    function when(iso) {
        var d = new Date(iso), now = new Date()
        function two(n) { return (n < 10 ? "0" : "") + n }
        return (d.toDateString() === now.toDateString() ? "Today" : d.toLocaleDateString(Qt.locale(), "d MMM")) + " " + two(d.getHours()) + ":" + two(d.getMinutes())
    }
    function figure(run, slot, key) {
        var result = (run.results || []).filter(function (r) { return slotOf(r) === slot })[0]
        return result ? (result.figures || []).filter(function (f) { return f.key === key })[0] || null : null
    }
    function slotOf(result) { return result.test === "atOnce" ? "atOnce-" + (result.count || 2) : result.test }
    function headline(run) {
        if (run.recipe.indexOf("saturation-") === 0) {
            var best = null
            ;(run.results || []).forEach(function (r) {
                (r.figures || []).forEach(function (f) { if (f.key === "throughput" && (!best || f.median > best.f.median)) best = { f: f, r: r } })
            })
            return best ? value(best.f.median, "tok/s") + " at " + (best.r.count || 2) + " at once" : ""
        }
        var replies = (run.results || []).filter(function (r) { return r.test === "reply" })
        var write = figure(run, "reply", "writeSpeed") || (replies.length ? (replies[0].figures || []).filter(function (f) { return f.key === "writeSpeed" })[0] || null : null)
        var first = figure(run, "short", "firstToken")
        return (first ? value(first.median, "s") + " first token" : "") + (first && write ? " · " : "") + (write ? value(write.median, "tok/s") : "")
    }
    function official(run) {
        if (run.stopped || run.anyway || (run.during || []).length > 0) return false
        if ((run.gate || []).some(function (c) { return !c.ok })) return false
        if ((run.sizes || []).some(function (s) { return !s.fits })) return false
        return (run.results || []).length > 0 && run.results.every(function (r) { return (r.figures || []).length > 0 })
    }
    readonly property var matchTitles: ({ exact: "Same setup", sameModel: "Same model, different setup", differentModel: "Different models",
                                          differentRecipe: "Different recipes" })
    readonly property var phaseTitles: ({ waiting: "Waiting for a quiet machine", fitting: "Fitting the prompts to the tokenizer", warming: "Warming up",
                                          steady: "Holding steady load", running: "Running" })

    // The panel: pick, start, watch.
    Card {
        objectName: "figure:lab.standard"
        Layout.fillWidth: true
        accent: section.running ? section.tones.blue : "transparent"
        ColumnLayout {
            width: parent.width; spacing: 10
            RowLayout {
                Layout.fillWidth: true
                Label { text: "Standard Runs"; font.bold: true; Layout.fillWidth: true }
                Label {
                    text: section.recipeInfo ? section.recipeInfo.label + " · " + section.recipeInfo.minutes : ""
                    font.pixelSize: Look.px(11); font.family: "monospace"; opacity: Look.dim(0.55)
                }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                text: "The same recipe on any machine: prompts fitted to the model's own tokenizer, answers held to their length, and repeats until the figures settle. A run on a quiet machine is stamped Standard; anything else is kept as Unofficial."
            }
            GridLayout {
                Layout.fillWidth: true
                visible: section.progress === null && section.choice !== null
                columns: 2; columnSpacing: 14; rowSpacing: 8
                Label { text: "Recipe"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                ComboBox {
                    Layout.fillWidth: true
                    model: section.bench ? section.bench.recipes || [] : []
                    textRole: "label"
                    currentIndex: Math.max(0, (section.bench ? section.bench.recipes || [] : []).findIndex(function (r) { return r.id === section.recipe }))
                    onActivated: function (index) { section.recipe = section.bench.recipes[index].id }
                    ToolTip.visible: hovered && section.recipeInfo !== null; ToolTip.delay: 500
                    ToolTip.text: section.recipeInfo ? section.recipeInfo.purpose : ""
                }
                Label { text: "Server"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                ComboBox {
                    Layout.fillWidth: true
                    model: section.servers
                    textRole: "title"
                    currentIndex: Math.max(0, section.servers.findIndex(function (s) { return section.choice && s.id === section.choice.id }))
                    onActivated: function (index) { section.server = section.servers[index].id }
                }
                Label { text: "Run from"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                RowLayout {
                    Layout.fillWidth: true; spacing: 8
                    ComboBox {
                        Layout.preferredWidth: 220
                        model: [{ id: "", name: "This Tokenmeter" }].concat(section.members.map(function (m) { return { id: m.id, name: m.name } }))
                        textRole: "name"
                        currentIndex: Math.max(0, model.findIndex(function (m) { return m.id === section.from }))
                        onActivated: function (index) { section.from = model[index].id; section.server = "" }
                        ToolTip.visible: hovered; ToolTip.delay: 500
                        ToolTip.text: "Start it from another machine of the mesh, against that machine's servers. It is kept there."
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        color: section.choice && section.choice.overNetwork ? section.tones.amber : palette.text
                        text: section.choice && section.choice.overNetwork ? "Over the network: times include the trip." : ""
                    }
                    Button {
                        visible: section.suggested !== null
                        text: section.suggested ? "Run From " + section.suggested.name : ""
                        font.pixelSize: Look.px(11)
                        onClicked: { var model = section.choice.model; section.from = section.suggested.id
                                     var list = section.servers; for (var i = 0; i < list.length; i++) if (list[i].model === model) { section.server = list[i].id; break } }
                        ToolTip.visible: hovered; ToolTip.text: "Started on the engine's own machine, the times don't include the trip from here"
                    }
                }
                Label { text: "Answers"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.8)
                    text: section.choice && section.choice.stop === "enforced" ? "Held to their length by the engine"
                          : "Asked for; a request that writes less than 95% of its answer is left out"
                }
                Label { text: "Note"; font.pixelSize: Look.px(12); opacity: Look.dim(0.6) }
                TextField { id: noteField; Layout.fillWidth: true; placeholderText: "Anything to remember about this run (optional)" }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                visible: !section.running && (section.bench && section.bench.references || []).length > 0
                text: "For results anyone can match exactly, run one of the reference models: " + (section.bench && section.bench.references || []).join("; ") + "."
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                visible: section.bench !== null && section.servers.length === 0 && !section.running
                text: "No server with a model loaded is up on this computer. Start one, or add one under Engines."
            }
            RowLayout {
                Layout.fillWidth: true
                visible: section.progress === null
                Button {
                    text: "Start When Quiet"; highlighted: true; enabled: section.choice !== null; onClicked: section.start(false)
                    ToolTip.visible: hovered; ToolTip.delay: 500
                    ToolTip.text: "Waits up to 10 minutes for the machine to settle: plugged in, cool, memory free, other programs quiet and the server idle"
                }
                Button {
                    text: "Run Anyway"; enabled: section.choice !== null; onClicked: section.start(true)
                    ToolTip.visible: hovered; ToolTip.delay: 500
                    ToolTip.text: "Starts now. The result is kept as Unofficial and never stamped"
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    color: section.error ? section.tones.red : section.tones.amber
                    text: section.error || section.memberProblem || (section.origin && section.origin.problem ? section.origin.problem : "")
                }
            }
            // Going now: the phase, the step, the checks while waiting.
            ColumnLayout {
                Layout.fillWidth: true; spacing: 6
                visible: section.progress !== null
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(13)
                    text: section.progress ? (section.member ? "On " + section.member.name + ". " : "") + (section.phaseTitles[section.progress.phase] || section.progress.phase) + ": " + section.progress.model
                          + " on " + section.progress.engine + (section.progress.step ? " · " + section.progress.step : "") : ""
                }
                RowLayout {
                    Layout.fillWidth: true
                    ProgressBar {
                        Layout.fillWidth: true
                        indeterminate: section.progress !== null && section.progress.phase === "waiting"
                        from: 0; to: section.progress ? Math.max(1, section.progress.total) : 1; value: section.progress ? section.progress.done : 0
                    }
                    Button { text: "Stop"; onClicked: section.stop() }
                }
                Repeater {
                    model: section.progress && section.progress.phase === "waiting" ? section.progress.checks || [] : []
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        color: modelData.ok ? section.tones.green : section.tones.amber
                        text: (modelData.ok ? "✓ " : "… ") + modelData.title + (modelData.detail ? ": " + modelData.detail : "")
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                    visible: section.progress !== null && section.progress.phase === "waiting"
                    text: "Stop it and choose Run Anyway to start now; the result is then Unofficial."
                }
            }
        }
    }

    // Every run kept here, newest first.
    Card {
        objectName: "figure:lab.standardRuns"
        Layout.fillWidth: true
        ColumnLayout {
            width: parent.width; spacing: 6
            RowLayout {
                Layout.fillWidth: true
                Label { text: "Standard Run History"; font.bold: true }
                Item { Layout.fillWidth: true }
                Label { text: "Open one to review it; tick two to compare."; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); visible: section.runs.length > 0 }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.6)
                visible: section.runs.length === 0
                text: "No standard runs yet. Every run is kept here, stamped or not, so you can come back to it."
            }
            Repeater {
                model: section.runs
                ColumnLayout {
                    id: entry
                    Layout.fillWidth: true; spacing: 0
                    readonly property bool stamped: modelData._member ? modelData._why.length === 0 : section.official(modelData)
                    readonly property bool isOpen: section.openId === modelData.id
                    readonly property int slot: section.picked.indexOf(modelData.id)
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 34; radius: 6
                        color: entry.isOpen ? Qt.rgba(palette.highlight.r, palette.highlight.g, palette.highlight.b, 0.18)
                             : rowHover.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.05) : "transparent"
                        HoverHandler { id: rowHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: section.open(modelData.id) }
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 12
                            CheckBox {
                                Layout.preferredWidth: 24
                                checked: entry.slot >= 0
                                onClicked: section.toggle(modelData.id)
                                ToolTip.visible: hovered; ToolTip.delay: 500; ToolTip.text: "Compare with another run"
                            }
                            Rectangle {
                                implicitWidth: stampLabel.implicitWidth + 14; implicitHeight: 18; radius: 9
                                color: entry.stamped ? section.tones.green : section.tones.amber
                                Label { id: stampLabel; anchors.centerIn: parent; text: entry.stamped ? "Standard" : "Unofficial"; font.pixelSize: Look.px(10); font.bold: true; color: section.tones.onTone }
                            }
                            Label { text: section.when(modelData.started); font.pixelSize: Look.px(12); Layout.preferredWidth: 96 }
                            Label {
                                Layout.preferredWidth: 220; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                                text: modelData.model + " · " + modelData.engine + (modelData._machine ? " · on " + modelData._machine : "")
                                    + (modelData.ranFrom ? " · from " + modelData.ranFrom : "")
                            }
                            Label {
                                Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                                text: modelData.stopped ? "Stopped part way" + (modelData.note ? " · " + modelData.note : "") : (modelData.note || modelData.recipe)
                                opacity: modelData.note || modelData.stopped ? 1 : 0.5
                            }
                            Label {
                                Layout.preferredWidth: 210; horizontalAlignment: Text.AlignRight; font.pixelSize: Look.px(12); font.family: "monospace"
                                text: section.headline(modelData)
                            }
                        }
                    }
                    Loader {
                        Layout.fillWidth: true
                        active: entry.isOpen
                        visible: active
                        sourceComponent: review
                    }
                }
            }
        }
    }

    // Two runs side by side: the newer is A.
    Card {
        objectName: "figure:lab.standardCompare"
        Layout.fillWidth: true
        visible: section.comparison !== null
        ColumnLayout {
            width: parent.width; spacing: 8
            readonly property var c: section.comparison || ({ rows: [], setup: [] })
            readonly property var a: section.comparison ? section.find(section.comparison.a) : null
            readonly property var b: section.comparison ? section.find(section.comparison.b) : null
            Label { text: "Compare: " + (section.matchTitles[parent.c.match] || ""); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                text: (parent.a ? "A: " + section.when(parent.a.started) + " · " + parent.a.model : "") + (parent.b ? "   B: " + section.when(parent.b.started) + " · " + parent.b.model : "")
                      + (parent.c.sentence ? "\n" + parent.c.sentence : "")
            }
            RowLayout {
                Layout.fillWidth: true; spacing: 14
                visible: parent.c.rows.length > 0
                Label { text: "Test"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 150 }
                Label { text: "Figure"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.fillWidth: true }
                Label { text: "A"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 100; horizontalAlignment: Text.AlignRight }
                Label { text: "B"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 100; horizontalAlignment: Text.AlignRight }
                Label { text: "A is"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.preferredWidth: 130; horizontalAlignment: Text.AlignRight }
            }
            Repeater {
                model: section.comparison ? section.comparison.rows : []
                RowLayout {
                    Layout.fillWidth: true; spacing: 14
                    Label { text: modelData.test; font.pixelSize: Look.px(12); Layout.preferredWidth: 150; elide: Text.ElideRight }
                    Label { text: modelData.title; font.pixelSize: Look.px(12); Layout.fillWidth: true; elide: Text.ElideRight }
                    Label { text: section.value(modelData.a, modelData.unit); font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 100; horizontalAlignment: Text.AlignRight }
                    Label { text: section.value(modelData.b, modelData.unit); font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 100; horizontalAlignment: Text.AlignRight }
                    Label {
                        text: modelData.words; font.pixelSize: Look.px(12); Layout.preferredWidth: 130; horizontalAlignment: Text.AlignRight
                        color: modelData.side === "better" ? section.tones.green : modelData.side === "worse" ? section.tones.red : palette.text
                    }
                }
            }
            Label { text: "Setup"; font.bold: true; font.pixelSize: Look.px(12); topPadding: 6; visible: (section.comparison ? section.comparison.setup : []).length > 0 }
            Repeater {
                model: section.comparison ? section.comparison.setup : []
                RowLayout {
                    Layout.fillWidth: true; spacing: 14
                    Label { text: modelData.same; font.pixelSize: Look.px(12); font.family: "monospace"; Layout.preferredWidth: 16; color: modelData.same === "=" ? section.tones.green : section.tones.amber }
                    Label { text: modelData.title; font.pixelSize: Look.px(12); opacity: Look.dim(0.7); Layout.preferredWidth: 150 }
                    Label { text: modelData.mine || "—"; font.pixelSize: Look.px(12); Layout.fillWidth: true; elide: Text.ElideRight }
                    Label { text: modelData.theirs || "—"; font.pixelSize: Look.px(12); Layout.fillWidth: true; elide: Text.ElideRight }
                }
            }
        }
    }

    // One run opened: its stamp and why, each figure with its median, middle half and repeats, what was held the
    // same, the checks before it, its setup, its note, and what can be done with it.
    Component {
        id: review
        ColumnLayout {
            id: rv
            spacing: 8
            readonly property var d: section.detail
            readonly property var run: rv.d ? rv.d.run : null
            Label { visible: !rv.run; text: "Loading…"; opacity: Look.dim(0.55); font.pixelSize: Look.px(12); Layout.leftMargin: 44 }
            ColumnLayout {
                visible: rv.run !== null
                Layout.fillWidth: true; Layout.leftMargin: 44; Layout.rightMargin: 8; Layout.topMargin: 6; Layout.bottomMargin: 12
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true; spacing: 10
                    Label {
                        text: rv.d ? (rv.d.official ? "Standard · " : "Unofficial · ") + rv.run.recipe + " · " + rv.run.recipeHash.slice(0, 4) : ""
                        font.bold: true; color: rv.d && rv.d.official ? section.tones.green : section.tones.amber
                    }
                    Label {
                        text: rv.d ? (rv.d.signature === "valid" ? "✓ Signed by this installation" : rv.d.signature === "changed" ? "⚠ Changed since it was signed"
                              : rv.d.signature === "elsewhere" ? "Signed there" : "Not signed") : ""
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    }
                    Item { Layout.fillWidth: true }
                    ShareButton { visible: !!rv.run && !rv.run._member; text: "Export PNG"; onClicked: section.backend.share("bench", { run: rv.run.id }) }
                    Button { visible: !!rv.run && !rv.run._member; text: "Save Result File"; font.pixelSize: Look.px(11); flat: true; onClicked: section.saveFile(rv.run) }
                    Button { visible: !!rv.run && !rv.run._member; text: "Delete"; font.pixelSize: Look.px(11); flat: true; onClicked: section.remove(rv.run.id) }
                    Label {
                        visible: !!rv.run && !!rv.run._member; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: rv.run && rv.run._machine ? "Kept on " + rv.run._machine + ": export or delete it there" : ""
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    visible: section.saved !== ""
                    text: section.saved
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    visible: !!(rv.run && rv.run.saturated)
                    text: rv.run && rv.run.saturated ? rv.run.saturated : ""
                }
                Repeater {
                    model: rv.d ? rv.d.unofficialBecause : []
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: section.tones.amber; text: "⚠ " + modelData }
                }
                // Figures: median, the middle half on a bar from lowest to highest, repeats.
                Repeater {
                    model: rv.run ? rv.run.results : []
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 2
                        readonly property var result: modelData
                        Label {
                            text: (result.title || result.test) + (result.problem ? " · " + result.problem : "")
                            font.pixelSize: Look.px(12); font.weight: Font.DemiBold; topPadding: 4
                        }
                        Repeater {
                            model: result.figures || []
                            RowLayout {
                                id: figRow
                                Layout.fillWidth: true; spacing: 12
                                readonly property var middle: rv.run.middle ? rv.run.middle[section.slotOf(result) + "." + modelData.key] : null
                                Label { text: modelData.title; font.pixelSize: Look.px(12); opacity: Look.dim(0.75); Layout.preferredWidth: 180; elide: Text.ElideRight }
                                Label {
                                    text: section.value(modelData.median, modelData.unit); font.pixelSize: Look.px(12); font.family: "monospace"
                                    Layout.preferredWidth: 100; horizontalAlignment: Text.AlignRight
                                }
                                // Lowest to highest, the middle half filled, the median a tick.
                                Item {
                                    Layout.preferredWidth: 160; implicitHeight: 12
                                    readonly property real lo: modelData.low
                                    readonly property real span: Math.max(1e-9, modelData.high - modelData.low)
                                    function at(v) { return Math.max(0, Math.min(width, (v - lo) / span * width)) }
                                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 2; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.2) }
                                    Rectangle {
                                        readonly property bool known: !!figRow.middle && figRow.middle.length === 2
                                        visible: known
                                        anchors.verticalCenter: parent.verticalCenter; height: 8; radius: 2
                                        x: known ? parent.at(figRow.middle[0]) : 0
                                        width: known ? Math.max(2, parent.at(figRow.middle[1]) - x) : 0
                                        color: section.tones.blue; opacity: 0.7
                                    }
                                    Rectangle { x: parent.at(modelData.median) - 1; width: 2; height: 12; color: palette.text }
                                    ToolTip.visible: barHover.hovered
                                    ToolTip.text: "Lowest " + section.value(modelData.low, modelData.unit) + ", highest " + section.value(modelData.high, modelData.unit)
                                                  + (figRow.middle ? "; middle half " + section.value(figRow.middle[0], modelData.unit) + " – " + section.value(figRow.middle[1], modelData.unit) : "")
                                    HoverHandler { id: barHover }
                                }
                                Label { text: modelData.count + " repeats"; font.pixelSize: Look.px(11); opacity: Look.dim(0.55); Layout.fillWidth: true }
                            }
                        }
                    }
                }
                Label { text: "Held the same"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; topPadding: 6 }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.8)
                    text: rv.run ? (rv.run.sizes || []).map(function (s) {
                        return s.asked.toLocaleString(Qt.locale("en_US"), "f", 0) + "-token prompt: " + (s.counted == null ? "the engine didn't say how many it counted" : "the model counted " + s.counted.toLocaleString(Qt.locale("en_US"), "f", 0)) + (s.fits ? " ✓" : " ⚠")
                    }).join("\n") + "\nAnswers " + (rv.run.stop === "enforced" ? "held to their length by the engine" : "asked for; short ones left out")
                        + (Object.keys(rv.run.shortAnswers || {}).length > 0 ? " (" + Object.keys(rv.run.shortAnswers).map(function (k) { return rv.run.shortAnswers[k] + " left out of " + k }).join(", ") + ")" : "")
                        + (rv.run.overNetwork ? "\nTimes include the trip over the network" : "") : ""
                }
                Label { text: "Before it ran"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; topPadding: 6; visible: rv.run && (rv.run.gate || []).length > 0 }
                Repeater {
                    model: rv.run ? rv.run.gate || [] : []
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        color: modelData.ok ? palette.text : section.tones.amber; opacity: modelData.ok ? 0.8 : 1
                        text: (modelData.ok ? "✓ " : "⚠ ") + modelData.title + (modelData.detail ? ": " + modelData.detail : "")
                    }
                }
                Label { text: "Setup"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; topPadding: 6 }
                GridLayout {
                    Layout.fillWidth: true; columns: 2; columnSpacing: 14; rowSpacing: 2
                    Repeater {
                        model: rv.run ? rv.run.fingerprint.facts : []
                        Label {
                            Layout.preferredWidth: index % 2 === 0 ? 180 : -1
                            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                            text: modelData.title + ": " + modelData.value + (modelData.grade === "stated" ? " (you said)" : "")
                        }
                    }
                }
                Label { text: "Note"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; topPadding: 6 }
                TextField {
                    Layout.fillWidth: true
                    readOnly: !!rv.run && !!rv.run._member
                    text: rv.run && rv.run.note ? rv.run.note : ""
                    placeholderText: "Anything to remember about this run"
                    onEditingFinished: if (rv.run && text !== (rv.run.note || "")) section.setNote(rv.run.id, text)
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.5)
                    text: rv.run ? "Ran " + new Date(rv.run.started).toLocaleString(Qt.locale(), Locale.ShortFormat) + " with Tokenmeter " + rv.run.tokenmeter
                          + ". The result file holds no machine name, server, note or addresses, and its times are moved to midnight." : ""
                }
            }
        }
    }
}
