import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "CampusPainter.js" as Painter
import "Look"

// A stretch picked on the replay scrubber (`GET /room/stretch`, App/Stretch.swift): the slowest tasks that ran in
// it with where their time went (model, tools, not seen) and a button to each on the Sessions page, then the lanes
// (an agent or client each, a chat or a batch), how their requests were timed, and how busy the engines were.
// The Machine Room's colours, like the bar under it.
Rectangle {
    id: card
    objectName: "stretchCard"
    // The service's answer; null while it is being asked for.
    property var stretch: null
    property bool loading: false
    signal closed()
    // A task to open on the Sessions page: { session, start, end, number }.
    signal taskRequested(var link)
    // "Test a Workload Like This": the stretch sent again by the Tuning Lab with synthetic text.
    signal workloadRequested()

    readonly property var colors: Painter.C
    readonly property var tones: Format.darkTones
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }
    // The same colours as the Sessions page's "Where the Wait Went".
    readonly property var waitColors: ({ model: tones.violet, server: tones.blue, transfer: tones.teal, way: tones.sky, before: tones.amber,
                                         proxy: tones.lilac, reporter: tones.slate, inferred: tones.greySoft, unseen: tones.grey })
    function seconds(value) {
        if (!Format.has(value)) return "—"
        if (value < 1) return Math.round(value * 1000) + " ms"
        if (value < 60) return (value < 10 ? value.toFixed(1) : Math.round(value)) + " s"
        if (value < 3600) return Math.floor(value / 60) + " min " + Math.round(value % 60) + " s"
        return Math.floor(value / 3600) + " h " + Math.round(value % 3600 / 60) + " min"
    }
    function grades(g) {
        var parts = []
        if (g.measured > 0) parts.push(g.measured + " measured by the engine")
        if (g.timed > 0) parts.push(g.timed + " timed from outside")
        if (g.inferred > 0) parts.push(g.inferred + " inferred")
        return parts.join(" · ")
    }
    // The part opened to its evidence: "<task or lane>:<key>".
    property string openPart: ""

    implicitHeight: content.implicitHeight + 28
    radius: 12
    color: colors.surface
    border.color: alpha(colors.amber, 0.5)

    // A strip of a breakdown's parts, each as wide as its share, a click opening its evidence.
    component Strip: Column {
        id: stripColumn
        property var wait: null
        property string owner: ""
        spacing: 5
        Row {
            id: strip
            width: stripColumn.width; height: 14; spacing: 1
            Repeater {
                model: stripColumn.wait ? stripColumn.wait.parts : []
                Rectangle {
                    readonly property string partKey: stripColumn.owner + ":" + modelData.key
                    objectName: "stretchPart_" + modelData.key
                    width: Math.max(3, (strip.width - (stripColumn.wait.parts.length - 1)) * modelData.seconds / Math.max(0.001, stripColumn.wait.seconds))
                    height: strip.height; radius: 3
                    color: card.waitColors[modelData.key] || card.tones.grey
                    opacity: card.openPart.indexOf(stripColumn.owner + ":") !== 0 || card.openPart === partKey ? 1 : 0.45
                    border.width: card.openPart === partKey ? 2 : 0; border.color: card.colors.ink
                    ToolTip.text: modelData.label + ": " + card.seconds(modelData.seconds) + " · click for the evidence"
                    ToolTip.visible: partHover.hovered; ToolTip.delay: 300
                    HoverHandler { id: partHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: card.openPart = card.openPart === parent.partKey ? "" : parent.partKey }
                }
            }
        }
        Flow {
            width: stripColumn.width; spacing: 12
            Repeater {
                model: stripColumn.wait ? stripColumn.wait.parts : []
                Row {
                    spacing: 5
                    Rectangle { width: 9; height: 9; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: card.waitColors[modelData.key] || card.tones.grey }
                    Label {
                        text: modelData.label + " " + card.seconds(modelData.seconds)
                        color: card.colors.muted; font.pixelSize: Look.px(11); font.underline: legendHover.hovered
                        HoverHandler { id: legendHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: { var id = stripColumn.owner + ":" + modelData.key; card.openPart = card.openPart === id ? "" : id } }
                    }
                }
            }
        }
        // The evidence of the part opened, one line each.
        Repeater {
            model: {
                if (!stripColumn.wait || card.openPart.indexOf(stripColumn.owner + ":") !== 0) return []
                var key = card.openPart.substring(stripColumn.owner.length + 1)
                var part = stripColumn.wait.parts.find(function (p) { return p.key === key })
                return part ? part.evidence : []
            }
            Label {
                width: stripColumn.width; wrapMode: Text.Wrap
                text: modelData; color: card.colors.muted; font.pixelSize: Look.px(11); font.family: "monospace"
            }
        }
    }

    ColumnLayout {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Rectangle { width: 9; height: 9; radius: 2; color: card.colors.amber }
            Label {
                text: "Picked Stretch"; color: card.colors.ink; font.pixelSize: Look.px(14); font.weight: Font.Bold
            }
            Item { Layout.fillWidth: true }
            Rectangle {
                objectName: "testWorkload"
                visible: card.stretch !== null && !card.loading && card.stretch.count > 0
                implicitWidth: workloadLabel.implicitWidth + 20; implicitHeight: 26; radius: 7
                color: workloadArea.containsMouse ? Qt.lighter(card.colors.amber, 1.1) : card.colors.amber
                Label {
                    id: workloadLabel; anchors.centerIn: parent; text: "Test a Workload Like This"
                    color: "#0B111E"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
                }
                MouseArea { id: workloadArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.workloadRequested() }
                ToolTip.visible: workloadArea.containsMouse; ToolTip.delay: 300
                ToolTip.text: "Send this stretch again to a server with synthetic text, in the Tuning Lab: when each request came, its size, what ran at once. Your text and tools are never sent."
            }
            Rectangle {
                implicitWidth: closeLabel.implicitWidth + 20; implicitHeight: 26; radius: 7
                color: closeArea.containsMouse ? card.alpha(card.colors.ink, 0.16) : card.alpha(card.colors.ink, 0.1)
                Label { id: closeLabel; anchors.centerIn: parent; text: "Close"; color: card.colors.ink; font.pixelSize: Look.px(12) }
                MouseArea { id: closeArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.closed() }
            }
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            visible: card.loading || card.stretch === null
            text: "Looking into the stretch…"; color: card.colors.muted; font.pixelSize: Look.px(13)
        }
        Label {
            objectName: "stretchSentence"
            Layout.fillWidth: true; wrapMode: Text.Wrap
            visible: card.stretch !== null
            text: card.stretch ? card.stretch.sentence : ""
            color: card.colors.ink; font.pixelSize: Look.px(13)
        }

        // The slowest tasks, each with its strip and a way to it on the Sessions page.
        Repeater {
            model: card.stretch ? card.stretch.slowest : []
            ColumnLayout {
                id: slowRow
                Layout.fillWidth: true
                spacing: 6
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    Label {
                        Layout.fillWidth: true; wrapMode: Text.Wrap
                        text: modelData.title; color: card.colors.ink; font.pixelSize: Look.px(12)
                    }
                    Rectangle {
                        objectName: "openStretchTask"
                        Layout.alignment: Qt.AlignTop
                        implicitWidth: openLabel.implicitWidth + 20; implicitHeight: 26; radius: 7
                        color: openArea.containsMouse ? Qt.lighter(card.colors.blue, 1.12) : card.colors.blue
                        Label { id: openLabel; anchors.centerIn: parent; text: "Open the Task"; color: "#0B111E"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                        MouseArea { id: openArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: card.taskRequested(modelData.link) }
                    }
                }
                Strip { Layout.fillWidth: true; wait: modelData.breakdown; owner: "task" + index }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; visible: card.stretch !== null && card.stretch.lanes.length > 0; color: card.alpha(card.colors.ink, 0.08) }

        // The lanes: who sent what, a chat or a batch, and how it was timed.
        Repeater {
            model: card.stretch ? card.stretch.lanes : []
            ColumnLayout {
                objectName: "stretchLane_" + modelData.kind
                Layout.fillWidth: true
                spacing: 5
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Label { text: modelData.name; color: card.colors.ink; font.pixelSize: Look.px(13); font.weight: Font.DemiBold }
                    Rectangle {
                        implicitWidth: kindLabel.implicitWidth + 14; implicitHeight: 20; radius: 6
                        color: card.alpha(modelData.kind === "batch" ? card.colors.amber : card.colors.blue, 0.2)
                        Label {
                            id: kindLabel; anchors.centerIn: parent
                            text: modelData.kind === "batch" ? "Batch" : "Chat"
                            color: modelData.kind === "batch" ? card.colors.amber : card.colors.blue; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                        }
                        ToolTip.text: modelData.why
                        ToolTip.visible: kindHover.hovered
                        HoverHandler { id: kindHover }
                    }
                    Label {
                        Layout.fillWidth: true; elide: Text.ElideRight
                        text: modelData.servers.join(", ") + (modelData.firstTokenMiddle !== undefined && modelData.firstTokenMiddle !== null
                              ? " · first token " + card.seconds(modelData.firstTokenMiddle) + " middle, " + card.seconds(modelData.firstTokenHigh) + " slowest 5%" : "")
                        color: card.colors.muted; font.pixelSize: Look.px(11)
                    }
                }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: modelData.sentence; color: card.colors.ink; font.pixelSize: Look.px(12)
                }
                Strip { Layout.fillWidth: true; visible: !!modelData.breakdown; wait: modelData.breakdown || null; owner: "lane" + index }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap
                    text: card.grades(modelData.grades) + (modelData.peak > 1 ? " · up to " + modelData.peak + " at once" : "")
                    color: card.colors.muted; font.pixelSize: Look.px(11)
                }
            }
        }

        Label {
            objectName: "stretchBusy"
            Layout.fillWidth: true; wrapMode: Text.Wrap
            visible: card.stretch !== null
            text: card.stretch ? card.stretch.busy.line : ""
            color: card.stretch && card.stretch.busy.agrees === false ? card.colors.amber : card.colors.muted; font.pixelSize: Look.px(12)
        }
        Repeater {
            model: card.stretch ? card.stretch.notes : []
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: modelData; color: card.colors.muted; font.pixelSize: Look.px(11)
            }
        }
    }
}
