import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Look"

// What an empty page says, and the buttons that lead to what would fill it (Connect an Agent, the proxy setting,
// Add an Engine): the service's `GET /empty` (App/EmptyPages.swift), so the Mac app says the same. A button asks
// the window to do the command palette's action through `backend.actionRequested`.
Column {
    id: empty
    property var backend
    // "monitor", "usage", "performance", "sessions", "dig" or "engines".
    property string name
    // A page's own big card (title 18 px, centred), or a line inside a card (left, smaller).
    property bool big: true
    // Shown until the service has answered.
    property string fallbackTitle: ""
    property string fallbackText: ""

    readonly property var shown: backend && backend.emptyPages ? backend.emptyPages[name] || null : null
    // A page's own empty card has Gizmo saying it, so the one in the corner (GizmoDock) steps aside.
    readonly property bool gizmoStands: big

    spacing: 8
    topPadding: big ? 22 : 4; bottomPadding: big ? 22 : 4
    onVisibleChanged: if (visible && backend) backend.refreshEmpty()
    Component.onCompleted: if (visible && backend) backend.refreshEmpty()

    // `llama-server` in the shared text reads as code.
    function styled(text) {
        return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/`([^`]+)`/g, "<tt>$1</tt>")
    }

    // Gizmo, idle with nothing to watch yet: drawn once.
    GizmoAvatar {
        objectName: "gizmoEmpty"
        visible: empty.big
        anchors.horizontalCenter: parent.horizontalCenter
        width: 64; height: 78
        stage: 1; mood: "bored"; animated: false
    }
    Label {
        width: Math.min(parent.width, 600)
        anchors.horizontalCenter: empty.big ? parent.horizontalCenter : undefined
        horizontalAlignment: empty.big ? Text.AlignHCenter : Text.AlignLeft
        wrapMode: Text.Wrap
        text: empty.shown ? empty.shown.title : empty.fallbackTitle
        visible: text !== ""
        font.pixelSize: Look.px(empty.big ? 18 : 13); font.bold: true
    }
    Label {
        width: Math.min(parent.width, 600)
        anchors.horizontalCenter: empty.big ? parent.horizontalCenter : undefined
        horizontalAlignment: empty.big ? Text.AlignHCenter : Text.AlignLeft
        wrapMode: Text.Wrap; opacity: Look.dim(0.7)
        textFormat: Text.StyledText
        text: empty.styled(empty.shown ? empty.shown.text : empty.fallbackText)
        font.pixelSize: Look.px(empty.big ? 13 : 12)
    }
    Row {
        anchors.horizontalCenter: empty.big ? parent.horizontalCenter : undefined
        topPadding: 4
        spacing: 10
        visible: empty.shown !== null && (empty.shown.actions || []).length > 0
        Repeater {
            model: empty.shown ? empty.shown.actions || [] : []
            Button {
                text: modelData.title
                highlighted: index === 0
                onClicked: empty.backend.actionRequested(modelData.action)
            }
        }
    }
}
