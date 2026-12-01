import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Settings the service keeps, in six sections picked from a rail on the left (the same sections, names and order
// as the Mac's buttons, from App/SettingsIndex.swift): General, Alerts, Network, Proxy, Gizmo, About.
// The search field at the top of the rail finds any setting (`GET /settings/search`) and jumps to it. Each change
// is sent to the service at once, which answers with the settings as they now stand. Coding agents have their own
// page (AgentsPage).
Item {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    // Whether this page is the one showing; it reads the settings again each time it is opened.
    property bool active: false

    property var settings: ({})
    // The window's own version (app/AppVersion.js), shown beside the service's: they differ while a window is
    // left open over an update, or when only the service was updated.
    property string windowVersion: ""
    readonly property string serviceVersion: settings.version || updates.version || ""
    readonly property bool versionsDiffer: windowVersion !== "" && serviceVersion !== "" && windowVersion !== serviceVersion
    // Welcome (`GET /setup`), for its switch.
    property var setup: null
    property var proxies: []
    property var mcpProxies: []
    property string mcpProxyProblem: ""
    property var gizmo: null
    property string proxyProblem: ""
    property string phoneProblem: ""
    // What the service said about the last change to a channel (a refusal), shown under Where Alerts Go.
    property string channelProblem: ""
    // The kind of channel being added: "email", "webhook", "pushover" or "gotify".
    property string newChannelKind: "email"
    // The last alerts and what each channel answered (`GET /alerts/log`), newest first.
    property var alertLog: []

    // The section showing, kept between visits.
    readonly property var kept: backend.mock === "" ? backend.keptSettings("Settings", "section") : null
    property string area: kept && kept.section !== "" ? kept.section : "general"
    onAreaChanged: if (kept) kept.section = area
    readonly property var areas: [
        { id: "general", title: "General", glyph: "settings" },
        { id: "alerts", title: "Alerts", glyph: "alerts" },
        { id: "machines", title: "Network", glyph: "machines" },
        { id: "proxy", title: "Proxies", glyph: "proxy" },
        { id: "gizmo", title: "Gizmo", glyph: "gizmo" },
        { id: "about", title: "About", glyph: "about" }
    ]
    readonly property var areaTitle: {
        var found = areas.filter(function (a) { return a.id === page.area })
        return found.length > 0 ? found[0].title : ""
    }
    // What is typed in the search field, and the settings that match it (each with its part, title and section).
    property string query: ""
    property var found: []
    function find(text) {
        query = text.trim()
        if (query === "") { found = []; return }
        var asked = query
        backend.get("/settings/search?q=" + encodeURIComponent(asked), function (answer) {
            if (asked === page.query) page.found = answer.entries || []
        })
    }

    // Opens the section that holds a part ("alerts", "machines", "status", "proxy", "history", "gizmo", "humor",
    // "about", "monitor"… see SettingsIndex), scrolls to its card and lights it up for a moment. "agents" lives on
    // the Agents page, which the window opens itself.
    function reveal(part) {
        for (var i = 0; i < column.children.length; i++) {
            var section = column.children[i]
            if (section.part !== part && (section.also || []).indexOf(part) < 0) continue
            search.text = ""
            page.area = section.area
            // Once the section's cards are laid out.
            flash.target = section
            revealLater.restart()
            return
        }
    }
    Timer {
        id: revealLater
        interval: 60
        onTriggered: {
            var section = flash.target
            flick.contentY = Math.max(0, Math.min(section.y + column.y - 16, flick.contentHeight - flick.height))
            flash.restart()
        }
    }
    SequentialAnimation {
        id: flash
        property var target: null
        ColorAnimation { target: flash.target; property: "border.color"; to: Format.room.accent; duration: 150 }
        PauseAnimation { duration: 900 }
        ColorAnimation { target: flash.target; property: "border.color"; to: Format.room.line; duration: 400 }
    }

    // Updates: how this machine and its mesh stand to the latest version, and the mesh's update settings.
    property var updates: ({})
    readonly property string updateState: updates.state || ""
    readonly property bool updateBusy: updateState === "checking" || updateState === "downloading" || updateState === "installing"
    function loadUpdates() { backend.get("/updates", function (answer) { if (answer) page.updates = answer }) }
    function update(change) {
        backend.send("POST", "/updates", change, function (error, answer) {
            if (answer) page.updates = answer
            else if (error) { var said = JSON.parse(JSON.stringify(page.updates)); said.problem = error; page.updates = said }
            updateTimer.watch()
        })
    }
    // Read again while something is going on, and a while after, for the service starting again and the others.
    property int updateWatch: 0
    Timer {
        id: updateTimer
        interval: 1500; repeat: true
        running: page.active && (page.updateBusy || page.updateWatch > 0)
        onTriggered: { if (page.updateWatch > 0) page.updateWatch -= 1; page.loadUpdates() }
        function watch() { page.updateWatch = 60; page.loadUpdates() }
    }

    // Storage: what is kept on disk, kind by kind (`GET /storage`).
    property var storage: ({})
    property string storageSaid: ""
    readonly property bool exporting: !!storage.export && storage.export.done !== true
    function megabytes(bytes) {
        if (bytes === undefined || bytes === null) return ""
        if (bytes >= 1e9) return (bytes / 1e9).toFixed(1) + " GB"
        if (bytes >= 1e6) return (bytes / 1e6).toFixed(1) + " MB"
        return Math.max(bytes > 0 ? 1 : 0, Math.round(bytes / 1e3)) + " KB"
    }
    function loadStorage() { backend.get("/storage", function (answer) { if (answer) page.storage = answer }) }
    function store(change) {
        page.storageSaid = ""
        backend.send("POST", "/storage", change, function (error, answer) {
            if (answer) page.storage = answer
            else if (error) page.storageSaid = error
        })
    }
    function exportSaid(e) {
        if (!e) return ""
        if (e.problem) return "The export to " + e.path + " failed: " + e.problem
        if (e.done !== true) return "Writing " + e.path + " …"
        return e.kind === "everything"
            ? "The history is copied to " + e.path + " (" + page.megabytes(e.bytes) + "). On the other machine, with its service stopped: tokenmeter storage take <that folder>"
            : e.rows.toLocaleString(Qt.locale("en_US"), "f", 0) + " rows written to " + e.path + " (" + page.megabytes(e.bytes) + ")."
    }
    Timer { interval: 700; repeat: true; running: page.active && page.exporting; onTriggered: page.loadStorage() }

    function load() {
        loadUpdates()
        loadStorage()
        backend.get("/settings", function (answer) { page.settings = answer })
        backend.get("/alerts/log?limit=8", function (answer) { if (answer) page.alertLog = answer.entries || [] })
        backend.get("/alerts/machines", function (answer) { if (answer) page.alertMachines = answer.machines || [] })
        loadRemoteAlerts()
        backend.get("/setup", function (answer) { page.setup = answer })
        backend.get("/proxies", function (answer) { page.proxies = answer.proxies || [] })
        backend.get("/mcp-proxies", function (answer) { page.mcpProxies = answer.proxies || [] })
        backend.get("/gizmo", function (answer) { page.gizmo = answer })
        loadOtlp()
    }
    // The OpenTelemetry export (`GET /otlp`, App/OTLP.swift), and what the service said to the last change.
    property var otlp: ({})
    property string otlpProblem: ""
    function loadOtlp() { backend.get("/otlp", function (answer) { if (answer) page.otlp = answer }) }
    function setOtlp(change) {
        backend.send("POST", "/otlp", change, function (error, answer) {
            page.otlpProblem = error || ""
            if (answer) page.otlp = answer
            else page.loadOtlp()
            otlpCheck.restart()
        })
    }
    onActiveChanged: if (active) load()
    Component.onCompleted: {
        load()
        // `--settings alerts` opens Settings on that section (for screenshots and docs), `--find share` searches.
        var at = Qt.application.arguments.indexOf("--settings")
        if (at >= 0 && at + 1 < Qt.application.arguments.length) page.area = Qt.application.arguments[at + 1]
        at = Qt.application.arguments.indexOf("--find")
        if (at >= 0 && at + 1 < Qt.application.arguments.length) search.text = Qt.application.arguments[at + 1]
    }

    // Asks the window for the Mesh page.
    signal meshRequested()
    // Welcome was switched on or off, for the sidebar.
    signal welcomeShown(bool shown)
    // The address another machine is given: this one's first address on the network, else its name.
    readonly property string sharedAddress: "http://" + ((settings.addresses || []).length > 0 ? settings.addresses[0] : (settings.host || "this-computer"))
                                            + ":" + (settings.statusPort || 7733) + "/status"
    function setSharing(on) {
        backend.send("POST", "/settings", { shareStatus: on }, function (error, answer) { if (answer) page.settings = answer; else page.load() })
    }
    function setHistorySharing(on) {
        backend.send("POST", "/settings", { shareHistory: on }, function (error, answer) { if (answer) page.settings = answer; else page.load() })
    }
    function copy(text) { clipboard.text = text; clipboard.selectAll(); clipboard.copy() }

    // Whose alerts Settings › Alerts shows: "" for this machine, else a member's id; that member's settings,
    // the machines to pick from, and what the last copy to every machine did.
    property string alertMachine: ""
    property var remoteAlerts: ({})
    property var alertMachines: []
    property string remoteProblem: ""
    property bool copying: false
    property string copyResult: ""
    readonly property var alerts: alertMachine === "" ? settings : remoteAlerts
    function loadRemoteAlerts() {
        if (alertMachine === "") return
        backend.send("POST", "/alerts/remote", { machine: alertMachine, action: "get" }, function (error, answer) {
            page.remoteProblem = error
            if (answer) page.remoteAlerts = answer
        })
    }
    // An alert setting ("settings"), a channel ("channels") or a test ("test"), here or on the picked machine.
    function alertPost(kind, change, done) {
        if (alertMachine !== "") {
            backend.send("POST", "/alerts/remote", { machine: alertMachine, action: kind, fields: change }, function (error, answer) {
                if (answer) page.remoteAlerts = answer
                if (done) done(error, answer)
            })
            return
        }
        var path = kind === "settings" ? "/settings" : kind === "channels" ? "/alerts/channels" : "/alerts/test"
        backend.send("POST", path, change, function (error, answer) {
            if (answer && kind !== "test") page.settings = answer
            if (done) done(error, answer)
        })
    }
    // The phone's ntfy topic or token, the rate limit or the heartbeat; a refusal shows under the fields.
    function setPhone(change) {
        alertPost("settings", change, function (error) { page.phoneProblem = error })
    }
    // Adds, changes or removes a channel (POST /alerts/channels); a refusal shows under the channels.
    function setChannel(change, done) {
        alertPost("channels", change, function (error) {
            page.channelProblem = error
            if (done) done(error === "")
        })
    }
    function setAlert(key, on) {
        var change = {}
        change[key] = on
        alertPost("settings", change, function (error, answer) { if (!answer) page.load() })
    }
    function tellGizmo(action, value) {
        backend.send("POST", "/gizmo", { action: action, value: value }, function (error, answer) { if (answer) page.gizmo = answer })
    }

    // An alert's severity as a small outlined word: Critical red, Warning amber, Info blue, Clear green.
    component SeverityTag: Label {
        property string severity: "Warning"
        text: severity
        font.pixelSize: Look.px(11); font.bold: true
        color: severity === "Critical" ? page.tones.red : severity === "Warning" ? page.tones.amber : severity === "Clear" ? page.tones.green : page.tones.blue
        leftPadding: 6; rightPadding: 6; topPadding: 1; bottomPadding: 1
        background: Rectangle { color: "transparent"; radius: 4; border.width: 1; border.color: parent.color }
    }

    // A channel's lowest severity and quiet hours (only Critical alerts go then).
    component ChannelRules: RowLayout {
        property string channel
        property string minSeverity: "info"
        property string quietFrom: ""
        property string quietTo: ""
        spacing: 8
        Label { text: "Lowest"; font.pixelSize: Look.px(12); opacity: Look.dim(0.75) }
        ComboBox {
            model: ["Info", "Warning", "Critical"]
            currentIndex: Math.max(0, ["info", "warning", "critical"].indexOf(minSeverity))
            enabled: backend.connected
            onActivated: page.setChannel({ action: "update", id: channel, minSeverity: ["info", "warning", "critical"][currentIndex] })
        }
        Label { text: "Quiet From"; font.pixelSize: Look.px(12); opacity: Look.dim(0.75) }
        TextField {
            id: quietStart
            implicitWidth: 70; placeholderText: "23:00"; text: quietFrom
            onEditingFinished: if (text.trim() !== quietFrom) page.setChannel({ action: "update", id: channel, quietFrom: text.trim(), quietTo: quietEnd.text.trim() })
        }
        Label { text: "To"; font.pixelSize: Look.px(12); opacity: Look.dim(0.75) }
        TextField {
            id: quietEnd
            implicitWidth: 70; placeholderText: "07:00"; text: quietTo
            onEditingFinished: if (text.trim() !== quietTo) page.setChannel({ action: "update", id: channel, quietFrom: quietStart.text.trim(), quietTo: text.trim() })
        }
        Item { Layout.fillWidth: true }
    }

    component Section: Card {
        property string title
        // Its section of the rail: "general", "alerts", "machines", "proxy", "gizmo" or "about".
        property string area
        // Its name for `reveal` (Welcome, the command palette, the search field): "alerts", "machines"…,
        // and the other settings it holds that search can find ("gizmoReset").
        property string part
        property var also: []
        // False hides it whatever section is showing (Gizmo before its state has come).
        property bool shown: true
        property string note
        default property alias rows: body.data
        Layout.fillWidth: true
        visible: shown && page.query === "" && page.area === area
        Column {
            width: parent.width; spacing: 12
            Label { text: title; font.bold: true }
            Column { id: body; width: parent.width; spacing: 8 }
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: note; visible: note !== "" }
        }
    }

    component Line: RowLayout {
        property string label
        property string value
        width: parent ? parent.width : 0
        Label { text: label; Layout.fillWidth: true }
        Label { text: value; opacity: Look.dim(0.7); visible: value !== "" }
    }

    Dialog {
        id: resetDialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        title: "Reset Gizmo?"
        standardButtons: Dialog.Reset | Dialog.Cancel
        Label {
            width: 360; wrapMode: Text.Wrap
            text: "Rewards are recounted from your usage history and the economy is set again. Your usage isn't touched."
        }
        onReset: { page.tellGizmo("reset", ""); close() }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // The rail: the title, the search field, then the six sections.
        Rectangle {
            Layout.preferredWidth: 230; Layout.fillHeight: true
            color: Format.room.sidebar
            ColumnLayout {
                anchors { fill: parent; topMargin: 24; leftMargin: 14; rightMargin: 14 }
                spacing: 4
                Label { text: "Settings"; font.pixelSize: Look.px(26); font.bold: true; Layout.bottomMargin: 8 }
                TextField {
                    id: search
                    Layout.fillWidth: true; Layout.bottomMargin: 10
                    placeholderText: "Find a setting"
                    onTextChanged: page.find(text)
                    onAccepted: if (page.found.length > 0) page.reveal(page.found[0].part)
                    Keys.onEscapePressed: text = ""
                }
                Repeater {
                    model: page.areas
                    ItemDelegate {
                        id: railRow
                        Layout.fillWidth: true
                        implicitHeight: 32
                        leftPadding: 10
                        highlighted: page.query === "" && page.area === modelData.id
                        onClicked: { search.text = ""; page.area = modelData.id; flick.contentY = 0 }
                        contentItem: RowLayout {
                            spacing: 9
                            SidebarIcon { name: modelData.glyph; color: Format.room.accent }
                            Label {
                                Layout.fillWidth: true; elide: Text.ElideRight; text: modelData.title
                                color: railRow.highlighted ? Format.room.ink : Format.room.soft
                                font.weight: railRow.highlighted ? Font.DemiBold : Font.Normal
                            }
                        }
                        background: Rectangle {
                            radius: 6
                            color: railRow.highlighted ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.1)
                                 : railRow.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.05) : "transparent"
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Format.room.line }
        }

        Flickable {
            id: flick
            Layout.fillWidth: true; Layout.fillHeight: true
            contentWidth: width
            contentHeight: column.height + 48
            clip: true
            ScrollBar.vertical: ScrollBar {}

    ColumnLayout {
        id: column
        x: (flick.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            spacing: 2
            Label { text: page.query !== "" ? "Settings Matching “" + page.query + "”" : page.areaTitle; font.pixelSize: Look.px(22); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: backend.connected ? "Kept by the Tokenmeter service, so they hold whether or not this window is open."
                                        : "The Tokenmeter service isn't running, so settings can't be read or changed."
            }
        }

        // While something is typed: the settings that match, each with its section; one opens its section on it.
        Card {
            Layout.fillWidth: true
            visible: page.query !== ""
            padding: 8
            Column {
                width: parent.width
                Label {
                    visible: page.found.length === 0
                    padding: 12; opacity: Look.dim(0.6)
                    text: backend.connected ? "No setting matches “" + page.query + "”." : "Search needs the Tokenmeter service."
                }
                Repeater {
                    model: page.found
                    ItemDelegate {
                        id: hit
                        width: parent.width
                        onClicked: page.reveal(modelData.part)
                        contentItem: RowLayout {
                            spacing: 10
                            Label { text: modelData.title; Layout.fillWidth: true; elide: Text.ElideRight; color: Format.room.ink }
                            Label { text: modelData.sectionTitle; font.pixelSize: Look.px(11); color: Format.room.muted }
                            Label { text: "›"; color: Format.room.faint }
                        }
                        background: Rectangle {
                            radius: 6
                            color: hit.hovered || (index === 0 && search.activeFocus) ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.07) : "transparent"
                        }
                    }
                }
            }
        }

        Section {
            title: "Welcome"
            area: "general"
            part: "monitor"
            note: page.setup && page.setup.finished && !page.setup.hidden
                  ? "All five steps were done, so Welcome left the sidebar. Switch it on to keep it there anyway."
                  : "The page a new install opens on: what Tokenmeter is for, and the service starting at login, servers, other machines, an agent and alerts, each ticking itself off. It leaves the sidebar once all five are done."
            RowLayout {
                width: parent.width
                Label { text: "Show Welcome"; Layout.fillWidth: true }
                Switch {
                    checked: page.setup !== null && page.setup.shown === true
                    enabled: backend.connected
                    onToggled: backend.send("POST", "/setup", { shown: checked }, function (error, answer) { if (answer) { page.setup = answer; page.welcomeShown(answer.shown === true) } })
                }
            }
        }

        Section {
            title: "Text"
            area: "general"
            part: "text"
            note: "Small, Default or Large text on every page but the Machine Room's drawings. Higher Contrast draws the quieter second lines brighter. Kept by this window, on this computer."
            RowLayout {
                width: parent.width
                Label { text: "Text Size"; Layout.fillWidth: true }
                Repeater {
                    model: [{ value: "small", label: "Small" }, { value: "default", label: "Default" }, { value: "large", label: "Large" }]
                    Button {
                        text: modelData.label
                        checkable: true
                        checked: Look.size === modelData.value
                        onClicked: Look.setSize(modelData.value)
                    }
                }
            }
            RowLayout {
                width: parent.width
                Label { text: "Higher Contrast"; Layout.fillWidth: true }
                Switch { checked: Look.highContrast; onToggled: Look.setHighContrast(checked) }
            }
        }

        Section {
            title: "Storage"
            area: "general"
            part: "history"
            note: "What Tokenmeter keeps on this machine, " + (page.storage.bytes ? page.megabytes(page.storage.bytes) + " in " + page.storage.folder : "in its data folder")
                  + ". Machine history is a point a minute of memory pressure, swap, heat, power and processor use, so a slow request can be set against what the machine was doing. What is older than the days set is deleted within the hour, and setting more days later doesn't bring it back."
            Repeater {
                model: page.storage.kinds || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { text: modelData.title }
                        Label { text: modelData.holds; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); elide: Text.ElideRight; Layout.fillWidth: true }
                    }
                    Label { text: page.megabytes(modelData.bytes); opacity: Look.dim(0.75); horizontalAlignment: Text.AlignRight; Layout.preferredWidth: 80 }
                    // Days that can be set have a box; the others say theirs.
                    SpinBox {
                        visible: !!modelData.setting
                        Layout.preferredWidth: 110
                        from: modelData.least || 1; to: modelData.most || 365
                        value: modelData.days || 0
                        enabled: backend.connected
                        Accessible.name: "Days " + modelData.title + " are kept"
                        onValueModified: {
                            if (modelData.setting === "machineHistoryDays") {
                                backend.send("POST", "/settings", { machineHistoryDays: value }, function (error, answer) { if (answer) page.settings = answer; page.loadStorage() })
                            } else {
                                var keep = {}
                                keep[modelData.setting] = value
                                page.store({ keep: keep })
                            }
                        }
                    }
                    Label {
                        visible: !modelData.setting
                        Layout.preferredWidth: 110; horizontalAlignment: Text.AlignHCenter; opacity: Look.dim(0.6)
                        text: modelData.days ? modelData.days + " days" : "kept"
                    }
                    Label { text: "days"; visible: !!modelData.setting; opacity: Look.dim(0.6); Layout.preferredWidth: 34 }
                    Item { visible: !modelData.setting; Layout.preferredWidth: 34 }
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: "#f0b24a"
                visible: (page.storage.problem || "") !== ""
                text: "The history database couldn't be opened, so what is counted now is gone when the service stops: " + (page.storage.problem || "")
            }
            Repeater {
                model: Object.keys(page.storage.unread || {})
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); color: "#f0b24a"
                    text: modelData + " couldn't be moved into the database and stays where it is: " + page.storage.unread[modelData]
                }
            }
            // The files of before 0.9.0, kept as a safety net after their rows moved into the database.
            RowLayout {
                width: parent.width
                spacing: 10
                visible: !!page.storage.aside && (page.storage.aside.files || []).length > 0
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Set aside when the history moved into the database: " + (page.storage.aside ? (page.storage.aside.files || []).join(", ") + ", " + page.megabytes(page.storage.aside.bytes) : "")
                          + ". Nothing reads them any more; delete them once Performance and Sessions show what they did before."
                }
                Button { text: "Delete Them"; flat: true; onClicked: page.store({ remove: "before-sqlite" }) }
            }
            Label { text: "Export" }
            Flow {
                width: parent.width
                spacing: 8
                Button { text: "Requests (CSV)"; enabled: backend.connected && !page.exporting; onClicked: page.store({ export: { kind: "requests", format: "csv" } }) }
                Button { text: "Requests (JSON)"; enabled: backend.connected && !page.exporting; onClicked: page.store({ export: { kind: "requests", format: "json" } }) }
                Button { text: "Agent Reports (CSV)"; enabled: backend.connected && !page.exporting; onClicked: page.store({ export: { kind: "replies", format: "csv" } }) }
            }
            Label { text: "Move to Another Machine" }
            Flow {
                width: parent.width
                spacing: 8
                Button { text: "Copy the History to a Folder"; enabled: backend.connected && !page.exporting; onClicked: page.store({ export: { kind: "everything" } }) }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "Files go to " + (page.storage.exportsTo || "your Downloads folder") + ". The copy holds the history only: no settings, keys or mesh membership. On the other machine, stop the service and run tokenmeter storage take with the folder."
            }
            Label {
                width: parent.width; wrapMode: Text.WrapAnywhere; font.pixelSize: Look.px(11)
                visible: text !== ""
                color: page.storageSaid !== "" || (page.storage.export && page.storage.export.problem) ? "#f0b24a" : palette.text
                text: page.storageSaid !== "" ? page.storageSaid : page.exportSaid(page.storage.export)
            }
        }

        // Updates of the service, for the whole mesh (`GET /updates`, see Linux/MeshUpdates.swift).
        Section {
            title: "Updates"
            area: "general"
            part: "updates"
            note: "These three settings are the mesh's: changed here, they reach every machine, and with Install It each machine installs a later version when it finds one. Besides where you say, a machine always asks the others of the mesh, so one without a way out gets its update from one that has it. Your own builds and downloaded service packages go in " + (page.updates.folder || "~/.tokenmeter/updates")
                  + ". Updating replaces the service; this window is updated with its own download."
            Line { label: "This Window"; value: page.windowVersion ? "Version " + page.windowVersion : "—" }
            RowLayout {
                width: parent.width
                spacing: 10
                Column {
                    Layout.fillWidth: true
                    spacing: 2
                    Label {
                        text: page.updates.version ? "Service " + page.updates.version + (page.updateState === "current" ? " is the latest version known" : "") : "Asking the service…"
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: page.updateState === "available" ? "Tokenmeter " + page.updates.available + " is available from " + page.updates.from + "."
                            : page.updateState === "downloaded" ? "Tokenmeter " + page.updates.available + " is here, from " + page.updates.from + ", ready to install."
                            : page.updateState === "checking" ? "Looking for a later version…"
                            : page.updateState === "downloading" ? "Fetching Tokenmeter " + page.updates.available + "…"
                            : page.updateState === "installing" ? "Installing Tokenmeter " + page.updates.available + "; the service starts again in a moment…"
                            : page.updates.lastCheck > 0 ? "Last looked " + Format.ago(page.updates.lastCheck) + "." : "Not looked yet."
                    }
                }
                Button { text: "Check Now"; enabled: backend.connected && !page.updateBusy; onClicked: page.update({ check: true }) }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                text: page.updates.problem || page.updates.managed || ""; color: page.tones.red; font.pixelSize: Look.px(12)
            }
            RowLayout {
                width: parent.width
                spacing: 10
                visible: (page.updateState === "available" || page.updateState === "downloaded") && !page.updates.managed
                Item { Layout.fillWidth: true }
                Button { text: "Install on This Machine"; onClicked: page.update({ install: "here" }) }
                Button { text: "Install on Every Machine"; visible: (page.updates.members || []).length > 1; highlighted: true; onClicked: page.update({ install: "all" }) }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                visible: (page.updates.previous || "") !== "" && !page.updateBusy
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Tokenmeter " + page.updates.previous + " ran here before and is kept. Going back doesn't install the later one again by itself."
                }
                Button { text: "Go Back to " + page.updates.previous; flat: true; onClicked: page.update({ back: true }) }
            }
            // How the machines of the mesh stand.
            Repeater {
                model: (page.updates.members || []).length > 1 ? page.updates.members : []
                RowLayout {
                    width: parent.width
                    spacing: 8
                    Rectangle {
                        Layout.preferredWidth: 7; Layout.preferredHeight: 7; radius: 3.5; Layout.leftMargin: 2
                        color: modelData.standing === "older" ? page.tones.amber : page.tones.green
                    }
                    Label { text: modelData.name + (modelData.me ? "  (this machine)" : ""); elide: Text.ElideRight; Layout.maximumWidth: 260 }
                    Label {
                        Layout.fillWidth: true; horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: [modelData.version, modelData.phase !== "idle" ? modelData.phase : "", modelData.problem].filter(function (t) { return t }).join("  ·  ")
                    }
                }
            }
            RowLayout {
                width: parent.width
                visible: (page.updates.members || []).some(function (m) { return m.standing === "older" && !m.me }) && page.updateState === "current"
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Some machines run an earlier version than this one."
                }
                Button { text: "Update the Others"; onClicked: page.update({ install: "all" }) }
            }
            Repeater {
                model: [
                    { label: "Look for Updates", key: "updateCheck", now: page.updates.check,
                      choices: [{ value: "off", label: "Never" }, { value: "daily", label: "Every Day" }, { value: "twoDays", label: "Every Two Days" }] },
                    { label: "Look In", key: "updateSource", now: page.updates.source,
                      choices: [{ value: "releases", label: "Releases" }, { value: "folder", label: "Updates Folder" }, { value: "both", label: "Both" }] },
                    { label: "When One Is Found", key: "updateAction", now: page.updates.action,
                      choices: [{ value: "tell", label: "Tell Me" }, { value: "download", label: "Download and Tell Me" }, { value: "install", label: "Install It" }] }
                ]
                RowLayout {
                    id: choice
                    width: parent.width
                    readonly property var setting: modelData
                    Label { text: choice.setting.label; Layout.fillWidth: true }
                    Repeater {
                        model: choice.setting.choices
                        Button {
                            text: modelData.label
                            checkable: true
                            checked: choice.setting.now === modelData.value
                            enabled: backend.connected
                            onClicked: { var change = {}; change[choice.setting.key] = modelData.value; page.update(change) }
                        }
                    }
                }
            }
        }

        Section {
            title: "Alerts"
            area: "alerts"
            part: "alerts"
            also: ["rate", "phone", "channels", "heartbeat", "everyMachine"]
            note: "Tokenmeter sends a desktop notification when this happens, and the all clear once it has eased. A server counts as stopped once it has been up for 30 seconds and then silent for 10; swap counts as growing when it gains 1 GB within a minute. A machine runs hot at 95 °C (CPU) or 90 °C (GPU), or when it throttles; a disk is nearly full under 5% or 10 GB free. Insights notifies once per finding (also the worth-knowing ones at Aggressive sensitivity), and a forecast only once at least 3 of its kind have been scored and 60% of them held."
                  + (page.alerts.notifications === false ? " This desktop has no notify-send command (the libnotify tools), so alerts are only written to the service's log until it is installed." : "")
            // Settings For: this machine or another member of the mesh; its alerts are read and changed through
            // this machine's service (POST /alerts/remote), sealed between the two.
            RowLayout {
                width: parent.width
                spacing: 8
                visible: page.alertMachines.length > 1
                Label { text: "Settings For" }
                ComboBox {
                    id: alertMachinePicker
                    Layout.fillWidth: true
                    model: page.alertMachines.map(function (m) { return m.name + (m.here ? " (this machine)" : m.reachable ? "" : " (not answering)") })
                    currentIndex: Math.max(0, page.alertMachines.findIndex(function (m) { return (m.here ? "" : m.id) === page.alertMachine }))
                    onActivated: {
                        var m = page.alertMachines[currentIndex]
                        page.alertMachine = m.here ? "" : m.id
                        page.remoteAlerts = ({})
                        page.remoteProblem = ""
                        page.loadRemoteAlerts()
                    }
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                visible: page.alertMachines.length > 1
                text: page.remoteProblem !== "" ? page.remoteProblem
                    : page.alertMachine !== "" ? "These are " + (page.alerts.machine || "that machine") + "'s alerts, kept by its own service. Its recent alerts are on that machine."
                    : page.copyResult !== "" ? page.copyResult
                    : "Use These Channels on Every Machine copies this machine's channels, ntfy topic and rate limit, passwords and tokens included, to every machine of the mesh, sealed on the way. Each machine's switches stay its own."
                color: page.remoteProblem !== "" ? page.tones.red : palette.windowText
                opacity: page.remoteProblem !== "" ? 1 : Look.dim(0.75)
            }
            RowLayout {
                width: parent.width
                visible: page.alertMachines.length > 1 && page.alertMachine === ""
                Item { Layout.fillWidth: true }
                Button {
                    text: "Use These Channels on Every Machine"
                    enabled: backend.connected && !page.copying
                    onClicked: {
                        page.copying = true
                        page.copyResult = ""
                        backend.send("POST", "/alerts/copy", {}, function (error, answer) {
                            page.copying = false
                            page.copyResult = error !== "" ? error : (answer.machines || []).map(function (m) {
                                return m.done ? m.name + " now uses these channels." : m.name + ": not copied. " + (m.problem || "")
                            }).join(" ")
                        })
                    }
                }
            }
            Repeater {
                model: [
                    { key: "alertServerDown", label: "A Server Stops", severity: "Critical" },
                    { key: "alertMemoryPressure", label: "Memory Pressure Turns Critical", severity: "Warning" },
                    { key: "alertSwapGrowth", label: "Swap Grows While a Model Is Working", severity: "Warning" },
                    { key: "alertTooHot", label: "A Machine Runs Hot or Throttles", severity: "Warning" },
                    { key: "alertDiskFull", label: "A Machine's Disk Is Nearly Full", severity: "Warning" },
                    { key: "alertMachineOffline", label: "Another Machine Stops Answering", severity: "Critical" },
                    { key: "alertInsights", label: "Insights Finds Something High Priority", severity: "Warning" },
                    { key: "alertForecasts", label: "A Trusted Forecast Is Made", severity: "Info" }
                ]
                RowLayout {
                    width: parent.width
                    Label { text: modelData.label; Layout.fillWidth: true; elide: Text.ElideRight }
                    SeverityTag { severity: modelData.severity }
                    Switch {
                        checked: page.settings[modelData.key] === true
                        onToggled: page.setAlert(modelData.key, checked)
                    }
                }
            }
            // The rate limit: at most so many alerts every so many minutes; held ones go out as one summary.
            Label { text: "Rate Limit"; font.bold: true; topPadding: 12 }
            RowLayout {
                width: parent.width
                spacing: 8
                Label { text: "At Most" }
                SpinBox {
                    id: rateCount
                    from: 1; to: 60
                    value: page.alerts.alertRateCount || 1
                    enabled: backend.connected
                    onValueModified: page.setPhone({ alertRateCount: value })
                }
                Label { text: rateCount.value === 1 ? "Alert Every" : "Alerts Every" }
                SpinBox {
                    from: 0; to: 60
                    value: page.alerts.alertRateMinutes === undefined ? 2 : Math.round(page.alerts.alertRateMinutes)
                    enabled: backend.connected
                    onValueModified: page.setPhone({ alertRateMinutes: value })
                }
                Label { text: "Minutes"; Layout.fillWidth: true }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.75); font.pixelSize: Look.px(12)
                text: "Alerts that come faster are held, not dropped: when the time is up they go out together as one summary. 0 minutes sends each as it comes."
                    + (page.alerts.alertSender === undefined ? ""
                       : page.alerts.alertSenderIsHere === true ? " This machine sends the mesh's alerts; the others hand theirs to it."
                       : " " + page.alerts.alertSender + " sends the mesh's alerts: this machine hands its own to it, and sends them itself when it can't reach it. The rate limit and channels that count are " + page.alerts.alertSender + "'s.")
            }
            // The last alerts, newest first, with what happened to each.
            Label { text: "Recent Alerts"; font.bold: true; topPadding: 12; visible: page.alertMachine === "" && page.alertLog.length > 0 }
            Repeater {
                model: page.alertMachine === "" ? page.alertLog : []
                RowLayout {
                    width: parent.width
                    spacing: 8
                    Label {
                        text: Qt.formatDateTime(new Date(modelData.time * 1000), "MMM d hh:mm")
                        font.pixelSize: Look.px(12); opacity: Look.dim(0.7); font.family: "monospace"
                    }
                    SeverityTag { severity: modelData.resolved ? "Clear" : (modelData.severity === "critical" ? "Critical" : modelData.severity === "info" ? "Info" : "Warning") }
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(12)
                        text: modelData.title + (modelData.machine ? " (" + modelData.machine + ")" : "") + " · " + modelData.outcomeText
                        ToolTip.visible: tipArea.containsMouse && truncated
                        ToolTip.text: modelData.title + "\n" + modelData.body + "\n" + modelData.outcomeText
                        MouseArea { id: tipArea; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                    }
                }
            }
            // On Your Phone: each alert also goes to a ntfy topic (App/PhoneAlerts.swift).
            Label { text: "On Your Phone"; font.bold: true; topPadding: 12 }
            Label {
                width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.75); font.pixelSize: Look.px(12)
                text: "Each alert above also goes to a ntfy topic, and the ntfy app on an iPhone or Android phone shows it, with a link to the web dashboard. Subscribe to the same topic in the app. A topic on ntfy.sh can be read by anyone who knows its name, so New Private Topic makes one nobody will guess; a ntfy server of your own can ask for an access token instead. Leave it empty to send nothing."
            }
            RowLayout {
                width: parent.width
                spacing: 10
                TextField {
                    id: ntfyAddress
                    Layout.fillWidth: true
                    placeholderText: "https://ntfy.sh/your-topic"
                    text: page.alerts.alertNtfyURL || ""
                    onEditingFinished: if (text.trim() !== (page.alerts.alertNtfyURL || "")) page.setPhone({ alertNtfyURL: text.trim() })
                }
                Button {
                    text: "New Private Topic"
                    enabled: backend.connected
                    onClicked: backend.send("GET", "/alerts/new-topic", null, function (error, answer) {
                        page.phoneProblem = error
                        if (answer) { ntfyAddress.text = answer.address; page.setPhone({ alertNtfyURL: answer.address }) }
                    })
                }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                TextField {
                    id: ntfyToken
                    Layout.fillWidth: true
                    echoMode: TextInput.Password
                    placeholderText: page.alerts.alertNtfyTokenSet === true ? "An access token is set" : "Access token, for a ntfy server of your own"
                    onEditingFinished: if (text !== "") { page.setPhone({ alertNtfyToken: text }); text = "" }
                }
                Button { text: "Remove Token"; flat: true; visible: page.alerts.alertNtfyTokenSet === true; onClicked: page.setPhone({ alertNtfyToken: "" }) }
                Button {
                    text: "Send a Test"
                    enabled: backend.connected && (page.alerts.alertNtfyURL || "") !== ""
                    onClicked: page.alertPost("test", {}, function (error, answer) {
                        page.phoneProblem = error
                        if (answer) phoneCheck.restart()
                    })
                }
                // What ntfy said comes back with the settings a moment later.
                Timer { id: phoneCheck; interval: 3000; onTriggered: page.load() }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                text: page.phoneProblem !== "" ? page.phoneProblem : (page.alerts.alertNtfyStatus || "")
                visible: text !== ""
                readonly property bool wrong: page.phoneProblem !== "" || (page.alerts.alertNtfyStatus || "").indexOf("Last try") === 0
                color: wrong ? page.tones.red : palette.windowText
                opacity: wrong ? 1 : Look.dim(0.75)
            }
            ChannelRules {
                width: parent.width
                visible: (page.alerts.alertNtfyURL || "") !== ""
                channel: "ntfy"
                minSeverity: page.alerts.alertNtfyMinSeverity || "info"
                quietFrom: page.alerts.alertNtfyQuietFrom || ""
                quietTo: page.alerts.alertNtfyQuietTo || ""
            }

            // Where Alerts Go: email, webhooks (Slack, Discord or plain JSON), Pushover and Gotify (App/AlertChannels.swift).
            Label { text: "Where Alerts Go"; font.bold: true; topPadding: 12 }
            Label {
                width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.75); font.pixelSize: Look.px(12)
                text: "Besides this desktop and ntfy, alerts can go by email, to a webhook (Slack, Discord, or plain JSON for your own tools), to Pushover or to Gotify. The service sends them, so they reach you from a machine with no screen. Each takes alerts from its lowest severity up, and in its quiet hours only Critical ones. Passwords and tokens are kept by the service and never shown again."
            }
            Repeater {
                model: page.alerts.alertChannels || []
                Column {
                    width: parent.width
                    spacing: 4
                    RowLayout {
                        width: parent.width
                        spacing: 8
                        Label { text: modelData.name; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                        Button {
                            text: "Send a Test"; enabled: backend.connected
                            onClicked: page.alertPost("test", { channel: modelData.id }, function (error, answer) {
                                page.channelProblem = error
                                if (answer) channelCheck.restart()
                            })
                        }
                        Button { text: "Remove"; flat: true; enabled: backend.connected; onClicked: page.setChannel({ action: "remove", id: modelData.id }) }
                    }
                    // Where it goes, never its secret.
                    Label {
                        width: parent.width; wrapMode: Text.WrapAnywhere; font.pixelSize: Look.px(12); opacity: Look.dim(0.75)
                        text: ({ email: "Email", webhook: "Webhook", pushover: "Pushover", gotify: "Gotify" })[modelData.kind] + " · " + modelData.summary
                              + (modelData.secretSet ? "" : (modelData.kind === "email" && !modelData.user ? "" : modelData.kind === "webhook" ? " · unsigned" : " · no token set"))
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                        text: modelData.status || ""
                        visible: text !== ""
                        readonly property bool wrong: text.indexOf("Last try") === 0
                        color: wrong ? page.tones.red : palette.windowText
                        opacity: wrong ? 1 : Look.dim(0.75)
                    }
                    ChannelRules {
                        width: parent.width
                        channel: modelData.id
                        minSeverity: modelData.minSeverity || "info"
                        quietFrom: modelData.quietFrom || ""
                        quietTo: modelData.quietTo || ""
                    }
                }
            }
            // What a channel said to its test comes back with the settings a moment later (mail can take longer).
            Timer { id: channelCheck; interval: 4000; onTriggered: page.load() }

            // Adding one: its kind, then what that kind needs.
            RowLayout {
                width: parent.width
                spacing: 8
                Label { text: "Add"; font.pixelSize: Look.px(12); opacity: Look.dim(0.75) }
                ComboBox {
                    id: newKind
                    model: ["Email", "Webhook", "Pushover", "Gotify"]
                    onActivated: page.newChannelKind = ["email", "webhook", "pushover", "gotify"][currentIndex]
                }
                TextField { id: newName; Layout.fillWidth: true; placeholderText: "Name (" + newKind.currentText + ")" }
            }
            GridLayout {
                width: parent.width
                columns: 2; columnSpacing: 8; rowSpacing: 6
                // Webhook and Gotify: an address.
                TextField {
                    id: newURL
                    Layout.fillWidth: true; Layout.columnSpan: page.newChannelKind === "webhook" ? 1 : 2
                    visible: page.newChannelKind === "webhook" || page.newChannelKind === "gotify"
                    placeholderText: page.newChannelKind === "gotify" ? "https://gotify.example.com" : "https://hooks.slack.com/services/…"
                }
                ComboBox {
                    id: newFormat
                    visible: page.newChannelKind === "webhook"
                    model: ["Generic JSON", "Slack", "Discord"]
                }
                // Email: the mail server, its port and how it is reached.
                TextField { id: newServer; Layout.fillWidth: true; Layout.preferredWidth: 1; visible: page.newChannelKind === "email"; placeholderText: "Mail server (smtp.gmail.com)" }
                RowLayout {
                    visible: page.newChannelKind === "email"
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    spacing: 6
                    SpinBox { id: newPort; implicitWidth: 100; from: 1; to: 65535; editable: true; value: newSecurity.currentIndex === 1 ? 465 : 587 }
                    ComboBox { id: newSecurity; Layout.fillWidth: true; Layout.minimumWidth: 110; model: ["STARTTLS", "TLS", "None"] }
                }
                TextField { id: newFrom; Layout.fillWidth: true; Layout.preferredWidth: 1; visible: page.newChannelKind === "email"; placeholderText: "From address" }
                TextField { id: newTo; Layout.fillWidth: true; Layout.preferredWidth: 1; visible: page.newChannelKind === "email"; placeholderText: "To (several: a, b)" }
                // Email's user name, or Pushover's user key.
                TextField {
                    id: newUser
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    visible: page.newChannelKind === "email" || page.newChannelKind === "pushover"
                    placeholderText: page.newChannelKind === "pushover" ? "Your user key, from pushover.net" : "User name, if it asks"
                }
                TextField {
                    id: newSecret
                    Layout.fillWidth: true; Layout.preferredWidth: 1
                    echoMode: TextInput.Password
                    placeholderText: page.newChannelKind === "email" ? "Password"
                                   : page.newChannelKind === "webhook" ? "Signing secret (optional)"
                                   : page.newChannelKind === "pushover" ? "Application API token" : "Application token"
                }
            }
            RowLayout {
                width: parent.width
                Item { Layout.fillWidth: true }
                Button {
                    text: "Add " + newKind.currentText
                    enabled: backend.connected
                    onClicked: {
                        var kind = page.newChannelKind
                        var change = { action: "add", kind: kind, name: newName.text.trim(), secret: newSecret.text }
                        if (kind === "webhook" || kind === "gotify") change.url = newURL.text.trim()
                        if (kind === "webhook") change.format = ["generic", "slack", "discord"][newFormat.currentIndex]
                        if (kind === "email" || kind === "pushover") change.user = newUser.text.trim()
                        if (kind === "email") {
                            change.server = newServer.text.trim(); change.port = newPort.value
                            change.security = ["starttls", "tls", "none"][newSecurity.currentIndex]
                            change.from = newFrom.text.trim()
                            change.to = newTo.text.split(",").map(function (s) { return s.trim() }).filter(function (s) { return s !== "" })
                        }
                        page.setChannel(change, function (ok) {
                            if (!ok) return
                            for (var field of [newName, newURL, newServer, newFrom, newTo, newUser, newSecret]) field.text = ""
                        })
                    }
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                text: page.channelProblem
                visible: text !== ""
                color: page.tones.red
            }

            // A heartbeat for a machine nobody watches: a monitoring service of your own tells you when it stops.
            Label { text: "Heartbeat"; font.bold: true; topPadding: 12 }
            Label {
                width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.75); font.pixelSize: Look.px(12)
                text: "No alert can say that the machine itself lost power. Give the address of a check at a monitoring service (healthchecks.io, Uptime Kuma's push monitor, Better Stack) and the service calls it every 5 minutes; when the calls stop, that service tells you. Each machine calls its own."
            }
            TextField {
                width: parent.width
                placeholderText: "https://hc-ping.com/your-check"
                text: page.alerts.alertHeartbeatURL || ""
                onEditingFinished: if (text.trim() !== (page.alerts.alertHeartbeatURL || "")) {
                    page.setPhone({ alertHeartbeatURL: text.trim() })
                    channelCheck.restart()
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                text: page.alerts.alertHeartbeatStatus || ""
                visible: text !== "" && (page.alerts.alertHeartbeatURL || "") !== ""
                readonly property bool wrong: text.indexOf(": ") > 0
                color: wrong ? page.tones.red : palette.windowText
                opacity: wrong ? 1 : Look.dim(0.75)
            }
        }

        Section {
            title: "Status Endpoint"
            area: "machines"
            part: "status"
            note: "Tokenmeter's figures can be read by other programs: `/status` (JSON) and `/metrics` (Prometheus), and by the `tokenmeter` command (`tokenmeter status`, `tokenmeter tps`). It is read-only and has no key, so anyone who can reach the port can read the model names, speeds and token counts. The machines of this machine's mesh reach it the same way. Kept to itself, only this computer can read it, and it is in no mesh."
                  + (page.settings.shareForced === true ? " The service was started with --network, so it can't be kept to itself until it is started without it." : "")
            RowLayout {
                width: parent.width
                Label { text: "Keep This Machine to Itself"; Layout.fillWidth: true }
                Switch {
                    checked: page.settings.shareStatus === false
                    enabled: page.settings.shareForced !== true
                    onToggled: page.setSharing(!checked)
                }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                Label { text: "Address"; Layout.fillWidth: true }
                Label {
                    font.family: "monospace"; font.pixelSize: Look.px(12); opacity: 0.8
                    text: page.settings.shareStatus === true ? page.sharedAddress : "http://127.0.0.1:" + (page.settings.statusPort || 7733) + "/status"
                }
                Button {
                    text: "Copy"; flat: true
                    onClicked: page.copy(page.settings.shareStatus === true ? page.sharedAddress : "http://127.0.0.1:" + (page.settings.statusPort || 7733) + "/status")
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                visible: page.settings.shareStatus === true
                text: "Other machines reach this computer as " + ((page.settings.addresses || []).concat(page.settings.host ? [page.settings.host + ".local"] : [])).join(" or ")
                      + ((page.settings.statusPort || 7733) !== 7733 ? ", with :" + page.settings.statusPort + " after it" : "") + ". A firewall on this computer has to allow port " + (page.settings.statusPort || 7733) + "."
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.settings.statusProblem || ""; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }
        }

        // The same figures as /metrics, sent to a collector of the user's own. Off until an address is given.
        Section {
            title: "OpenTelemetry Export"
            area: "machines"
            part: "otlp"
            note: "Sends the figures of `/metrics` to a collector of your own (an OpenTelemetry Collector or Grafana Alloy, and through it Grafana, Datadog or Honeycomb) as OTLP over HTTP with a JSON body, under the same names, so one Grafana board reads either. Counts, speeds and sizes only: never a prompt, a reply or a client's name. This machine's name and the model names are sent. Off until you switch it on; each machine sends its own."
            Timer { id: otlpCheck; interval: 7000; onTriggered: page.loadOtlp() }
            RowLayout {
                width: parent.width
                Label { text: "Send Metrics to a Collector"; Layout.fillWidth: true }
                Switch {
                    objectName: "otlpSwitch"
                    checked: page.otlp.enabled === true
                    enabled: (page.otlp.endpoint || "") !== ""
                    onToggled: page.setOtlp({ enabled: checked })
                }
            }
            TextField {
                objectName: "otlpEndpoint"
                width: parent.width
                Accessible.name: "Collector address"
                placeholderText: "http://localhost:4318"
                text: page.otlp.endpoint || ""
                onEditingFinished: if (text.trim() !== (page.otlp.endpoint || "")) page.setOtlp({ endpoint: text.trim() })
            }
            TextField {
                objectName: "otlpHeaders"
                width: parent.width
                Accessible.name: "Headers"
                placeholderText: (page.otlp.headerNames || []).length > 0
                    ? "Saved: " + page.otlp.headerNames.join(", ") + ". Type new ones to replace them."
                    : "Headers, if the collector wants a key: x-honeycomb-team: your-key"
                echoMode: TextInput.PasswordEchoOnEdit
                onEditingFinished: if (text.trim() !== "") { page.setOtlp({ headers: text.trim() }); text = "" }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                Label { text: "Send Every"; Layout.fillWidth: true }
                ComboBox {
                    Accessible.name: "Send every"
                    readonly property var choices: [15, 30, 60, 300]
                    model: ["15 seconds", "30 seconds", "Minute", "5 minutes"]
                    currentIndex: Math.max(0, choices.indexOf(page.otlp.seconds || 60))
                    onActivated: function (index) { page.setOtlp({ seconds: choices[index] }) }
                }
                Button {
                    text: "Forget Headers"; flat: true
                    visible: (page.otlp.headerNames || []).length > 0
                    onClicked: page.setOtlp({ headers: "" })
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                visible: (page.otlp.target || "") !== ""
                text: "Posted to " + (page.otlp.target || "") + ", " + (page.otlp.points || 0) + " values each time."
            }
            Label {
                objectName: "otlpStatus"
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                text: page.otlpProblem !== "" ? page.otlpProblem : (page.otlp.status || "")
                visible: text !== ""
                readonly property bool wrong: page.otlpProblem !== "" || text.indexOf(": ") > 0
                color: wrong ? page.tones.red : palette.windowText
                opacity: wrong ? 1 : Look.dim(0.75)
            }
        }

        // Other Machines and sharing moved to the Mesh page.
        Section {
            title: "Other Machines"
            area: "machines"
            part: "machines"
            RowLayout {
                width: parent.width
                spacing: 10
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: "Adding machines, letting one in and what they may read are on the Mesh page now."
                }
                Button { text: "Open Mesh"; onClicked: page.meshRequested() }
            }
        }

        Section {
            title: "Engine Proxy"
            area: "proxy"
            part: "proxy"
            note: "Point an app at the Engine Proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. An Engine Proxy answers this computer only until you open it to Docker, VMs and other machines; then it also answers on this computer's network addresses, to local and private addresses only."
            Repeater {
                model: page.proxies
                // One proxy: its whole address on a line of its own, then the switch with Copy Address and Remove,
                // then the network addresses and notes. The switch's label wraps before it reaches the buttons, so
                // nothing overlaps at any width.
                ColumnLayout {
                    width: parent.width
                    spacing: 4
                    Label {
                        Layout.fillWidth: true
                        text: modelData.clientURL + "  →  " + modelData.target
                        wrapMode: Text.WrapAnywhere
                        font.family: "monospace"; font.pixelSize: Look.px(12)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Switch {
                            checked: modelData.network === true
                            onToggled: backend.send("POST", "/proxies/network", { id: modelData.id, network: checked }, function (error, answer) {
                                page.proxyProblem = error
                                if (answer) page.proxies = answer.proxies || []
                            })
                        }
                        Label {
                            Layout.fillWidth: true
                            text: "Open to Docker, VMs and other machines"
                            wrapMode: Text.Wrap
                            font.pixelSize: Look.px(12)
                        }
                        Button {
                            text: "Copy Address"; flat: true
                            onClicked: page.copy(modelData.clientURL)
                        }
                        Button {
                            text: "Remove"; flat: true
                            onClicked: backend.send("DELETE", "/proxies?id=" + modelData.id, "", function (error, answer) {
                                if (answer) page.proxies = answer.proxies || []
                            })
                        }
                    }
                    Repeater {
                        model: modelData.networkURLs || []
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Label { Layout.fillWidth: true; text: modelData; elide: Text.ElideRight; font.family: "monospace"; font.pixelSize: Look.px(11) }
                            Button { text: "Copy"; flat: true; onClicked: page.copy(modelData) }
                        }
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        visible: modelData.network === true
                        text: "A Docker container usually reaches this computer at 172.17.0.1, a libvirt VM at 192.168.122.1. Anyone on your local network can send requests through it to " + modelData.target + ". Your firewall may need port " + modelData.listenPort + " opened."
                    }
                    // What is wrong and, when the port is taken, a free one to move to.
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: modelData.problem || ""; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(11) }
                    Button {
                        visible: !!modelData.freePort
                        text: modelData.freeAction || ""
                        onClicked: backend.send("POST", "/proxies/port", { id: modelData.id, listenPort: modelData.freePort }, function (error, answer) {
                            page.proxyProblem = error
                            if (answer) page.proxies = answer.proxies || []
                        })
                    }
                }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                TextField { id: listenPort; placeholderText: "Listen on port, such as 9000"; Layout.preferredWidth: 220; validator: IntValidator { bottom: 1024; top: 65535 } }
                TextField { id: target; placeholderText: "Server, such as 127.0.0.1:8080"; Layout.fillWidth: true }
                Button {
                    text: "Add"
                    enabled: listenPort.text !== "" && target.text !== ""
                    onClicked: backend.send("POST", "/proxies", { listenPort: Number(listenPort.text), target: target.text }, function (error, answer) {
                        page.proxyProblem = error
                        if (!answer) return
                        page.proxies = answer.proxies || []
                        listenPort.text = ""; target.text = ""
                    })
                }
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.proxyProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }
        }

        Section {
            title: "MCP Proxy"
            area: "proxy"
            part: "mcpProxy"
            note: "The same for a coding agent's tools. Give the agent the MCP Proxy's address instead of its MCP server's, and Tokenmeter passes everything on unchanged, sign-in and streams included, while timing each tool call: the tool, how long it took, how many bytes went each way and whether it failed. The agent is named by its own handshake. No arguments or results are kept. It works for any agent, with or without a reporter. For a server that is a local command, put tokenmeter mcp-wrap --name <server> -- in front of the command in the agent's settings."
            Repeater {
                model: page.mcpProxies
                ColumnLayout {
                    width: parent.width
                    spacing: 4
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Label { text: modelData.name; font.weight: Font.DemiBold }
                        Label { Layout.fillWidth: true; text: modelData.detail; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: modelData.clientURL + "  →  " + modelData.target
                        wrapMode: Text.WrapAnywhere
                        font.family: "monospace"; font.pixelSize: Look.px(12)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Switch {
                            checked: modelData.network === true
                            onToggled: backend.send("POST", "/mcp-proxies/network", { id: modelData.id, network: checked }, function (error, answer) {
                                page.mcpProxyProblem = error
                                if (answer) page.mcpProxies = answer.proxies || []
                            })
                        }
                        Label {
                            Layout.fillWidth: true
                            text: "Open to Docker, VMs and other machines"
                            wrapMode: Text.Wrap
                            font.pixelSize: Look.px(12)
                        }
                        Button {
                            text: "Copy Address"; flat: true
                            onClicked: page.copy(modelData.clientURL)
                        }
                        Button {
                            text: "Remove"; flat: true
                            onClicked: backend.send("DELETE", "/mcp-proxies?id=" + modelData.id, "", function (error, answer) {
                                if (answer) page.mcpProxies = answer.proxies || []
                            })
                        }
                    }
                    Repeater {
                        model: modelData.networkURLs || []
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Label { Layout.fillWidth: true; text: modelData; elide: Text.ElideRight; font.family: "monospace"; font.pixelSize: Look.px(11) }
                            Button { text: "Copy"; flat: true; onClicked: page.copy(modelData) }
                        }
                    }
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: modelData.problem || ""; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(11) }
                    Button {
                        visible: !!modelData.freePort
                        text: modelData.freeAction || ""
                        onClicked: backend.send("POST", "/mcp-proxies/port", { id: modelData.id, listenPort: modelData.freePort }, function (error, answer) {
                            page.mcpProxyProblem = error
                            if (answer) page.mcpProxies = answer.proxies || []
                        })
                    }
                }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                TextField { id: mcpName; placeholderText: "Server's name, such as search"; Layout.preferredWidth: 220 }
                TextField { id: mcpTarget; placeholderText: "Its URL, such as http://127.0.0.1:8931/mcp"; Layout.fillWidth: true }
                Button {
                    text: "Add"
                    enabled: mcpName.text !== "" && mcpTarget.text !== ""
                    onClicked: backend.send("POST", "/mcp-proxies", { name: mcpName.text, url: mcpTarget.text }, function (error, answer) {
                        page.mcpProxyProblem = error
                        if (!answer) return
                        page.mcpProxies = answer.proxies || []
                        mcpName.text = ""; mcpTarget.text = ""
                    })
                }
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.mcpProxyProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }
        }

        Section {
            title: "Gizmo Rewards"
            area: "gizmo"
            part: "gizmo"
            shown: page.gizmo !== null
            note: page.gizmo ? page.gizmo.settings.rewardsNote : ""
            RowLayout {
                width: parent.width
                Label { text: "Star Economy"; Layout.fillWidth: true }
                ComboBox {
                    Layout.preferredWidth: 280
                    model: page.gizmo ? page.gizmo.settings.presets : []
                    textRole: "title"; valueRole: "id"
                    currentIndex: page.gizmo ? indexOfValue(page.gizmo.settings.preset) : -1
                    onActivated: page.tellGizmo("preset", currentValue)
                }
            }
            Line { label: "Blue Star"; value: page.gizmo ? page.gizmo.settings.blueStar : "" }
            Line { label: "Purple Star"; value: page.gizmo ? page.gizmo.settings.purpleStar : "" }
            Line { label: "Gold Star"; value: page.gizmo ? page.gizmo.settings.goldStar : "" }
            Line { label: "First Level"; value: page.gizmo ? page.gizmo.settings.firstLevel : "" }
            RowLayout {
                width: parent.width
                visible: page.gizmo !== null && page.gizmo.settings.calibration !== ""
                Label { text: page.gizmo ? page.gizmo.settings.calibration : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.fillWidth: true; wrapMode: Text.Wrap }
                Button { text: "Recalibrate"; onClicked: page.tellGizmo("recalibrate", "") }
            }
        }

        Section {
            title: "Gizmo Personality"
            area: "gizmo"
            part: "humor"
            also: ["gizmoNotify", "gizmoReset"]
            shown: page.gizmo !== null
            note: (page.gizmo ? page.gizmo.settings.humorNote : "") + " Notifications are off by default, so only the rare moments interrupt you. Connected machines that share their usage history show one Gizmo: rewards count all their tokens together, and the economy, humor and outfit last chosen on any of them apply to all. Notifications stay on each machine."
            RowLayout {
                width: parent.width
                Label { text: "Humor"; Layout.fillWidth: true }
                ComboBox {
                    Layout.preferredWidth: 280
                    model: page.gizmo ? page.gizmo.settings.humors : []
                    textRole: "title"; valueRole: "id"
                    currentIndex: page.gizmo ? indexOfValue(page.gizmo.settings.humor) : -1
                    onActivated: page.tellGizmo("humor", currentValue)
                }
            }
            RowLayout {
                width: parent.width
                Label { text: "Notify Me of Trophies, Levels and Evolutions"; Layout.fillWidth: true; wrapMode: Text.Wrap }
                Switch {
                    checked: page.gizmo !== null && page.gizmo.settings.notify
                    onToggled: page.tellGizmo("notify", checked)
                }
            }
            RowLayout {
                width: parent.width
                Label { text: "Forget which rewards you've seen and recount them from your usage history (unlocked accessories stay)"; Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.7) }
                Button { text: "Reset Gizmo…"; onClicked: resetDialog.open() }
            }
        }

        Section {
            title: "Gizmo on Pages"
            area: "gizmo"
            part: "gizmoPresence"
            shown: page.gizmo !== null && page.gizmo.settings.presence !== undefined
            note: "Gizmo stands in the corner of every page except the Machine Room and his own, wearing what you picked in his wardrobe. "
                  + "Press ? on any page (or Explain This Page in the command palette) and he explains whatever the pointer rests on, at every level. "
                  + "The level, muted pages and tours taken sync with your other machines like the humor does."
            RowLayout {
                width: parent.width
                Label { text: "Gizmo on Pages"; Layout.fillWidth: true }
                ComboBox {
                    objectName: "figure:settings.gizmoPresence"
                    Layout.preferredWidth: 280
                    model: page.gizmo ? (page.gizmo.settings.presences || []) : []
                    textRole: "title"; valueRole: "id"
                    currentIndex: page.gizmo ? indexOfValue(page.gizmo.settings.presence) : -1
                    onActivated: page.tellGizmo("presence", currentValue)
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); opacity: Look.dim(0.7)
                text: page.gizmo ? (page.gizmo.settings.presenceNote || "") : ""
            }
            // The Tour Guide title, earned by having figures explained.
            Label {
                objectName: "gizmoTourGuide"
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                visible: page.gizmo !== null && page.gizmo.settings.tourGuideFigures !== undefined
                color: page.gizmo && page.gizmo.settings.tourGuide ? Format.darkTones.violet : palette.text
                font.weight: page.gizmo && page.gizmo.settings.tourGuide ? Font.DemiBold : Font.Normal
                text: !page.gizmo || page.gizmo.settings.tourGuideFigures === undefined ? ""
                      : page.gizmo.settings.tourGuide ? "Tour Guide · Laser Pointer unlocked"
                      : "Have " + page.gizmo.settings.tourGuideFigures + " figures explained (press ?, or take a page's tour) to earn the Tour Guide title and the Laser Pointer: "
                        + page.gizmo.settings.explained + " so far."
            }
            RowLayout {
                width: parent.width
                visible: page.gizmo !== null && ((page.gizmo.settings.mutedPages || []).length > 0 || page.gizmo.settings.mutedKinds > 0 || page.gizmo.settings.snoozed)
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
                    text: !page.gizmo ? "" : [((page.gizmo.settings.mutedPages || []).length > 0 ? "Not on " + page.gizmo.settings.mutedPages.join(", ") : ""),
                                             (page.gizmo.settings.mutedKinds > 0 ? page.gizmo.settings.mutedKinds + (page.gizmo.settings.mutedKinds === 1 ? " kind of note" : " kinds of note") + " quiet for a week" : ""),
                                             (page.gizmo.settings.snoozed ? "quiet until tomorrow" : "")].filter(function (x) { return x !== "" }).join(" · ")
                }
                Button { text: "Unmute All"; onClicked: { page.tellGizmo("unmuteAll", ""); page.tellGizmo("unsnooze", "") } }
            }
            // Ask Gizmo: questions about a page answered by a model on this machine's servers. Off until switched on.
            // A label that wraps beside a switch, like the page's other switches: a CheckBox's own text doesn't wrap and ran
            // past the card's right edge.
            RowLayout {
                width: parent.width
                visible: page.gizmo !== null && page.gizmo.settings.ask !== undefined
                Label { text: "Ask Gizmo: answer questions about a page with a model on this computer's servers"; Layout.fillWidth: true; wrapMode: Text.Wrap }
                Switch {
                    objectName: "gizmoAskSwitch"
                    checked: page.gizmo ? page.gizmo.settings.ask === true : false
                    onToggled: page.tellGizmo("ask", checked ? "on" : "off")
                }
            }
        }

        Section {
            title: "Gizmo on Other Machines"
            area: "gizmo"
            part: "gizmoSync"
            shown: page.gizmo !== null && (page.gizmo.settings.sync || []).length > 0
            Repeater {
                model: page.gizmo ? (page.gizmo.settings.sync || []) : []
                Label { width: parent.width; wrapMode: Text.Wrap; text: modelData }
            }
        }

        Section {
            title: "About"
            area: "about"
            also: ["footprint"]
            part: "about"
            note: "Tokenmeter is independent of the projects whose servers it watches, and everything it counts stays on this computer."
            Line { label: "Window"; value: page.windowVersion ? "Version " + page.windowVersion : "—" }
            Line { label: "Service"; value: page.serviceVersion ? "Version " + page.serviceVersion : "not answering" }
            Label {
                visible: page.versionsDiffer
                width: parent.width; wrapMode: Text.Wrap; color: page.tones.amber
                text: "The window and the service run different versions. Close Tokenmeter and open it again, or click the version at the bottom left, to open the installed window."
            }
            // What the service itself costs this machine, so a leak or a busy loop shows here first.
            Line {
                visible: !!page.settings.footprint
                label: "Its Own Footprint"
                value: {
                    var f = page.settings.footprint
                    if (!f) return ""
                    return f.cpuPercent.toFixed(1) + "% of a core · " + Math.round(f.memoryMB) + " MB · " + f.openFiles + " of " + f.fileLimit + " files open"
                }
            }
            Line {
                visible: !!page.settings.footprint && page.settings.footprint.slowestRefreshMs !== undefined
                label: "Slowest Refresh, Last 5 Minutes"
                value: visible ? Math.round(page.settings.footprint.slowestRefreshMs) + " ms" + (page.settings.footprint.slowestEngine ? " · " + page.settings.footprint.slowestEngine : "") : ""
            }
            Repeater {
                model: page.settings.footprint ? (page.settings.footprint.notes || []) : []
                Label { width: parent.width; wrapMode: Text.Wrap; text: modelData; color: "#f0b24a" }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                text: "A performance monitor for the inference servers on your computer: " + backend.kinds.map(function (kind) { return kind.name }).join(", ") + "."
            }
            Label {
                text: "<a href='https://github.com/tokenmeter1/Tokenmeter'>Tokenmeter on GitHub</a>"; linkColor: palette.highlight
                onLinkActivated: function (link) { Qt.openUrlExternally(link) }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }
    }
        }
    }

    // Copies text: QML has no clipboard of its own, but a text field does.
    TextEdit { id: clipboard; visible: false }
}
