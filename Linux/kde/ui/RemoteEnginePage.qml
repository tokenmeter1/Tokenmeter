import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// An engine saved on another machine's Tokenmeter, as that machine reports it. Nothing here can be changed:
// the engine is edited or removed on the machine it is saved on. `shared` is one of `backend.sharedEngines`.
Flickable {
    id: page
    property Backend backend
    property var shared: null

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: Math.min(1100, page.width - 48)
        spacing: 14

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 2
            RowLayout {
                spacing: 8
                Label { text: page.shared ? page.shared.engine.name : "Engine"; font.pixelSize: Look.px(26); font.bold: true; elide: Text.ElideRight; Layout.maximumWidth: column.width - 30 }
                RemoteMark { from: page.shared ? page.shared.machineName : ""; implicitWidth: 18; implicitHeight: 18 }
            }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
                text: page.shared ? page.shared.engine.kindName + "  ·  " + page.shared.address + "  ·  from " + page.shared.machineName + "’s Tokenmeter" : ""
            }
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.7); font.pixelSize: Look.px(12)
            text: page.shared
                ? "This engine is saved on " + page.shared.machineName + "’s Tokenmeter and shown here as that machine reports it. Edit or remove it there."
                : "That machine no longer lists this engine. It may have been removed there."
        }

        Card {
            id: notice
            Layout.fillWidth: true
            readonly property string title: !page.shared ? "No Longer Shared" : !page.shared.online ? "No Answer" : page.shared.servers.length === 0 ? "Not Running" : ""
            visible: title !== ""
            Column {
                width: parent.width
                spacing: 4
                Label { text: notice.title; font.bold: true }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                    text: !page.shared ? "Nothing to show."
                        : !page.shared.online ? page.shared.machine + " has stopped answering, so its figures can't be shown."
                        : page.shared.machineName + " finds no server at " + page.shared.address + "."
                }
            }
        }

        Repeater {
            model: page.shared && page.shared.online ? page.shared.servers : []
            ServerCard {
                Layout.fillWidth: true; server: modelData; chart: false
                backend: page.backend; address: page.shared.machine; foldKey: "server:" + page.shared.machine + "/" + modelData.id
            }
        }
    }
}
