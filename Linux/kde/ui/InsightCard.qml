import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// One finding: what changed, about what, since when, with its evidence, a way to call it normal, and a way to
// the Doctor when it has something to say about the same model.
Card {
    id: card
    property var insight: ({})
    property bool expanded: false
    // Whether the Doctor has a finding about the same model or server now.
    property bool doctor: false
    property Backend backend
    signal doctorRequested()
    // The finding's own button was pressed: its action, as the command palette names them ("connect-agent:docker").
    signal actionRequested(string action)
    readonly property var tones: Format.tones(palette.window)
    readonly property color tint: insight.priority >= 2 ? tones.amber : tones.blue
    accent: tint

    ColumnLayout {
        width: parent.width
        spacing: 8
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Rectangle {
                radius: 9; color: Qt.rgba(card.tint.r, card.tint.g, card.tint.b, 0.18)
                implicitWidth: kind.implicitWidth + 14; implicitHeight: kind.implicitHeight + 4
                Label { id: kind; anchors.centerIn: parent; text: card.insight.kind === "unnamed" ? "The proxy saw" : card.insight.source === "engine" ? "Engine reports" : "Anomaly"; color: card.tint; font.pixelSize: Look.px(10); font.weight: Font.DemiBold }
            }
            Label { text: card.insight.priority >= 2 ? "High priority" : "Worth knowing"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
            Item { Layout.fillWidth: true }
            Label {
                text: card.insight.opened ? "since " + new Date(card.insight.opened).toLocaleTimeString(Qt.locale(), "HH:mm") : ""
                font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
            }
        }
        Label { text: card.insight.title || ""; font.bold: true; font.pixelSize: Look.px(14); Layout.fillWidth: true; wrapMode: Text.Wrap }
        Label {
            text: [card.insight.model, card.insight.engine, card.insight.server, card.insight.machine ? "on " + card.insight.machine : ""].filter(function (s) { return !!s }).join(" · ")
            font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.fillWidth: true; elide: Text.ElideRight
        }
        Label { text: card.insight.summary || ""; font.pixelSize: Look.px(12); Layout.fillWidth: true; wrapMode: Text.Wrap }
        EvidencePanel { Layout.fillWidth: true; visible: card.expanded; evidence: card.insight.evidence || ({}) }
        RowLayout {
            spacing: 8
            Button { text: card.expanded ? "Hide Evidence" : "Evidence"; onClicked: card.expanded = !card.expanded }
            Button {
                visible: card.insight.source === "anomaly" && !card.insight.machine
                text: "Mark as Normal"
                onClicked: card.backend.markNormal(card.insight.id)
                ToolTip.visible: hovered; ToolTip.delay: 600
                ToolTip.text: "Says this is normal for it: the finding closes and this rule needs twice the gap before it opens again."
            }
            Button { visible: card.doctor; text: "Investigate in Doctor"; onClicked: card.doctorRequested() }
            Button {
                objectName: "insightAction"
                visible: !!card.insight.action && !card.insight.machine && card.insight.state === "open"
                text: String(card.insight.action || "").indexOf("connect-agent") === 0 ? "Connect the Agent…" : "Open"
                highlighted: true
                onClicked: card.actionRequested(card.insight.action)
            }
            Label {
                visible: card.insight.source === "anomaly" && !!card.insight.machine
                text: "Found on " + (card.insight.machine || "") + ": mark it normal there."
                font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
            }
        }
    }
}
