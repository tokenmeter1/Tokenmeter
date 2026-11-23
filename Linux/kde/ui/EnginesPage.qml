import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The servers added by hand. Servers on this computer's usual ports are found without being added.
Flickable {
    id: page
    property Backend backend
    signal usageRequested(var engine)
    // Asked for an engine saved on another machine; `shared` is one of `backend.sharedEngines`.
    signal remoteRequested(var shared)

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    EngineDialog { id: dialog; backend: page.backend; parent: Overlay.overlay }
    // Add Engine… from elsewhere (Getting set up, the command palette).
    function addEngine() { if (backend.kinds.length > 0) dialog.show(null) }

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
                Label { text: "Engines"; font.pixelSize: Look.px(26); font.bold: true }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                    text: "llama.cpp, Ollama, vLLM, SGLang, TensorRT-LLM, LM Studio, Lemonade, the LiteLLM proxy, NInfer, Adamant, Basalt and Strata on this computer show on the Monitor by themselves, on their usual ports. Add a server here when it uses another port, runs on another machine, or needs an API key."
                }
            }
            Button { text: "Add Engine…"; enabled: backend.kinds.length > 0; onClicked: dialog.show(null) }
        }

        Card {
            Layout.fillWidth: true
            visible: backend.engines.length === 0 && (backend.sharedEngines.length === 0 || !backend.connected)
            Label {
                width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                topPadding: 18; bottomPadding: 18
                visible: !backend.connected
                text: "The Tokenmeter service isn't running, so engines can't be listed."
            }
            EmptyState {
                width: parent.width
                visible: backend.connected
                backend: page.backend; name: "engines"
                fallbackTitle: "No Engines Added"
            }
        }

        Repeater {
            model: backend.engines
            Card {
                id: row
                Layout.fillWidth: true
                padding: 16
                // The server's card on the Monitor, when the service has found it.
                property var live: backend.servers.find(function (s) {
                    return s.port === modelData.port && (s.host === modelData.server
                        || (["127.0.0.1", "localhost", "::1"].indexOf(s.host) >= 0 && ["127.0.0.1", "localhost", "::1"].indexOf(modelData.server) >= 0))
                })
                RowLayout {
                    width: parent.width
                    spacing: 12
                    Rectangle { width: 10; height: 10; radius: 5; color: Format.statusColor(row.live ? row.live.status : "offline", palette.window) }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        Label { text: modelData.name; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                            property var kind: backend.kinds.find(function (k) { return k.id === modelData.kind })
                            text: (kind ? kind.name : modelData.kind) + "  ·  " + modelData.server + ":" + modelData.port
                                  + (modelData.hasAPIKey ? "  ·  API key saved" : "")
                                  + (row.live && row.live.status === "online" ? "  ·  " + row.live.model : "")
                        }
                    }
                    Button { text: "Usage"; flat: true; onClicked: page.usageRequested(modelData) }
                    Button { text: "Edit…"; flat: true; onClicked: dialog.show(modelData) }
                    Button { text: "Remove"; flat: true; onClicked: { confirm.engine = modelData; confirm.open() } }
                }
            }
        }

        // Engines saved on the other machines watched from here. They are that machine's to change, so there
        // is no Edit or Remove.
        Label {
            visible: backend.sharedEngines.length > 0
            Layout.fillWidth: true; Layout.topMargin: 8; wrapMode: Text.Wrap
            text: "From Other Machines"; font.pixelSize: Look.px(15); font.bold: true
        }
        Label {
            visible: backend.sharedEngines.length > 0
            Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6); font.pixelSize: Look.px(12)
            text: "Engines saved on the machines of the mesh and the others added on the Mesh page. They are edited and removed on the machine they are saved on."
        }
        Repeater {
            model: backend.sharedEngines
            Card {
                id: remote
                Layout.fillWidth: true
                padding: 16
                readonly property var live: modelData.online && modelData.servers.length > 0 ? modelData.servers[0] : null
                RowLayout {
                    width: parent.width
                    spacing: 12
                    Rectangle { width: 10; height: 10; radius: 5; color: Format.statusColor(remote.live ? remote.live.status : "offline", palette.window) }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Label { text: modelData.engine.name; font.bold: true; elide: Text.ElideRight; Layout.maximumWidth: remote.width - 190 }
                            RemoteMark { from: modelData.machineName }
                            Item { Layout.fillWidth: true }
                        }
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                            text: modelData.engine.kindName + "  ·  " + modelData.address + "  ·  from " + modelData.machineName + "’s Tokenmeter"
                                  + (!modelData.online ? "  ·  no answer" : remote.live && remote.live.status === "online" ? "  ·  " + remote.live.model : "")
                        }
                    }
                    Button { text: "View"; flat: true; onClicked: page.remoteRequested(modelData) }
                }
            }
        }
    }

    Dialog {
        id: confirm
        property var engine: null
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        title: engine ? "Remove “" + engine.name + "”?" : ""
        standardButtons: Dialog.Ok | Dialog.Cancel
        Label { text: "Its usage history is kept."; opacity: Look.dim(0.7) }
        onAccepted: backend.deleteEngine(engine.id, null)
    }
}
