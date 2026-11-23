import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Settings the service keeps, in six sections picked from a rail on the left (the same sections, names and order
// as the Mac's buttons, from App/SettingsIndex.swift): General, Alerts, Machines and Sharing, Proxy, Gizmo, About.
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
    // The Monitor's Getting set up card (`GET /setup`), for its switch.
    property var setup: null
    property var proxies: []
    property var gizmo: null
    property string proxyProblem: ""

    // The section showing, kept between visits.
    readonly property var kept: backend.mock === "" ? backend.keptSettings("Settings", "section") : null
    property string area: kept && kept.section !== "" ? kept.section : "general"
    onAreaChanged: if (kept) kept.section = area
    readonly property var areas: [
        { id: "general", title: "General", glyph: "settings" },
        { id: "alerts", title: "Alerts", glyph: "alerts" },
        { id: "machines", title: "Machines and Sharing", glyph: "machines" },
        { id: "proxy", title: "Proxy", glyph: "proxy" },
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

    function load() {
        backend.get("/settings", function (answer) { page.settings = answer })
        backend.get("/setup", function (answer) { page.setup = answer })
        backend.get("/proxies", function (answer) { page.proxies = answer.proxies || [] })
        backend.get("/gizmo", function (answer) { page.gizmo = answer })
        backend.refreshMesh()
        backend.refreshMachines()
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

    property string machineProblem: ""
    // What a machine of the list is to this machine's mesh, after its status.
    function meshNote(state) {
        if (state === "member") return "  ·  in the mesh"
        if (state === "waiting") return "  ·  waiting to be allowed there"
        if (state === "asking") return "  ·  being asked"
        if (state === "old") return "  ·  an earlier Tokenmeter, read only"
        return ""
    }
    // Machines put away with Not Now, then the ignored ones.
    readonly property var putAway: (backend.mesh.later || []).map(function (r) { return { id: r.id, name: r.name, address: r.address, ignored: false } })
                                   .concat((backend.mesh.ignored || []).map(function (r) { return { id: r.id, name: r.name, address: r.address, ignored: true } }))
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

    function setAlert(key, on) {
        var change = {}
        change[key] = on
        backend.send("POST", "/settings", change, function (error, answer) { if (answer) page.settings = answer; else page.load() })
    }
    function tellGizmo(action, value) {
        backend.send("POST", "/gizmo", { action: action, value: value }, function (error, answer) { if (answer) page.gizmo = answer })
    }

    component Section: Card {
        property string title
        // Its section of the rail: "general", "alerts", "machines", "proxy", "gizmo" or "about".
        property string area
        // Its name for `reveal` (Getting set up, the command palette, the search field): "alerts", "machines"…,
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
            title: "Getting Set Up"
            area: "general"
            part: "monitor"
            note: page.setup && page.setup.finished && !page.setup.hidden
                  ? "All five steps were done, so the card put itself away. Switch it on to keep it on the Monitor anyway."
                  : "The checklist at the top of the Monitor: the service starting at login, servers, an agent, other machines and alerts, each ticking itself off. It puts itself away once all five are done."
            RowLayout {
                width: parent.width
                Label { text: "Show Getting Set Up"; Layout.fillWidth: true }
                Switch {
                    checked: page.setup !== null && page.setup.shown === true
                    enabled: backend.connected
                    onToggled: backend.send("POST", "/setup", { shown: checked }, function (error, answer) { if (answer) page.setup = answer })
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
            title: "History"
            area: "general"
            part: "history"
            note: "A point a minute of memory pressure, swap, heat, power and processor use, so a slow request can be set against what the machine was doing at the time. 14 days take a few megabytes. Finished requests are kept for "
                  + (page.settings.requestDays || 90) + " days."
            RowLayout {
                width: parent.width
                Label { text: "Keep Machine History (days)"; Layout.fillWidth: true }
                SpinBox {
                    from: 1; to: 90
                    value: page.settings.machineHistoryDays || 14
                    enabled: backend.connected
                    onValueModified: backend.send("POST", "/settings", { machineHistoryDays: value },
                                                  function (error, answer) { if (answer) page.settings = answer; else page.load() })
                }
            }
        }

        Section {
            title: "Alerts"
            area: "alerts"
            part: "alerts"
            note: "Tokenmeter sends a desktop notification when this happens. A server counts as stopped once it has been up for 30 seconds and then silent for 10; swap counts as growing when it gains 1 GB within a minute. A machine runs hot at 95 °C (CPU) or 90 °C (GPU), or when it throttles; a disk is nearly full under 5% or 10 GB free. Insights notifies once per finding (also the worth-knowing ones at Aggressive sensitivity), and a forecast only once at least 3 of its kind have been scored and 60% of them held."
                  + (page.settings.notifications === false ? " This desktop has no notify-send command (the libnotify tools), so alerts are only written to the service's log until it is installed." : "")
            Repeater {
                model: [
                    { key: "alertServerDown", label: "A Server Stops" },
                    { key: "alertMemoryPressure", label: "Memory Pressure Turns Critical" },
                    { key: "alertSwapGrowth", label: "Swap Grows While a Model Is Working" },
                    { key: "alertTooHot", label: "A Machine Runs Hot or Throttles" },
                    { key: "alertDiskFull", label: "A Machine's Disk Is Nearly Full" },
                    { key: "alertMachineOffline", label: "Another Machine Stops Answering" },
                    { key: "alertInsights", label: "Insights Finds Something High Priority" },
                    { key: "alertForecasts", label: "A Trusted Forecast Is Made" }
                ]
                RowLayout {
                    width: parent.width
                    Label { text: modelData.label; Layout.fillWidth: true }
                    Switch {
                        checked: page.settings[modelData.key] === true
                        onToggled: page.setAlert(modelData.key, checked)
                    }
                }
            }
        }

        Section {
            title: "Status Endpoint"
            area: "machines"
            part: "status"
            note: "Lets other programs read Tokenmeter's figures: `/status` (JSON) and `/metrics` (Prometheus), and the `tokenmeter` command (`tokenmeter status`, `tokenmeter tps`). It is read-only and has no key. Other machines can read those two unless you switch that off, which also takes this machine out of reach of its mesh; anyone who can reach the port can read the model names, speeds and token counts."
                  + (page.settings.shareForced === true ? " The service was started with --network, so this stays on until it is started without it." : "")
            RowLayout {
                width: parent.width
                Label { text: "Let Other Machines Read It"; Layout.fillWidth: true }
                Switch {
                    checked: page.settings.shareStatus === true
                    enabled: page.settings.shareForced !== true
                    onToggled: page.setSharing(checked)
                }
            }
            RowLayout {
                width: parent.width
                Label { text: "Share Usage History"; Layout.fillWidth: true; opacity: page.settings.shareStatus === true ? 1 : 0.5 }
                Switch {
                    checked: page.settings.shareHistory === true
                    enabled: page.settings.shareStatus === true
                    onToggled: page.setHistorySharing(checked)
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "Also lets machines outside this machine's mesh read its Usage and Performance history (tokens by day, model and client, and the log of finished requests). The machines of its mesh read it either way. Off unless you switch it on."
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
                text: "On the other machine, add this computer as " + ((page.settings.addresses || []).concat(page.settings.host ? [page.settings.host + ".local"] : [])).join(" or ")
                      + ((page.settings.statusPort || 7733) !== 7733 ? ", with :" + page.settings.statusPort + " after it" : "") + ". A firewall on this computer has to allow port " + (page.settings.statusPort || 7733) + "."
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.settings.statusProblem || ""; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }
        }

        Section {
            title: "Other Machines"
            area: "machines"
            part: "machines"
            note: "Machines running Tokenmeter, on a Mac or on Linux. Adding one puts it in this machine's mesh: every machine of a mesh shows all the others, with their usage history and Machine Room recordings, and a machine added on one is added on all. Machines on the same local network find each other and are listed below to add; one on another network is added by its address. A machine can also ask from its side (Join Its Mesh there, or `tokenmeter join`); it then waits here until you allow it, once, on any machine of the mesh. Add a port after a colon if it isn't 7733."
            // Machines asking to join: allowed here once, they are in on every machine of the mesh.
            Repeater {
                model: backend.mesh.requests || []
                RowLayout {
                    width: parent.width
                    spacing: 6
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { text: modelData.name + " wants to join"; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight
                            font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                            text: [modelData.address, "id " + modelData.id.substring(0, 8)].filter(function (t) { return t !== "" }).join("  ·  ")
                        }
                    }
                    Button { text: "Allow"; highlighted: true; onClicked: backend.decideMesh({ allow: modelData.id }, function (error) { page.machineProblem = error }) }
                    Button { text: "Not Now"; flat: true; onClicked: backend.decideMesh({ notNow: modelData.id }, function (error) { page.machineProblem = error }) }
                    Button { text: "Ignore"; flat: true; onClicked: backend.decideMesh({ ignore: modelData.id }, function (error) { page.machineProblem = error }) }
                }
            }
            Repeater {
                model: backend.machines
                // The address always shows whole; the status beside it takes what is left and elides, with the
                // whole status (a long "No answer" reason) on hover.
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.address; Layout.minimumWidth: implicitWidth }
                    Label {
                        id: machineStatus
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        elide: Text.ElideRight
                        text: (!modelData.online ? "No answer" + (modelData.problem ? ": " + modelData.problem : "")
                              : (modelData.report ? modelData.report.host : "Online")
                              + (modelData.via ? "  ·  through " + modelData.via : "")
                              + (modelData.mesh !== "member" && modelData.sharesHistory === true ? "  ·  shares usage history" : ""))
                              + page.meshNote(modelData.mesh)
                        HoverHandler { id: statusHover }
                        ToolTip {
                            visible: statusHover.hovered && machineStatus.truncated
                            text: machineStatus.text
                            width: Math.min(implicitWidth, 420)
                        }
                    }
                    Button {
                        text: "Remove"; flat: true
                        onClicked: backend.send("DELETE", "/machines?address=" + encodeURIComponent(modelData.address), "", function (error, answer) {
                            if (answer) backend.machines = answer.machines || []
                        })
                    }
                }
            }
            RowLayout {
                width: parent.width
                spacing: 10
                function add() {
                    if (machine.text.trim() === "") return
                    backend.send("POST", "/machines", { address: machine.text.trim() }, function (error, answer) {
                        page.machineProblem = error
                        if (!answer) return
                        backend.machines = answer.machines || []
                        machine.text = ""
                    })
                }
                // Asks the mesh of the machine at that address to let this one in, instead of adding it to this one's.
                function join() {
                    if (machine.text.trim() === "") return
                    backend.decideMesh({ join: machine.text.trim() }, function (error) {
                        page.machineProblem = error
                        if (error === "") machine.text = ""
                    })
                }
                TextField { id: machine; placeholderText: "studio.local or 192.168.1.20:7733"; Layout.fillWidth: true; onAccepted: parent.add(); onTextEdited: page.machineProblem = "" }
                Button { text: "Add"; enabled: machine.text.trim() !== ""; onClicked: parent.add() }
                Button {
                    text: "Join Its Mesh"; flat: true; enabled: machine.text.trim() !== ""; onClicked: parent.join()
                    ToolTip.visible: hovered; ToolTip.delay: 600
                    ToolTip.text: "Asks the mesh that machine is in to let this one in. Someone allows it there, once."
                }
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.machineProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }
            // Tokenmeter services heard on the local network that aren't in this mesh.
            Label {
                width: parent.width; topPadding: 6
                visible: (backend.mesh.found || []).length > 0
                text: "Found on this network"; font.pixelSize: Look.px(12); font.bold: true; opacity: Look.dim(0.75)
            }
            Repeater {
                model: backend.mesh.found || []
                RowLayout {
                    width: parent.width
                    spacing: 6
                    Label { text: modelData.name; Layout.minimumWidth: implicitWidth }
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight; horizontalAlignment: Text.AlignRight
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: modelData.address + "  ·  " + (modelData.members > 1 ? "in a mesh of " + modelData.members : "in no mesh")
                    }
                    Button {
                        text: modelData.suggest === "join" ? "Join Its Mesh" : "Add"
                        onClicked: backend.decideMesh(modelData.suggest === "join" ? { join: modelData.address } : { add: modelData.address },
                                                      function (error) { page.machineProblem = error })
                    }
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                visible: text !== ""
                text: backend.mesh.discoveryProblem || ""
            }
            // Put away with Not Now or Ignore: either can be allowed after all, here or on any machine of the mesh.
            Label {
                width: parent.width; topPadding: 6
                visible: page.putAway.length > 0
                text: "Not let in"; font.pixelSize: Look.px(12); font.bold: true; opacity: Look.dim(0.75)
            }
            Repeater {
                model: page.putAway
                RowLayout {
                    width: parent.width
                    spacing: 6
                    Label { text: modelData.name; Layout.minimumWidth: implicitWidth }
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight; horizontalAlignment: Text.AlignRight
                        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: (modelData.ignored ? "Ignored" : "Not now") + (modelData.address ? "  ·  " + modelData.address : "")
                    }
                    Button { text: "Allow After All"; flat: true; onClicked: backend.decideMesh({ allow: modelData.id }, function (error) { page.machineProblem = error }) }
                }
            }
        }

        Section {
            title: "Proxy"
            area: "proxy"
            part: "proxy"
            note: "Point an app at the proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. A proxy answers this computer only until you open it to Docker, VMs and other machines; then it also answers on this computer's network addresses, to local and private addresses only."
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
                Label { text: "Notify Me of Trophies, Levels and Evolutions"; Layout.fillWidth: true }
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
            Line { label: "Tokenmeter"; value: page.settings.version ? "Version " + page.settings.version : "for Linux" }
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
