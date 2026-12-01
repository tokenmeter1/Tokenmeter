import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Agents, a page of the App section: the coding agents on this computer and elsewhere that report to Tokenmeter,
// and Connect an Agent. It was a section of Settings until Settings was split into its six sections.
Flickable {
    id: page
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    // Whether this page is the one showing; it reads the agents again each time it is opened.
    property bool active: false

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
    // Connect an Agent, on the first agent found here (from Welcome and the command palette), or in a container or
    // on another computer when Insights found one that isn't named ("docker" or "remote").
    function connectAgent(place) {
        var reporters = backend.agents.reporters || []
        var here = reporters.filter(function (r) { return r.state !== "missing" })
        openSetup(here.length > 0 ? here[0].id : reporters.length > 0 ? reporters[0].id : "claude-code",
                  place === "docker" || place === "remote" ? place : "here")
    }

    // The MCP servers the agents named, and where each runs (`GET /tools`).
    property var tools: ({})
    // The MCP servers in the agents' settings files here (`GET /mcp-proxies/settings`), and what went wrong
    // putting one behind the MCP Proxy.
    property var wired: ({})
    property string wiredProblem: ""
    function load() {
        backend.refreshAgents()
        backend.get("/tools", function (answer) { if (answer) page.tools = answer })
        backend.get("/mcp-proxies/settings", function (answer) { if (answer) page.wired = answer })
    }
    Timer { interval: 10000; repeat: true; running: page.active && page.visible; onTriggered: {
            backend.get("/tools", function (answer) { if (answer) page.tools = answer })
            backend.get("/mcp-proxies/settings", function (answer) { if (answer) page.wired = answer })
        }
    }
    onActiveChanged: if (active) load()
    Component.onCompleted: {
        load()
        // `--page agents --connect docker` opens Connect an Agent on that place (for screenshots and docs).
        var at = Qt.application.arguments.indexOf("--connect")
        if (at >= 0 && at + 1 < Qt.application.arguments.length) Qt.callLater(function () {
            page.openSetup((backend.agents.reporters || []).length > 0 ? backend.agents.reporters[0].id : "oh-my-pi", Qt.application.arguments[at + 1])
        })
    }

    function copy(text) { clipboard.text = text; clipboard.selectAll(); clipboard.copy() }
    // "~/.omp/…" for a path in the home folder.
    function tilde(path) { return path ? path.replace(/^\/(home\/[^\/]+|root)/, "~") : "" }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(820, width - 48)


    component Section: Card {
        property string title
        // Its name for `reveal` (Welcome, the command palette): "alerts", "machines"…
        property string part
        property string note
        default property alias rows: body.data
        Layout.fillWidth: true
        Column {
            width: parent.width; spacing: 12
            Label { text: title; font.bold: true }
            Column { id: body; width: parent.width; spacing: 8 }
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: note; visible: note !== "" }
        }
    }

    // A small coloured label, such as "Docker" or "Reporting".
    component Pill: Rectangle {
        property alias text: pillLabel.text
        property color tone
        implicitWidth: pillLabel.implicitWidth + 14; implicitHeight: pillLabel.implicitHeight + 4
        radius: height / 2
        color: Qt.rgba(tone.r, tone.g, tone.b, 0.14)
        Label { id: pillLabel; anchors.centerIn: parent; color: parent.tone; font.pixelSize: Look.px(11) }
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
                color: palette.text; font.family: "monospace"; font.pixelSize: Look.px(11)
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
            Label { anchors.centerIn: parent; text: parent.parent.number; font.pixelSize: Look.px(11); font.bold: true }
        }
        Column { id: stepBody; Layout.fillWidth: true; spacing: 6 }
    }

    component Line: RowLayout {
        property string label
        property string value
        width: parent ? parent.width : 0
        Label { text: label; Layout.fillWidth: true }
        Label { text: value; opacity: Look.dim(0.7); visible: value !== "" }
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
            for (var i = 0; i < list.length; i++) if (list[i].agent === agent && !list[i].via) found = list[i]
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
                                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6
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
                                    text: "✓ Tokenmeter's Engine Proxy on port " + (setupDialog.picked && setupDialog.picked.proxyPort ? setupDialog.picked.proxyPort : "")
                                          + " now passes requests on to the model, and answers containers, VMs and this network's computers (it was this computer only)."
                                }
                                Button { text: "Undo"; onClicked: setupDialog.undoOpen() }
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.red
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
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12)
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
                                Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6; text: "or, in a compose file, under the service's volumes:" }
                                CopyLine { text: backend.agents.kit ? backend.agents.kit.composeLine : "" }
                                Label { width: parent.width; wrapMode: Text.Wrap; text: "Then, inside the container:" }
                                CopyLine { text: setupDialog.reporter ? setupDialog.reporter.dockerCommand + setupDialog.nameOption : "" }
                                RowLayout {
                                    width: parent.width
                                    Label { text: "Name it"; opacity: 0.7 }
                                    TextField { Layout.fillWidth: true; placeholderText: "the container's host name"; text: setupDialog.machineName; onTextEdited: setupDialog.machineName = text }
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6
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
                                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6
                                    text: "Lets other machines read this computer's status endpoint (port " + setupDialog.network.port + "), as it does unless Keep This Machine to Itself is on, and post reports only with the key in the command below."
                                }
                                Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(12); color: page.tones.red; text: setupDialog.network.problem || ""; visible: text !== "" }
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
                                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6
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
                                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.detail; font.pixelSize: Look.px(11); opacity: 0.6 }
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
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6
                        visible: setupDialog.latest !== null && setupDialog.place !== "here"
                        text: setupDialog.latest ? "Last heard from " + setupDialog.latest.machine + ": " + setupDialog.latest.status : ""
                    }
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.6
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
            Label { text: "Agents"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.6
                text: "Coding agents that tell Tokenmeter who is calling your servers."
            }
        }

        Section {
            title: "Coding Agents on This Computer"
            objectName: "figure:agents.here"
            note: "A reporter is a small extension or a set of hooks that tells Tokenmeter about each request the agent makes: the server, the model, the tokens and the time it took. Tokenmeter then counts those tokens under the agent's name and shows its requests on the Monitor and Sessions pages. Prompts and replies are never written. Hooks run python3. Restart the agent after installing.\n\nAny agent or script can report by adding lines to a file in the reports folder. The format is described in agents/README.md of the Tokenmeter repository."
            Button {
                objectName: "figure:agents.connect"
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
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.coverage || ""; font.pixelSize: Look.px(11); opacity: 0.6; visible: text !== "" }
                        Label { text: page.tilde(modelData.file); font.pixelSize: Look.px(11); opacity: 0.6 }
                        Label {
                            font.pixelSize: Look.px(11); opacity: 0.6
                            text: modelData.location === "chosen" ? "In the folder you chose"
                                : modelData.location === "variable" ? "Found through " + modelData.variable : ""
                            visible: text !== ""
                        }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.afterInstall || ""; font.pixelSize: Look.px(11); opacity: 0.6; visible: modelData.state === "installed" && text !== "" }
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
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.agentProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }
        }

        Section {
            title: "Coding Agents Elsewhere"
            objectName: "figure:agents.elsewhere"
            note: "Agents in a Docker container, a VM or on another computer show here once they are set up, and turn green on their first request. Those that report to another machine of the mesh show too, with that machine."
            Repeater {
                model: backend.agents.elsewhere || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.title }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.placeTitle + " " + modelData.machine + (modelData.via ? " · reports to " + modelData.via : "") + " · " + modelData.status; font.pixelSize: Look.px(11); opacity: 0.6 }
                    }
                    Pill { text: modelData.placePill; tone: page.tones.violet }
                    Pill { text: modelData.reporting ? "Reporting" : "Waiting"; tone: modelData.reporting ? page.tones.green : page.tones.amber }
                    Button {
                        visible: !modelData.via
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
            title: "MCP Servers"
            objectName: "figure:agents.mcp"
            part: "tools"
            visible: (page.tools.servers || []).length > 0 || (page.tools.hosted || []).length > 0 || (page.wired.servers || []).length > 0
            note: "The servers your agents are set up with, as their reporters sent them: a name and where it runs, never arguments, headers or keys. Sessions splits tool time by these servers. A server on a machine of the mesh shows the process behind its port."
            Repeater {
                model: page.tools.servers || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.name }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.detail + "  ·  used by " + (modelData.agents || []).join(", "); font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                        Label { visible: (modelData.split || "") !== ""; width: parent.width; wrapMode: Text.Wrap; text: modelData.split || ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    }
                    Pill {
                        text: modelData.kind === "outside" ? "Outside the Mesh" : modelData.kind === "elsewhere" ? "In No Mesh" : modelData.host === "" ? "Started by the Agent" : modelData.kind === "member" ? "Tool Host" : "This Machine"
                        tone: modelData.kind === "outside" || modelData.kind === "elsewhere" ? page.tones.grey : modelData.host === "" ? page.tones.violet
                              : modelData.process && !modelData.process.listening ? page.tones.amber : page.tones.green
                    }
                }
            }
            Label {
                visible: (page.tools.hosted || []).length > 0
                text: "On this machine, for agents on other machines"; font.pixelSize: Look.px(12); opacity: Look.dim(0.75)
            }
            Repeater {
                model: page.tools.hosted || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.name }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: "port " + modelData.port + "  ·  " + modelData.detail + "  ·  asked by " + modelData.by; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    }
                    Pill { text: modelData.process && modelData.process.listening ? "Listening" : "Not Listening"; tone: modelData.process && modelData.process.listening ? page.tones.green : page.tones.amber }
                }
            }
            Label {
                visible: (page.wired.servers || []).length > 0
                text: "In your agents' settings on this machine"; font.pixelSize: Look.px(12); opacity: Look.dim(0.75)
            }
            Repeater {
                model: page.wired.servers || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.name }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.title + "  ·  " + modelData.shown + "  ·  " + modelData.file; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    }
                    Pill { visible: modelData.proxied; text: "Through the MCP Proxy"; tone: page.tones.green }
                    Button {
                        text: modelData.action
                        flat: modelData.proxied
                        ToolTip.visible: hovered
                        ToolTip.text: modelData.proxied ? "Puts the server's own address back in " + modelData.file + "."
                            : "Changes this server's address in " + modelData.file + " so the MCP Proxy times each of its tool calls. The file as it was is kept beside it."
                        onClicked: backend.send("POST", "/mcp-proxies/rewire", { file: modelData.file, server: modelData.name, on: !modelData.proxied }, function (error, answer) {
                            page.wiredProblem = error || ""
                            if (!error && answer) page.wired = answer
                        })
                    }
                }
            }
            Label {
                visible: page.wiredProblem !== ""
                width: parent.width; wrapMode: Text.Wrap
                text: page.wiredProblem; color: page.tones.amber; font.pixelSize: Look.px(12)
            }
            Label {
                visible: (page.wired.servers || []).length > 0
                width: parent.width; wrapMode: Text.Wrap
                text: "Time Through the MCP Proxy changes that one server's address (or command) in the agent's settings file, so the MCP Proxy times each of its tool calls; the file as it was is kept beside it as a .tokenmeter-backup, and Undo puts the address back. The agent reads its settings when it starts. " + (page.wired.note || "")
                font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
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
                        Label { text: "Looked in " + page.tilde(modelData.home); font.pixelSize: Look.px(11); opacity: 0.6 }
                    }
                    Button { text: "Set Up…"; onClicked: page.openSetup(modelData.id, "folder") }
                }
            }
        }
    }

    // Copies text: QML has no clipboard of its own, but a text field does.
    TextEdit { id: clipboard; visible: false }
}
