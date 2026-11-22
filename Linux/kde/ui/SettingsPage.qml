import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format

// Settings the service keeps: alerts, who can read the status endpoint, other machines to watch, the proxy,
// coding-agent reporters and Gizmo. Each change is sent to the
// service at once, which answers with the settings as they now stand.
Flickable {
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
    property string agentProblem: ""
    property bool showMissing: false
    readonly property var missingAgents: (backend.agents.reporters || []).filter(function (r) { return r.state === "missing" })

    // Sends an action about a coding agent (install, remove, locate a folder, forget one elsewhere) and takes the
    // agents as they now stand; `done` hears the error, if any.
    function agentAction(fields, done) {
        backend.send("POST", "/agents", fields, function (error, answer) {
            page.agentProblem = done ? "" : error
            if (answer) backend.agents = answer
            if (done) done(error)
        })
    }
    // Opens Connect an Agent on an agent and a place: "here", "folder" (here, choosing the agent's own folder),
    // "docker" or "remote".
    function openSetup(id, place) {
        setupDialog.agent = id
        setupDialog.place = place === "folder" ? "here" : place
        setupDialog.choosingFolder = place === "folder"
        setupDialog.open()
    }

    // Scrolls to a section by its part ("alerts", "machines", "status", "proxy", "agents", "history", "gizmo",
    // "about", "monitor") and lights it up for a moment.
    function reveal(part) {
        for (var i = 0; i < column.children.length; i++) {
            var section = column.children[i]
            if (section.part !== part) continue
            contentY = Math.max(0, Math.min(section.y + column.y - 16, contentHeight - height))
            flash.target = section
            flash.restart()
            return
        }
    }
    SequentialAnimation {
        id: flash
        property var target: null
        ColorAnimation { target: flash.target; property: "border.color"; to: Format.room.accent; duration: 150 }
        PauseAnimation { duration: 900 }
        ColorAnimation { target: flash.target; property: "border.color"; to: Format.room.line; duration: 400 }
    }
    // Connect an Agent, on the first agent found here (from Getting set up and the command palette).
    function connectAgent() {
        var reporters = backend.agents.reporters || []
        var here = reporters.filter(function (r) { return r.state !== "missing" })
        openSetup(here.length > 0 ? here[0].id : reporters.length > 0 ? reporters[0].id : "claude-code", "here")
    }

    function load() {
        backend.get("/settings", function (answer) { page.settings = answer })
        backend.get("/setup", function (answer) { page.setup = answer })
        backend.get("/proxies", function (answer) { page.proxies = answer.proxies || [] })
        backend.get("/gizmo", function (answer) { page.gizmo = answer })
        backend.refreshAgents()
    }
    onActiveChanged: if (active) load()
    Component.onCompleted: {
        load()
        // `--page settings --connect docker` opens Connect an Agent on that place (for screenshots and docs).
        var at = Qt.application.arguments.indexOf("--connect")
        if (at >= 0 && at + 1 < Qt.application.arguments.length) Qt.callLater(function () {
            page.openSetup((backend.agents.reporters || []).length > 0 ? backend.agents.reporters[0].id : "oh-my-pi", Qt.application.arguments[at + 1])
        })
    }

    property string machineProblem: ""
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
    // "~/.omp/…" for a path in the home folder.
    function tilde(path) { return path ? path.replace(/^\/(home\/[^\/]+|root)/, "~") : "" }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(820, width - 48)

    component Section: Card {
        property string title
        // Its name for `reveal` (Getting set up, the command palette): "alerts", "machines"…
        property string part
        property string note
        default property alias rows: body.data
        Layout.fillWidth: true
        Column {
            width: parent.width; spacing: 12
            Label { text: title; font.bold: true }
            Column { id: body; width: parent.width; spacing: 8 }
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6; text: note; visible: note !== "" }
        }
    }

    // A small coloured label, such as "Docker" or "Reporting".
    component Pill: Rectangle {
        property alias text: pillLabel.text
        property color tone
        implicitWidth: pillLabel.implicitWidth + 14; implicitHeight: pillLabel.implicitHeight + 4
        radius: height / 2
        color: Qt.rgba(tone.r, tone.g, tone.b, 0.14)
        Label { id: pillLabel; anchors.centerIn: parent; color: parent.tone; font.pixelSize: 11 }
    }

    // A command to paste somewhere else, with a Copy button.
    component CopyLine: Rectangle {
        property string text
        width: parent ? parent.width : 0
        implicitHeight: copyRow.implicitHeight + 14
        radius: 6
        color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.06)
        RowLayout {
            id: copyRow
            anchors { fill: parent; margins: 7 }
            spacing: 8
            TextEdit {
                Layout.fillWidth: true
                text: parent.parent.text; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                color: palette.text; font.family: "monospace"; font.pixelSize: 11
            }
            Button { text: "Copy"; onClicked: page.copy(parent.parent.text) }
        }
    }

    component Step: RowLayout {
        property int number
        default property alias rows: stepBody.data
        width: parent ? parent.width : 0
        spacing: 10
        Rectangle {
            Layout.alignment: Qt.AlignTop
            width: 20; height: 20; radius: 10
            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.15)
            Label { anchors.centerIn: parent; text: parent.parent.number; font.pixelSize: 11; font.bold: true }
        }
        Column { id: stepBody; Layout.fillWidth: true; spacing: 6 }
    }

    component Line: RowLayout {
        property string label
        property string value
        width: parent ? parent.width : 0
        Label { text: label; Layout.fillWidth: true }
        Label { text: value; opacity: 0.7; visible: value !== "" }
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

    // Connect an Agent: everything an agent needs to be seen, in one place. Step 1 is the model's address from
    // where the agent runs (inside a container 127.0.0.1 is the container itself), step 2 the reporter that tells
    // Tokenmeter who is calling, step 3 a prompt; the live checks on the right turn green as each part arrives.
    // Nothing is sent to test it: Tokenmeter only watches what the agent sends anyway.
    Dialog {
        id: setupDialog
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        width: Math.min(1000, page.width - 40)
        height: Math.min(implicitHeight, page.height - 40)
        title: "Connect an Agent"
        standardButtons: Dialog.Close
        property string agent: ""
        // "here", "docker" or "remote".
        property string place: "here"
        // On this computer, the agent's folder is chosen by hand (it isn't in its usual one).
        property bool choosingFolder: false
        property string message: ""
        property bool failed: false
        property string machineName: ""
        property string address: ""
        // When the window opened, in seconds: the checks count what arrived after it.
        property real openedAt: 0
        property string server: ""
        property var connect: ({ servers: [], server: "", address: null, checks: [], hint: null })
        // The proxy opened for guests from here, so that Undo can put it back: { id, created }.
        property var openedProxy: null
        property string proxyMessage: ""
        readonly property var network: backend.agents.network || ({ accepting: false, addresses: [], commands: {}, port: 7733 })
        readonly property string nameOption: machineName.trim() !== "" ? " --name '" + machineName.trim().replace(/'/g, "'\\''") + "'" : ""
        readonly property var reporter: (backend.agents.reporters || []).filter(function (r) { return r.id === setupDialog.agent })[0] || null
        readonly property var picked: connect.servers.filter(function (s) { return s.id === connect.server })[0] || null
        readonly property var latest: {
            var found = null
            var list = backend.agents.elsewhere || []
            for (var i = 0; i < list.length; i++) if (list[i].agent === agent) found = list[i]
            return found
        }

        function refresh() {
            if (!visible) return
            backend.get("/agents/connect?agent=" + encodeURIComponent(agent) + "&place=" + place + "&server=" + encodeURIComponent(server)
                        + "&opened=" + openedAt, function (answer) { setupDialog.connect = answer })
        }
        function openToGuests() {
            if (!picked) return
            backend.send("POST", "/agents", { action: "openToGuests", port: picked.port }, function (error, answer) {
                if (error) { setupDialog.proxyMessage = error; return }
                setupDialog.openedProxy = answer
                setupDialog.proxyMessage = ""
                setupDialog.refresh()
            })
        }
        function undoOpen() {
            if (!openedProxy) return
            backend.send("POST", "/agents", { action: "undoOpen", proxy: openedProxy.id, created: openedProxy.created }, function () {
                setupDialog.openedProxy = null
                setupDialog.refresh()
            })
        }

        onAboutToShow: {
            message = ""; failed = false; machineName = ""; proxyMessage = ""; openedProxy = null
            openedAt = Math.floor(Date.now() / 1000)
            if (address === "" || network.addresses.indexOf(address) < 0) address = network.addresses.length > 0 ? network.addresses[0] : ""
            folderField.text = reporter && !(reporter.location === "usual" && reporter.state === "missing") ? reporter.home : ""
            refresh()
        }
        onAgentChanged: { if (visible) { folderField.text = reporter && !(reporter.location === "usual" && reporter.state === "missing") ? reporter.home : ""; refresh() } }
        onPlaceChanged: refresh()
        onServerChanged: refresh()
        Timer { interval: 3000; repeat: true; running: setupDialog.visible; onTriggered: setupDialog.refresh() }

        contentItem: Flickable {
            implicitHeight: dialogBody.implicitHeight
            contentHeight: dialogBody.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}

        ColumnLayout {
            id: dialogBody
            width: setupDialog.availableWidth
            spacing: 14

            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.7
                text: "One place for everything an agent needs: an address to call the model at, and a way to tell Tokenmeter who is calling."
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Label { text: "Agent" }
                ComboBox {
                    Layout.preferredWidth: 200
                    model: backend.agents.reporters || []
                    textRole: "title"; valueRole: "id"
                    currentIndex: indexOfValue(setupDialog.agent)
                    onActivated: setupDialog.agent = currentValue
                }
                Label { text: "It runs"; Layout.leftMargin: 10 }
                Button { text: "On This Computer"; highlighted: setupDialog.place === "here"; onClicked: setupDialog.place = "here" }
                Button { text: "In a Docker Container"; highlighted: setupDialog.place === "docker"; onClicked: setupDialog.place = "docker" }
                Button { text: "On a VM or Another Computer"; highlighted: setupDialog.place === "remote"; onClicked: setupDialog.place = "remote" }
                Item { Layout.fillWidth: true }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 16

                // The steps.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 3
                    Layout.alignment: Qt.AlignTop
                    spacing: 12

                    Card {
                        Layout.fillWidth: true
                        Step {
                            number: 1
                            Label { text: "Point the agent at the model"; font.bold: true }
                            RowLayout {
                                width: parent.width
                                visible: setupDialog.connect.servers.length > 1
                                Label { text: "Model"; opacity: 0.7 }
                                ComboBox {
                                    Layout.fillWidth: true
                                    model: setupDialog.connect.servers
                                    textRole: "title"; valueRole: "id"
                                    currentIndex: indexOfValue(setupDialog.connect.server)
                                    onActivated: setupDialog.server = currentValue
                                }
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; opacity: 0.7
                                visible: setupDialog.connect.servers.length === 0
                                text: "No model server is running on this computer. Start one, and its address shows here."
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap
                                visible: setupDialog.connect.address !== null && setupDialog.connect.address.url !== ""
                                text: (setupDialog.place === "here" ? "Use this as the model's address (the base URL):"
                                       : setupDialog.place === "docker" ? "In the container, use this as the model's address:"
                                       : "There, use this as the model's address:")
                            }
                            CopyLine { visible: text !== ""; text: setupDialog.connect.address ? setupDialog.connect.address.url : "" }
                            Repeater {
                                model: setupDialog.connect.address ? setupDialog.connect.address.alternatives : []
                                CopyLine { text: modelData }
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                                visible: text !== ""
                                text: setupDialog.connect.address ? setupDialog.connect.address.note : ""
                            }
                            // A model that answers this computer only: Tokenmeter's proxy, opened to guests, reaches it.
                            Button {
                                visible: setupDialog.connect.address !== null && setupDialog.connect.address.needsProxy
                                highlighted: true
                                text: "Open Port " + (setupDialog.picked ? setupDialog.picked.port : "") + " to "
                                      + (setupDialog.place === "docker" ? "Containers" : "VMs and Other Computers") + " Through Tokenmeter"
                                onClicked: setupDialog.openToGuests()
                            }
                            RowLayout {
                                width: parent.width
                                visible: setupDialog.openedProxy !== null
                                Label {
                                    Layout.fillWidth: true; wrapMode: Text.Wrap; color: page.tones.green
                                    text: "✓ Tokenmeter's proxy on port " + (setupDialog.picked && setupDialog.picked.proxyPort ? setupDialog.picked.proxyPort : "")
                                          + " now passes requests on to the model, and answers containers, VMs and this network's computers (it was this computer only)."
                                }
                                Button { text: "Undo"; onClicked: setupDialog.undoOpen() }
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 12; color: page.tones.red
                                text: setupDialog.proxyMessage; visible: text !== ""
                            }
                        }
                    }

                    Card {
                        Layout.fillWidth: true
                        Step {
                            number: 2
                            Label { text: "Let it report who is calling"; font.bold: true }

                            // On this computer: the reporter installs into the agent's folder.
                            Column {
                                width: parent.width; spacing: 8
                                visible: setupDialog.place === "here"
                                readonly property bool found: setupDialog.reporter !== null && setupDialog.reporter.state !== "missing"
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap
                                    visible: parent.found && !setupDialog.choosingFolder
                                    text: !setupDialog.reporter ? ""
                                        : setupDialog.reporter.state === "installed" ? "The reporter is installed in " + page.tilde(setupDialog.reporter.home) + "."
                                        : setupDialog.reporter.state === "outdated" ? "The reporter in " + page.tilde(setupDialog.reporter.home) + " is from an older Tokenmeter."
                                        : "Install the reporter in " + page.tilde(setupDialog.reporter.home) + "."
                                }
                                Row {
                                    spacing: 8
                                    visible: parent.found && !setupDialog.choosingFolder
                                    Button {
                                        highlighted: true
                                        visible: setupDialog.reporter !== null && setupDialog.reporter.state !== "installed"
                                        text: setupDialog.reporter && setupDialog.reporter.state === "outdated" ? "Update the Reporter" : "Install the Reporter"
                                        onClicked: page.agentAction({ id: setupDialog.agent, action: "install" }, function (error) {
                                            setupDialog.failed = !!error
                                            setupDialog.message = error ? error : "Installed. " + (setupDialog.reporter ? setupDialog.reporter.afterInstall : "")
                                        })
                                    }
                                    Button { text: "It Uses Another Folder…"; flat: true; onClicked: setupDialog.choosingFolder = true }
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap
                                    visible: !parent.found || setupDialog.choosingFolder
                                    text: setupDialog.reporter ? (parent.found ? "" : setupDialog.reporter.title + " isn't in its usual folder, " + page.tilde(setupDialog.reporter.usualHome) + ". ")
                                          + "Choose its own folder" + (setupDialog.reporter.variable ? " (what " + setupDialog.reporter.variable + " names)" : "") + "." : ""
                                }
                                TextField {
                                    id: folderField
                                    width: parent.width
                                    visible: !parent.found || setupDialog.choosingFolder
                                    placeholderText: "/path/to/the/agent's/folder"; font.family: "monospace"
                                }
                                Row {
                                    spacing: 8
                                    visible: !parent.found || setupDialog.choosingFolder
                                    Button {
                                        text: "Use This Folder and Install"; highlighted: true
                                        enabled: folderField.text.trim() !== ""
                                        onClicked: page.agentAction({ id: setupDialog.agent, action: "locate", folder: folderField.text.trim() }, function (error) {
                                            if (error) { setupDialog.failed = true; setupDialog.message = error; return }
                                            page.agentAction({ id: setupDialog.agent, action: "install" }, function (error) {
                                                setupDialog.failed = !!error
                                                setupDialog.choosingFolder = !!error
                                                setupDialog.message = error ? error : "Installed. " + (setupDialog.reporter ? setupDialog.reporter.afterInstall : "")
                                            })
                                        })
                                    }
                                    Button {
                                        text: "Use the Usual Folder"; flat: true
                                        visible: setupDialog.reporter !== null && setupDialog.reporter.location === "chosen"
                                        onClicked: page.agentAction({ id: setupDialog.agent, action: "locate", folder: "" }, function () {
                                            folderField.text = ""; setupDialog.message = ""; setupDialog.choosingFolder = false
                                        })
                                    }
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 12
                                    text: setupDialog.message; visible: text !== ""
                                    color: setupDialog.failed ? page.tones.red : page.tones.green
                                }
                            }

                            // A Docker container: it shares Tokenmeter's folder.
                            Column {
                                width: parent.width; spacing: 8
                                visible: setupDialog.place === "docker"
                                Label { width: parent.width; wrapMode: Text.Wrap; text: "Add this to docker run, so the container shares Tokenmeter's folder:" }
                                CopyLine { text: backend.agents.kit ? backend.agents.kit.dockerOption : "" }
                                Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6; text: "or, in a compose file, under the service's volumes:" }
                                CopyLine { text: backend.agents.kit ? backend.agents.kit.composeLine : "" }
                                Label { width: parent.width; wrapMode: Text.Wrap; text: "Then, inside the container:" }
                                CopyLine { text: setupDialog.reporter ? setupDialog.reporter.dockerCommand + setupDialog.nameOption : "" }
                                RowLayout {
                                    width: parent.width
                                    Label { text: "Name it"; opacity: 0.7 }
                                    TextField { Layout.fillWidth: true; placeholderText: "the container's host name"; text: setupDialog.machineName; onTextEdited: setupDialog.machineName = text }
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                                    text: "No network and no port to open: the container writes to the same reports folder this computer reads. The container needs python3; run the command again when the container is made anew, or add it to the image."
                                }
                            }

                            // A VM or another computer: reports come over the network, with a key.
                            Column {
                                width: parent.width; spacing: 8
                                visible: setupDialog.place === "remote"
                                RowLayout {
                                    width: parent.width
                                    Label { text: "Accept Agent Reports From Other Machines"; Layout.fillWidth: true }
                                    Switch {
                                        checked: setupDialog.network.accepting
                                        onToggled: page.agentAction({ action: "network", on: checked })
                                    }
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                                    text: "Lets other machines read this computer's status endpoint (port " + setupDialog.network.port + "), as Let Other Machines Read It does, and post reports only with the key in the command below."
                                }
                                Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 12; color: page.tones.red; text: setupDialog.network.problem || ""; visible: text !== "" }
                                Column {
                                    width: parent.width; spacing: 8
                                    enabled: setupDialog.network.accepting
                                    opacity: enabled ? 1 : 0.5
                                    RowLayout {
                                        width: parent.width
                                        Label { text: "On the VM or computer, run this. It reaches this computer at"; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                        ComboBox {
                                            Layout.preferredWidth: 180
                                            model: setupDialog.network.addresses
                                            currentIndex: Math.max(0, setupDialog.network.addresses.indexOf(setupDialog.address))
                                            onActivated: setupDialog.address = currentText
                                        }
                                    }
                                    CopyLine { text: (setupDialog.network.commands[setupDialog.agent] || "").replace("{address}", setupDialog.address) + setupDialog.nameOption }
                                    RowLayout {
                                        width: parent.width
                                        Label { text: "Name it"; opacity: 0.7 }
                                        TextField { Layout.fillWidth: true; placeholderText: "its host name"; text: setupDialog.machineName; onTextEdited: setupDialog.machineName = text }
                                        Button {
                                            text: "New Key"; flat: true
                                            ToolTip.visible: hovered; ToolTip.text: "Machines set up with the old key stop being heard until they are set up again."
                                            onClicked: page.agentAction({ action: "newKey" })
                                        }
                                    }
                                    Label {
                                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                                        text: "It downloads the reporter from this computer, installs it, and has it send reports here instead of writing a file. It needs python3 and curl there."
                                    }
                                }
                            }
                        }
                    }

                    Card {
                        Layout.fillWidth: true
                        Step {
                            number: 3
                            Label { text: "Restart the agent and send it one prompt"; font.bold: true }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; opacity: 0.8
                                text: "The checks on the right turn green as each part arrives. Nothing is sent to test it: Tokenmeter only watches what the agent sends anyway."
                            }
                        }
                    }
                }

                // The live checks, and what to try when one stays grey.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 2
                    Layout.alignment: Qt.AlignTop
                    spacing: 12
                    Card {
                        Layout.fillWidth: true
                        Column {
                            width: parent.width; spacing: 12
                            Label { text: "Live Check"; font.bold: true }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; opacity: 0.6
                                visible: setupDialog.connect.checks.length === 0
                                text: "Starts once a model is running."
                            }
                            Repeater {
                                model: setupDialog.connect.checks
                                RowLayout {
                                    width: parent.width
                                    spacing: 10
                                    Item {
                                        Layout.alignment: Qt.AlignTop
                                        Layout.topMargin: 2
                                        width: 14; height: 14
                                        Label { anchors.centerIn: parent; visible: modelData.done; text: "✓"; color: page.tones.green; font.bold: true }
                                        Rectangle {
                                            anchors.fill: parent; visible: !modelData.done
                                            radius: 7; color: "transparent"; border.width: 1.5; border.color: page.tones.amber
                                        }
                                    }
                                    Column {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.title }
                                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.detail; font.pixelSize: 11; opacity: 0.6 }
                                    }
                                }
                            }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        visible: setupDialog.connect.hint !== null
                        implicitHeight: hintColumn.implicitHeight + 28
                        radius: 10
                        color: Qt.rgba(page.tones.amber.r, page.tones.amber.g, page.tones.amber.b, 0.08)
                        border.color: Qt.rgba(page.tones.amber.r, page.tones.amber.g, page.tones.amber.b, 0.45)
                        Column {
                            id: hintColumn
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                            spacing: 6
                            Label { text: setupDialog.connect.hint ? setupDialog.connect.hint.title : ""; color: page.tones.amber; font.bold: true }
                            Label { width: parent.width; wrapMode: Text.Wrap; text: setupDialog.connect.hint ? setupDialog.connect.hint.text : "" }
                        }
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                        visible: setupDialog.latest !== null && setupDialog.place !== "here"
                        text: setupDialog.latest ? "Last heard from " + setupDialog.latest.machine + ": " + setupDialog.latest.status : ""
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                        text: "Can't install anything there? An agent can also write the report lines itself; agents/README.md describes them."
                    }
                }
            }
        }
        }
    }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            spacing: 2
            Label { text: "Settings"; font.pixelSize: 26; font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.6
                text: backend.connected ? "Kept by the Tokenmeter service, so they hold whether or not this window is open."
                                        : "The Tokenmeter service isn't running, so settings can't be read or changed."
            }
        }

        Section {
            title: "Monitor"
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
            title: "History"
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
            part: "status"
            note: "Lets other programs read Tokenmeter's figures: `/status` (JSON) and `/metrics` (Prometheus), and the `tokenmeter` command (`tokenmeter status`, `tokenmeter tps`). It is always on for this computer, read-only and has no key. Other machines can read those two only once you let them, which another machine's Tokenmeter needs to show this one; anyone who can reach the port can then read the model names, speeds and token counts."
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
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                text: "Also lets those machines read this computer's Usage and Performance history (tokens by day, model and client, and the log of finished requests), so a Tokenmeter that has added this computer can show it with its own. Off unless you switch it on."
            }
            RowLayout {
                width: parent.width
                spacing: 10
                Label { text: "Address"; Layout.fillWidth: true }
                Label {
                    font.family: "monospace"; font.pixelSize: 12; opacity: 0.8
                    text: page.settings.shareStatus === true ? page.sharedAddress : "http://127.0.0.1:" + (page.settings.statusPort || 7733) + "/status"
                }
                Button {
                    text: "Copy"; flat: true
                    onClicked: page.copy(page.settings.shareStatus === true ? page.sharedAddress : "http://127.0.0.1:" + (page.settings.statusPort || 7733) + "/status")
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                visible: page.settings.shareStatus === true
                text: "On the other machine, add this computer as " + ((page.settings.addresses || []).concat(page.settings.host ? [page.settings.host + ".local"] : [])).join(" or ")
                      + ((page.settings.statusPort || 7733) !== 7733 ? ", with :" + page.settings.statusPort + " after it" : "") + ". A firewall on this computer has to allow port " + (page.settings.statusPort || 7733) + "."
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.settings.statusProblem || ""; visible: text !== ""; color: page.tones.red; font.pixelSize: 12 }
        }

        Section {
            title: "Other Machines"
            part: "machines"
            note: "Machines running Tokenmeter, on a Mac or on Linux, with their status endpoint open to other machines. Each shows on the Monitor with its GPU, memory, speed and servers, and one that shares its usage history joins Usage and Performance. Add a port after a colon if it isn't 7733."
            Repeater {
                model: backend.machines
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.address; Layout.fillWidth: true; elide: Text.ElideMiddle }
                    Label {
                        font.pixelSize: 11; opacity: 0.6
                        Layout.maximumWidth: parent.width * 0.6; elide: Text.ElideRight
                        text: !modelData.online ? "No answer" + (modelData.problem ? ": " + modelData.problem : "")
                              : (modelData.report ? modelData.report.host : "Online")
                              + (modelData.sharesHistory === true ? "  ·  shares usage history" : "")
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
                TextField { id: machine; placeholderText: "Add a machine, such as studio.local or 192.168.1.20"; Layout.fillWidth: true; onAccepted: parent.add(); onTextEdited: page.machineProblem = "" }
                Button { text: "Add"; enabled: machine.text.trim() !== ""; onClicked: parent.add() }
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.machineProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: 12 }
        }

        Section {
            title: "Proxy"
            part: "proxy"
            note: "Point an app at the proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. A proxy answers this computer only until you open it to Docker, VMs and other machines; then it also answers on this computer's network addresses, to local and private addresses only."
            Repeater {
                model: page.proxies
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.clientURL + "  →  " + modelData.target; font.family: "monospace"; font.pixelSize: 12 }
                        RowLayout {
                            spacing: 6
                            Switch {
                                checked: modelData.network === true
                                onToggled: backend.send("POST", "/proxies/network", { id: modelData.id, network: checked }, function (error, answer) {
                                    page.proxyProblem = error
                                    if (answer) page.proxies = answer.proxies || []
                                })
                            }
                            Label { text: "Open to Docker, VMs and other machines"; font.pixelSize: 12 }
                        }
                        Repeater {
                            model: modelData.networkURLs || []
                            RowLayout {
                                spacing: 6
                                Label { text: modelData; font.family: "monospace"; font.pixelSize: 11 }
                                Button { text: "Copy"; flat: true; onClicked: page.copy(modelData) }
                            }
                        }
                        Label {
                            width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 11; opacity: 0.6
                            visible: modelData.network === true
                            text: "A Docker container usually reaches this computer at 172.17.0.1, a libvirt VM at 192.168.122.1. Anyone on your local network can send requests through it to " + modelData.target + ". Your firewall may need port " + modelData.listenPort + " opened."
                        }
                        Label { text: modelData.problem || ""; visible: text !== ""; color: page.tones.red; font.pixelSize: 11 }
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
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.proxyProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: 12 }
        }

        Section {
            title: "Coding Agents on This Computer"
            part: "agents"
            note: "A reporter is a small extension or a set of hooks that tells Tokenmeter about each request the agent makes: the server, the model, the tokens and the time it took. Tokenmeter then counts those tokens under the agent's name and shows its requests on the Monitor and Sessions pages. Prompts and replies are never written. Hooks run python3. Restart the agent after installing.\n\nAny agent or script can report by adding lines to a file in the reports folder. The format is described in agents/README.md of the Tokenmeter repository."
            Button {
                text: "Connect an Agent…"; highlighted: true
                onClicked: {
                    var here = (backend.agents.reporters || []).filter(function (r) { return r.state !== "missing" })
                    page.openSetup(here.length > 0 ? here[0].id : "claude-code", "here")
                }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; opacity: 0.6
                text: "No coding agent was found in its usual folder. Set one up below."
                visible: (backend.agents.reporters || []).filter(function (r) { return r.state !== "missing" }).length === 0
            }
            Repeater {
                model: (backend.agents.reporters || []).filter(function (r) { return r.state !== "missing" })
                RowLayout {
                    id: reporter
                    width: parent.width
                    spacing: 10
                    function act(action) { page.agentAction({ id: modelData.id, action: action }) }
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.title }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.coverage || ""; font.pixelSize: 11; opacity: 0.6; visible: text !== "" }
                        Label { text: page.tilde(modelData.file); font.pixelSize: 11; opacity: 0.6 }
                        Label {
                            font.pixelSize: 11; opacity: 0.6
                            text: modelData.location === "chosen" ? "In the folder you chose"
                                : modelData.location === "variable" ? "Found through " + modelData.variable : ""
                            visible: text !== ""
                        }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.afterInstall || ""; font.pixelSize: 11; opacity: 0.6; visible: modelData.state === "installed" && text !== "" }
                    }
                    Label { text: "Reporting"; color: page.tones.green; visible: modelData.state === "installed" }
                    Button { text: modelData.state === "outdated" ? "Update" : "Install"; visible: modelData.state === "notInstalled" || modelData.state === "outdated"; onClicked: reporter.act("install") }
                    Button { text: "Remove"; flat: true; visible: modelData.state === "installed" || modelData.state === "outdated"; onClicked: reporter.act("remove") }
                    Button {
                        text: "…"; flat: true
                        onClicked: moreMenu.open()
                        Menu {
                            id: moreMenu
                            MenuItem { text: "Choose Another Folder…"; onTriggered: page.openSetup(modelData.id, "folder") }
                            MenuItem {
                                text: "Use the Usual Folder"; visible: modelData.location === "chosen"; height: visible ? implicitHeight : 0
                                onTriggered: page.agentAction({ id: modelData.id, action: "locate", folder: "" })
                            }
                            MenuItem { text: "Set Up in a Docker Container…"; onTriggered: page.openSetup(modelData.id, "docker") }
                            MenuItem { text: "Set Up on a VM or Another Computer…"; onTriggered: page.openSetup(modelData.id, "remote") }
                        }
                    }
                }
            }
            Line { label: "Reports Folder"; value: page.tilde(backend.agents.folder) }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.agentProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: 12 }
        }

        Section {
            title: "Coding Agents Elsewhere"
            note: "Agents in a Docker container, a VM or on another computer show here once they are set up, and turn green on their first request."
            Repeater {
                model: backend.agents.elsewhere || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.title }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.placeTitle + " " + modelData.machine + " · " + modelData.status; font.pixelSize: 11; opacity: 0.6 }
                    }
                    Pill { text: modelData.placePill; tone: page.tones.violet }
                    Pill { text: modelData.reporting ? "Reporting" : "Waiting"; tone: modelData.reporting ? page.tones.green : page.tones.amber }
                    Button {
                        text: "Forget"; flat: true
                        ToolTip.visible: hovered; ToolTip.text: "Takes it off this list. Run setup.py remove there to stop it reporting."
                        onClicked: page.agentAction({ id: modelData.id, action: "forget" })
                    }
                }
            }
            Button {
                text: "Connect an Agent Elsewhere…"
                onClicked: {
                    var here = (backend.agents.reporters || []).filter(function (r) { return r.state !== "missing" })
                    page.openSetup(here.length > 0 ? here[0].id : "claude-code", "docker")
                }
            }
        }

        Section {
            title: "Not Found on This Computer · " + page.missingAgents.length
            visible: page.missingAgents.length > 0
            note: "An agent counts as found when its usual folder is there. Set Up… points Tokenmeter at another folder, or installs the reporter in a Docker container or a VM."
            Button { text: page.showMissing ? "Hide Them" : "Show Them"; flat: true; onClicked: page.showMissing = !page.showMissing }
            Repeater {
                model: page.showMissing ? page.missingAgents : []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.title }
                        Label { text: "Looked in " + page.tilde(modelData.home); font.pixelSize: 11; opacity: 0.6 }
                    }
                    Button { text: "Set Up…"; onClicked: page.openSetup(modelData.id, "folder") }
                }
            }
        }

        Section {
            title: "Gizmo Rewards"
            part: "gizmo"
            visible: page.gizmo !== null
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
                Label { text: page.gizmo ? page.gizmo.settings.calibration : ""; font.pixelSize: 11; opacity: 0.6; Layout.fillWidth: true; wrapMode: Text.Wrap }
                Button { text: "Recalibrate"; onClicked: page.tellGizmo("recalibrate", "") }
            }
        }

        Section {
            title: "Gizmo Personality"
            visible: page.gizmo !== null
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
                Label { text: "Forget which rewards you've seen and recount them from your usage history (unlocked accessories stay)"; Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.7 }
                Button { text: "Reset Gizmo…"; onClicked: resetDialog.open() }
            }
        }

        Section {
            title: "Gizmo on Other Machines"
            visible: page.gizmo !== null && (page.gizmo.settings.sync || []).length > 0
            Repeater {
                model: page.gizmo ? (page.gizmo.settings.sync || []) : []
                Label { width: parent.width; wrapMode: Text.Wrap; text: modelData }
            }
        }

        Section {
            title: "About"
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
                width: parent.width; wrapMode: Text.Wrap; opacity: 0.7
                text: "A performance monitor for the inference servers on your computer: " + backend.kinds.map(function (kind) { return kind.name }).join(", ") + "."
            }
            Label {
                text: "<a href='https://github.com/tokenmeter1/Tokenmeter'>Tokenmeter on GitHub</a>"; linkColor: palette.highlight
                onLinkActivated: function (link) { Qt.openUrlExternally(link) }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }
    }

    // Copies text: QML has no clipboard of its own, but a text field does.
    TextEdit { id: clipboard; visible: false }
}
