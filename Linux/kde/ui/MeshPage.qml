import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Mesh, a page of the App section: the machines running Tokenmeter that belong together. Who is in, who wants
// in, what was found on the network, what this machine asked, and who was put away; adding a machine by its
// address; and what this machine lets the others do. It took over Other Machines and sharing from Settings.
// Everything comes from `GET /mesh` and is decided with `POST /mesh` (see Linux/MeshRoutes.swift).
Flickable {
    id: page
    readonly property var tones: Format.tones(palette.window)
    property Backend backend
    // Whether this page is the one showing; it reads the mesh again each time it is opened.
    property bool active: false
    // Asks the window for Settings on a part ("status").
    signal settingsRequested(string part)

    readonly property var mesh: backend.mesh
    property var settings: ({})
    property string problem: ""
    readonly property var members: mesh.members || []
    readonly property bool alone: members.length <= 1
    // Machines put away with Not Now, then the ignored ones.
    readonly property var putAway: (mesh.later || []).map(function (r) { return { id: r.id, name: r.name, address: r.address, ignored: false } })
                                   .concat((mesh.ignored || []).map(function (r) { return { id: r.id, name: r.name, address: r.address, ignored: true } }))

    function load() {
        backend.refreshMesh()
        backend.refreshMachines()
        backend.get("/settings", function (answer) { page.settings = answer })
        loadInstaller()
    }
    onActiveChanged: if (active) load()
    Component.onCompleted: load()

    // Installing on another machine: who is offered, the command to paste and how the installs are going.
    property var installer: ({})
    readonly property bool installing: (installer.jobs || []).some(function (job) { return job.state === "running" })
    function loadInstaller() { backend.get("/mesh/install", function (answer) { page.installer = answer }) }
    function install(host) {
        var typed = host.trim()
        if (typed === "") return
        backend.send("POST", "/mesh/install", { host: typed }, function (error, answer) {
            page.problem = error
            if (answer) page.installer = answer
        })
    }
    // Lets the other machine fetch the script and the service for half an hour, and copies the command.
    function offer() {
        backend.send("POST", "/mesh/install", { offer: true }, function (error, answer) {
            page.problem = error
            if (answer) { page.installer = answer; clipboard.text = answer.command; clipboard.selectAll(); clipboard.copy() }
        })
    }
    // Read again while an install runs, and the mesh once it is through.
    Timer { interval: 1500; repeat: true; running: page.active && page.installing; onTriggered: page.loadInstaller() }
    onInstallingChanged: if (!installing) backend.refreshMesh()
    // While a pairing code shows, the page looks again every few seconds, so the code goes away and the new
    // viewer shows as soon as a phone pairs.
    Timer { interval: 3000; repeat: true; running: page.active && !!page.mesh.pairing; onTriggered: backend.refreshMesh() }
    TextEdit { id: clipboard; visible: false }

    function decide(decision) { backend.decideMesh(decision, function (error) { page.problem = error }) }
    function set(fields) {
        backend.send("POST", "/settings", fields, function (error, answer) {
            page.problem = error
            if (answer) page.settings = answer
            backend.refreshMesh()
        })
    }
    // The machine of the list of machines a member is read at, for what it last said.
    function machine(address) {
        for (var i = 0; i < backend.machines.length; i++) if (backend.machines[i].address === address) return backend.machines[i]
        return null
    }
    // Takes a machine this one added or asked off its list.
    function forget(asked) {
        if (asked.invite) {
            backend.send("DELETE", "/machines?address=" + encodeURIComponent(asked.address), "", function (error, answer) {
                page.problem = error
                if (answer) backend.machines = answer.machines || []
                backend.refreshMesh()
            })
        } else {
            decide({ cancel: asked.address })
        }
    }
    function askedNote(asked) {
        if (asked.state === "waiting") return asked.invite ? "is in another mesh: someone there has to allow this machine" : "waiting for someone there to allow this machine"
        if (asked.state === "old") return "runs an earlier Tokenmeter: read only until it is updated"
        return asked.problem ? asked.problem.toLowerCase() : "no answer yet"
    }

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
            Label { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: note; visible: note !== "" }
        }
    }
    // The small grey text at the right of a row, which gives way to the name and shows whole on hover.
    component Detail: Label {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignRight
        font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
        elide: Text.ElideRight
        HoverHandler { id: detailHover }
        ToolTip.visible: detailHover.hovered && truncated
        ToolTip.text: text
    }

    ColumnLayout {
        id: column
        x: (page.width - page.columnWidth) / 2
        y: 24
        width: page.columnWidth
        spacing: 16

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            Label { text: "Mesh"; font.pixelSize: Look.px(24); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                text: "The machines running Tokenmeter that belong together. Every one of them shows all the others, with their usage history and Machine Room recordings."
            }
        }
        Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: page.problem; visible: text !== ""; color: page.tones.red; font.pixelSize: Look.px(12) }

        // Keeping to itself, this machine can't be in a mesh at all.
        Card {
            Layout.fillWidth: true
            visible: page.mesh.open === false
            accent: page.tones.amber
            RowLayout {
                width: parent.width
                spacing: 12
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: "This machine keeps to itself, so no other machine can reach it and it is in no mesh. Switch Keep This Machine to Itself off in Settings to join one."
                }
                Button { text: "Open Settings"; onClicked: page.settingsRequested("status") }
            }
        }

        // Machines asking to join: allowed here once, they are in on every machine of the mesh.
        Section {
            title: "Wants to Join"
            objectName: "figure:mesh.wants"
            visible: (page.mesh.requests || []).length > 0
            accent: page.tones.amber
            note: "Allow lets a machine in on every machine of the mesh. Not Now puts it away for an hour. Ignore puts it under Not Let In, where it can still be allowed."
            Repeater {
                model: page.mesh.requests || []
                RowLayout {
                    width: parent.width
                    spacing: 6
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { text: modelData.name; font.bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight
                            font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                            text: [modelData.address, modelData.version ? "Tokenmeter " + modelData.version : "", "id " + modelData.id.substring(0, 8)].filter(function (t) { return t !== "" }).join("  ·  ")
                        }
                    }
                    Button { text: "Allow"; highlighted: true; onClicked: page.decide({ allow: modelData.id }) }
                    Button { text: "Not Now"; flat: true; onClicked: page.decide({ notNow: modelData.id }) }
                    Button { text: "Ignore"; flat: true; onClicked: page.decide({ ignore: modelData.id }) }
                }
            }
        }

        Section {
            title: page.alone ? "In the Mesh" : "In the Mesh  ·  " + page.members.length + " machines"
            objectName: "figure:mesh.members"
            note: page.alone ? "This machine is alone. Add a machine below, or ask to join a mesh another machine is in."
                             : "Removing a machine takes it out on every machine of the mesh. What it sent so far stays in the Machine Room's recordings."
            Repeater {
                model: page.members
                RowLayout {
                    readonly property var read: modelData.me ? null : page.machine(modelData.address)
                    width: parent.width
                    spacing: 10
                    Rectangle {
                        width: 8; height: 8; radius: 4
                        color: modelData.online ? page.tones.green : page.tones.grey
                    }
                    Label { text: modelData.name; Layout.minimumWidth: implicitWidth }
                    Detail {
                        text: (modelData.me ? ["this machine"] : [modelData.online ? (modelData.via ? "through " + modelData.via : "online")
                                                                                   : "not answering" + (read && read.problem ? ": " + read.problem : ""),
                                                                  modelData.address])
                              .concat(modelData.version ? ["Tokenmeter " + modelData.version] : [])
                              .concat(modelData.tools && modelData.tools.length > 0 ? ["hosts tools: " + modelData.tools.join(", ")] : []).join("  ·  ")
                    }
                    Button {
                        text: "Remove"; flat: true
                        // Kept in place so the rows line up; this machine can't remove itself.
                        opacity: modelData.me ? 0 : 1; enabled: !modelData.me
                        onClicked: page.decide({ remove: modelData.id })
                    }
                }
            }
        }

        // Phones, tablets and browsers that read the mesh and change nothing (see App/MeshViewers.swift). "Add a
        // Viewer" shows a code and its QR code for ten minutes; the viewer is let in on every machine of the mesh.
        Section {
            id: viewersSection
            readonly property var pairing: page.mesh.pairing || null
            readonly property var list: page.mesh.viewers || []
            title: list.length > 0 ? "Viewers  ·  " + list.length : "Viewers"
            objectName: "figure:mesh.viewers"
            note: page.mesh.open === false
                  ? "This machine keeps to itself, so no phone or browser can reach it. Turn Keep This Machine to Itself off below to add a viewer."
                  : "A viewer reads the mesh's pages (Monitor, Machine Room, Insights, Sessions, Usage) and changes nothing: no settings, no tests, no models. Phones reach the mesh through the Tailscale app or on the same network. Removing a viewer shuts it out of every machine."
            RowLayout {
                width: parent.width
                spacing: 10
                visible: !viewersSection.pairing
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                    text: viewersSection.list.length === 0 ? "No phone, tablet or browser is paired yet." : ""
                    visible: text !== ""
                }
                Item { Layout.fillWidth: true; visible: viewersSection.list.length > 0 }
                Button { text: "Add a Viewer"; enabled: page.mesh.open !== false; onClicked: page.decide({ viewerCode: true }) }
            }
            RowLayout {
                width: parent.width
                spacing: 16
                visible: !!viewersSection.pairing
                // The QR code: the link a phone's camera opens, with the code in it.
                Rectangle {
                    readonly property var rows: viewersSection.pairing ? viewersSection.pairing.qr : []
                    readonly property int modules: rows.length + 8
                    Layout.preferredWidth: 184; Layout.preferredHeight: 184
                    color: "white"; radius: 6
                    Canvas {
                        id: qr
                        anchors.fill: parent
                        readonly property var rows: parent.rows
                        onRowsChanged: requestPaint()
                        onPaint: {
                            var c = getContext("2d")
                            c.reset()
                            c.fillStyle = "white"
                            c.fillRect(0, 0, width, height)
                            if (!rows || rows.length === 0) return
                            var cell = Math.floor(width / (rows.length + 8))
                            var start = Math.floor((width - cell * rows.length) / 2)
                            c.fillStyle = "black"
                            for (var y = 0; y < rows.length; y++)
                                for (var x = 0; x < rows[y].length; x++)
                                    if (rows[y].charAt(x) === "1") c.fillRect(start + x * cell, start + y * cell, cell, cell)
                        }
                    }
                }
                Column {
                    Layout.fillWidth: true
                    spacing: 6
                    Label { text: "Scan with the phone's camera, or open the link and type the code."; width: parent.width; wrapMode: Text.Wrap }
                    Label {
                        text: viewersSection.pairing ? viewersSection.pairing.code.substring(0, 3) + " " + viewersSection.pairing.code.substring(3) : ""
                        font.pixelSize: Look.px(28); font.bold: true; font.family: "monospace"
                    }
                    Label {
                        width: parent.width; wrapMode: Text.WrapAnywhere; font.pixelSize: Look.px(11); font.family: "monospace"
                        text: viewersSection.pairing ? viewersSection.pairing.link : ""
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                        text: !viewersSection.pairing ? "" : "Works once, until " + Qt.formatTime(new Date(viewersSection.pairing.until * 1000), "hh:mm") + "."
                              + (viewersSection.pairing.tailscale ? "" : " Tailscale isn't running here, so the phone has to be on this network.")
                              + (viewersSection.pairing.addresses.length > 0 ? " This machine answers at " + viewersSection.pairing.addresses.join(", ") + "." : "")
                    }
                    Row {
                        spacing: 8
                        Button { text: "Copy Link"; flat: true; onClicked: { clipboard.text = viewersSection.pairing.link; clipboard.selectAll(); clipboard.copy() } }
                        Button { text: "Cancel"; flat: true; onClicked: page.decide({ cancelViewerCode: true }) }
                    }
                }
            }
            Repeater {
                model: viewersSection.list
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.name; Layout.minimumWidth: Math.min(implicitWidth, 260); elide: Text.ElideRight }
                    Detail {
                        text: ["paired on " + modelData.pairedOn + " " + Format.day(modelData.paired),
                               modelData.seen ? "last read here " + Format.ago(modelData.seen) : "not seen here since the service started"].join("  ·  ")
                    }
                    Button { text: "Remove"; flat: true; onClicked: page.decide({ removeViewer: modelData.id }) }
                }
            }
        }

        Section {
            title: "Found on This Network"
            objectName: "figure:mesh.found"
            visible: page.mesh.open !== false
            note: page.mesh.discoveryProblem ? page.mesh.discoveryProblem
                  : page.mesh.discovery === false ? "Finding is switched off below, so this machine neither announces itself nor listens for others."
                  : "Tokenmeter services on the same local network announce themselves and are listed here. Nothing is scanned. Machines on another network, behind a VPN or a firewall are added by address."
            Label {
                width: parent.width; opacity: Look.dim(0.7)
                visible: (page.mesh.found || []).length === 0 && page.mesh.discovery !== false && !page.mesh.discoveryProblem
                text: "No other Tokenmeter heard on this network."
            }
            Repeater {
                model: page.mesh.found || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.name; Layout.minimumWidth: implicitWidth }
                    Detail { text: modelData.address + "  ·  " + (modelData.members > 1 ? "in a mesh of " + modelData.members : "in no mesh") + (modelData.version ? "  ·  Tokenmeter " + modelData.version : "") }
                    Button {
                        text: modelData.suggest === "join" ? "Join Its Mesh" : "Add"
                        onClicked: page.decide(modelData.suggest === "join" ? { join: modelData.address } : { add: modelData.address })
                    }
                }
            }
        }

        Section {
            title: "Add by Address"
            objectName: "figure:mesh.add"
            visible: page.mesh.open !== false
            note: "Add puts the machine at that address in this mesh: at once if it is in no mesh, else once someone there allows it. Join Its Mesh asks the mesh that machine is in to let this one in. Add a port after a colon if it isn't 7733. One machine both sides can reach is enough to join two networks."
            RowLayout {
                width: parent.width
                spacing: 10
                function go(join) {
                    var typed = address.text.trim()
                    if (typed === "") return
                    backend.decideMesh(join ? { join: typed } : { add: typed }, function (error) {
                        page.problem = error
                        if (error === "") address.text = ""
                    })
                }
                TextField { id: address; placeholderText: "studio.local or 192.168.1.20:7733"; Layout.fillWidth: true; onAccepted: parent.go(false); onTextEdited: page.problem = "" }
                Button { text: "Add"; enabled: address.text.trim() !== ""; onClicked: parent.go(false) }
                Button { text: "Join Its Mesh"; flat: true; enabled: address.text.trim() !== ""; onClicked: parent.go(true) }
            }
            // What this machine added or asked and still waits for.
            Repeater {
                model: page.mesh.asking || []
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.name ? modelData.name + "  (" + modelData.address + ")" : modelData.address; Layout.minimumWidth: Math.min(implicitWidth, 320); elide: Text.ElideRight }
                    Detail { text: page.askedNote(modelData) }
                    Button { text: modelData.invite ? "Remove" : "Stop Asking"; flat: true; onClicked: page.forget(modelData) }
                }
            }
        }

        // Putting Tokenmeter's service on a machine that has none: over SSH from here, or with a command pasted
        // there (`GET /mesh/install`, see Linux/MeshInstall.swift). The machines offered come from files on this
        // one; none is looked for on the network.
        Section {
            title: "Install on Another Machine"
            objectName: "figure:mesh.install"
            visible: page.mesh.open !== false
            note: "Tokenmeter's service is copied to the machine over SSH, installed there and added to this mesh. SSH has to get in without asking: with a key, not a password."
                  + (page.installer.packages && page.installer.packages.length ? " This machine can install on " + page.installer.packages.join(", ")
                     + "; for another kind, put its service package in ~/.tokenmeter/updates." : "")
            RowLayout {
                width: parent.width
                spacing: 10
                TextField {
                    id: sshTarget
                    placeholderText: "user@machine, or a name from your SSH configuration"; Layout.fillWidth: true
                    onAccepted: page.install(text); onTextEdited: page.problem = ""
                }
                Button { text: "Install"; enabled: sshTarget.text.trim() !== "" && page.installer.ssh !== false; onClicked: page.install(sshTarget.text) }
            }
            // Machines this one already knows how to reach.
            Flow {
                width: parent.width
                spacing: 6
                visible: (page.installer.candidates || []).length > 0
                Label { text: "Known here:"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); height: 26; verticalAlignment: Text.AlignVCenter }
                Repeater {
                    model: (page.installer.candidates || []).slice(0, 12)
                    Button {
                        text: modelData.target; flat: true; font.pixelSize: Look.px(11); height: 26
                        onClicked: sshTarget.text = modelData.target
                        ToolTip.visible: hovered; ToolTip.delay: 400
                        ToolTip.text: "From " + modelData.source + ". Fills it in above; nothing is connected to until you press Install."
                    }
                }
            }
            // How each install is going.
            Repeater {
                model: page.installer.jobs || []
                Column {
                    width: parent.width
                    spacing: 4
                    RowLayout {
                        width: parent.width
                        spacing: 10
                        Label { text: modelData.target; font.weight: Font.DemiBold }
                        Detail {
                            text: modelData.state === "done" ? "installed and in the mesh" : modelData.state === "failed" ? "stopped" : "installing…"
                            color: modelData.state === "done" ? page.tones.green : modelData.state === "failed" ? page.tones.red : palette.text
                            opacity: modelData.state === "running" ? Look.dim(0.6) : 1
                        }
                    }
                    Repeater {
                        model: modelData.steps
                        RowLayout {
                            width: parent.width
                            spacing: 8
                            visible: modelData.state !== "waiting"
                            Rectangle {
                                Layout.preferredWidth: 7; Layout.preferredHeight: 7; radius: 3.5; Layout.leftMargin: 4
                                color: modelData.state === "done" ? page.tones.green : modelData.state === "failed" ? page.tones.red : page.tones.amber
                            }
                            Label { text: modelData.title; font.pixelSize: Look.px(12) }
                            Detail { text: modelData.detail }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: modelData.problem; color: page.tones.red; font.pixelSize: Look.px(12)
                    }
                    Label {
                        width: parent.width; wrapMode: Text.WrapAnywhere; visible: text !== "" && modelData.state === "failed"
                        text: modelData.log; font.family: "monospace"; font.pixelSize: Look.px(10); opacity: Look.dim(0.7)
                    }
                }
            }
            // The way that needs no SSH from here.
            RowLayout {
                width: parent.width
                spacing: 10
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: page.installer.offered ? "Paste this on the other machine within half an hour. It installs the service from this machine and asks to join; then allow it here."
                                                 : "Or paste a command on the other machine yourself: it fetches the service from this machine."
                }
                Button { text: page.installer.offered ? "Copy Again" : "Copy the Command"; onClicked: page.offer() }
            }
            TextEdit {
                width: parent.width; visible: page.installer.offered === true
                text: page.installer.command || ""; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                font.family: "monospace"; font.pixelSize: Look.px(11); color: palette.text
            }
        }

        // Put away with Not Now or Ignore: either can be allowed after all, here or on any machine of the mesh.
        Section {
            title: "Not Let In"
            visible: page.putAway.length > 0
            Repeater {
                model: page.putAway
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: modelData.name; Layout.minimumWidth: implicitWidth }
                    Detail { text: (modelData.ignored ? "Ignored" : "Not now") + (modelData.address ? "  ·  " + modelData.address : "") }
                    Button { text: "Allow After All"; flat: true; onClicked: page.decide({ allow: modelData.id }) }
                }
            }
        }

        Section {
            title: "This Machine"
            visible: page.mesh.open !== false
            RowLayout {
                width: parent.width
                Label { text: "Find Machines on This Network"; Layout.fillWidth: true }
                Switch { checked: page.settings.meshDiscovery !== false; onToggled: page.set({ meshDiscovery: checked }) }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "Announces this machine to the local network and lists the Tokenmeter services it hears. Off, machines are only added by address."
            }
            RowLayout {
                width: parent.width
                Label { text: "Join When Another Machine Adds This One"; Layout.fillWidth: true }
                Switch { checked: page.settings.meshInvitations !== false; onToggled: page.set({ meshInvitations: checked }) }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "While this machine is in no mesh, a machine that adds it takes it in without anyone allowing it here, so a new server needs nothing done on it. Off, it shows under Wants to Join here instead. Once it is in a mesh, joining another always has to be allowed."
            }
            RowLayout {
                width: parent.width
                Label { text: "Share Usage History Outside the Mesh"; Layout.fillWidth: true }
                Switch { checked: page.settings.shareHistory === true; onToggled: page.set({ shareHistory: checked }) }
            }
            Label {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                text: "The machines of the mesh read each other's usage history, findings and recordings either way. On, any other machine that can reach this one may read them too (tokens by day, model and client, and the log of finished requests). Live figures can always be read."
            }
        }
    }
}
