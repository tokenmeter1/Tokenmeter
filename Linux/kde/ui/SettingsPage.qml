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
    property var proxies: []
    property var gizmo: null
    property string proxyProblem: ""
    property string agentProblem: ""

    function load() {
        backend.get("/settings", function (answer) { page.settings = answer })
        backend.get("/proxies", function (answer) { page.proxies = answer.proxies || [] })
        backend.get("/gizmo", function (answer) { page.gizmo = answer })
        backend.refreshAgents()
    }
    onActiveChanged: if (active) load()
    Component.onCompleted: load()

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
            title: "History"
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
                TextField { id: machine; placeholderText: "Add a machine, such as studio.local or 192.168.1.20"; Layout.fillWidth: true; onAccepted: parent.add() }
                Button { text: "Add"; enabled: machine.text.trim() !== ""; onClicked: parent.add() }
            }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.machineProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: 12 }
        }

        Section {
            title: "Proxy"
            note: "Point an app at the proxy's address instead of the server's, and Tokenmeter passes its requests on unchanged while noting which app sent each, how long the first token took and how many tokens went by. That names the clients on the Usage page and counts use for servers that don't report it (Ollama, LM Studio). Nothing of the requests or answers is kept. The proxy answers this computer only."
            Repeater {
                model: page.proxies
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.clientURL + "  →  " + modelData.target; font.family: "monospace"; font.pixelSize: 12 }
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
            title: "Coding Agents"
            note: "A reporter is a small extension or a set of hooks that tells Tokenmeter about each request the agent makes: the server, the model, the tokens and the time it took. Tokenmeter then counts those tokens under the agent's name and shows its requests on the Monitor and Sessions pages. Prompts and replies are never written. Hooks run python3. Restart the agent after installing.\n\nAny agent or script can report by adding lines to a file in the reports folder. The format is described in agents/README.md of the Tokenmeter repository."
            Repeater {
                model: backend.agents.reporters || []
                RowLayout {
                    id: reporter
                    width: parent.width
                    spacing: 10
                    function act(action) {
                        backend.send("POST", "/agents", { id: modelData.id, action: action }, function (error, answer) {
                            page.agentProblem = error
                            if (answer) backend.agents = answer
                        })
                    }
                    Column {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.title }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.coverage || ""; font.pixelSize: 11; opacity: 0.6; visible: text !== "" }
                        Label { text: page.tilde(modelData.file); font.pixelSize: 11; opacity: 0.6; visible: modelData.state !== "missing" }
                        Label { width: parent.width; wrapMode: Text.Wrap; text: modelData.afterInstall || ""; font.pixelSize: 11; opacity: 0.6; visible: modelData.state === "installed" && text !== "" }
                    }
                    Label { text: "Not found on this computer"; opacity: 0.6; visible: modelData.state === "missing" }
                    Label { text: "Reporting"; color: page.tones.green; visible: modelData.state === "installed" }
                    Button { text: modelData.state === "outdated" ? "Update" : "Install"; visible: modelData.state === "notInstalled" || modelData.state === "outdated"; onClicked: reporter.act("install") }
                    Button { text: "Remove"; flat: true; visible: modelData.state === "installed" || modelData.state === "outdated"; onClicked: reporter.act("remove") }
                }
            }
            Line { label: "Reports Folder"; value: page.tilde(backend.agents.folder) }
            Label { width: parent.width; wrapMode: Text.Wrap; text: page.agentProblem; visible: text !== ""; color: page.tones.red; font.pixelSize: 12 }
        }

        Section {
            title: "Gizmo Rewards"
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
                Label { text: "Forget which rewards you've seen and recount them from your usage history"; Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: 0.7 }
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
            note: "Tokenmeter is independent of the projects whose servers it watches, and everything it counts stays on this computer."
            Line { label: "Tokenmeter"; value: page.settings.version ? "Version " + page.settings.version : "for Linux" }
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
