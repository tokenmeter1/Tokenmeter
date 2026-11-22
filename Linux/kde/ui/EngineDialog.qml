import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Adds a server by hand, or edits one: its kind, a name, where it is, and its key when it wants one. Engines that
// run on Apple silicon only (Kapitsa, oMLX, MTPLX, Splash) are added by a Mac's address and watched over the network.
Dialog {
    id: dialog
    property Backend backend
    // The saved engine being edited; null to add one.
    property var engine: null
    readonly property var kind: backend.kinds.length > 0 ? backend.kinds[Math.max(0, kindBox.currentIndex)] : null

    title: engine ? "Edit Engine" : "Add Engine"
    modal: true
    anchors.centerIn: parent
    width: 460
    // The dialog is as tall as its fields, notes and buttons. The buttons sit in the content, not the style's footer,
    // and the height is bound to the content's own, so a note that wraps to several lines always grows the dialog
    // (Plasma's style otherwise laid the buttons over the last lines of a long note).
    contentHeight: form.implicitHeight

    function show(saved) {
        engine = saved || null
        var index = saved ? backend.kinds.findIndex(function (k) { return k.id === saved.kind }) : 0
        kindBox.currentIndex = Math.max(0, index)
        nameField.text = saved ? saved.name : ""
        serverField.text = saved ? saved.server : (kind && kind.remoteOnly ? "" : "127.0.0.1")
        portField.text = saved ? String(saved.port) : ""
        keyField.text = ""
        problem.text = ""
        open()
    }

    onAccepted: {
        var body = { kind: kind.id, name: nameField.text, server: serverField.text, port: Number(portField.text) || kind.defaultPort }
        if (engine) body.id = engine.id
        // An empty key field keeps the saved key when editing.
        if (keyField.text !== "" || !engine) body.apiKey = keyField.text
        backend.saveEngine(body, function (error) {
            if (error === "") return
            problem.text = error
            dialog.open()
        })
    }

    ColumnLayout {
        id: form
        width: dialog.availableWidth
        spacing: 12
        GridLayout {
            Layout.fillWidth: true
            columns: 2; columnSpacing: 12; rowSpacing: 10
            Label { text: "Engine" }
            ComboBox {
                id: kindBox; Layout.fillWidth: true; model: backend.kinds.map(function (k) { return k.name })
                // A Mac-only engine can't be on this machine: swap this machine's address for the Mac's, and back.
                onActivated: {
                    var loopback = ["", "127.0.0.1", "localhost", "::1"].indexOf(serverField.text.trim()) >= 0
                    if (dialog.kind && dialog.kind.remoteOnly && loopback) serverField.text = ""
                    else if (dialog.kind && !dialog.kind.remoteOnly && serverField.text.trim() === "") serverField.text = "127.0.0.1"
                }
            }
            Label { text: "Name" }
            TextField { id: nameField; Layout.fillWidth: true; placeholderText: dialog.kind ? dialog.kind.name : "" }
            Label { text: "Server" }
            RowLayout {
                Layout.fillWidth: true
                TextField {
                    id: serverField; Layout.fillWidth: true
                    placeholderText: dialog.kind && dialog.kind.remoteOnly ? "The Mac's address, such as studio.local" : "127.0.0.1"
                }
                Label { text: ":" }
                TextField {
                    id: portField; Layout.preferredWidth: 80
                    placeholderText: dialog.kind ? String(dialog.kind.defaultPort) : ""
                    validator: IntValidator { bottom: 1; top: 65535 }
                }
            }
            Label { text: "API Key" }
            TextField {
                id: keyField; Layout.fillWidth: true; echoMode: TextInput.Password
                placeholderText: dialog.engine && dialog.engine.hasAPIKey ? "Saved. Type to replace it." : "Only if the server asks for one"
            }
        }
        Label {
            Layout.fillWidth: true; Layout.preferredWidth: form.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.65)
            visible: dialog.kind && dialog.kind.remoteOnly
            text: dialog.kind ? dialog.kind.name + " runs on Apple silicon Macs only. Enter the Mac's address, and start the server so it listens on the network, not only on 127.0.0.1." : ""
        }
        Label {
            Layout.fillWidth: true; Layout.preferredWidth: form.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.65)
            visible: text !== ""; text: dialog.kind && dialog.kind.note ? dialog.kind.note : ""
        }
        Label { id: problem; Layout.fillWidth: true; Layout.preferredWidth: form.width; wrapMode: Text.Wrap; color: Format.tones(palette.window).red; visible: text !== "" }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 8
            Item { Layout.fillWidth: true }
            Button { text: "Save"; icon.name: "document-save"; highlighted: true; onClicked: dialog.accept() }
            Button { text: "Cancel"; icon.name: "dialog-cancel"; onClicked: dialog.reject() }
        }
    }
}
