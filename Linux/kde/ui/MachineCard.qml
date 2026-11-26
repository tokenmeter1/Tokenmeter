import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// A machine running Tokenmeter, from its status report: its speed, GPU, memory, servers, and its network (its
// cards, the round trip to the machines it called, and a prefill helper at work). `machine` is one entry of
// `GET /machines`: { address, online, seen, report }; for this machine, `here` is set and the report is its own.
Card {
    id: card
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property var machine
    // This machine: its own report, a link to Usage, and no address to show.
    property bool here: false
    // A machine's name for an address, as the page knows its machines.
    property var nameOf: function (host) { return host }
    signal usageRequested()
    signal shareRequested()
    readonly property var report: machine.report || null
    readonly property bool online: machine.online === true && report !== null
    readonly property var system: online && report.system ? report.system : ({})
    readonly property var cards: (system.network || []).slice(0, 3)
    readonly property var links: (system.links || []).slice(0, 4)
    readonly property var sending: (system.helperTraffic || []).slice(0, 3)
    // oMLX models on this machine paired with a prefill helper, the ones reading through it first.
    readonly property var helped: {
        var found = []
        var list = online ? report.servers || [] : []
        for (var i = 0; i < list.length; i++) {
            var helper = list[i].extras ? list[i].extras.prefillHelper : null
            if (helper && helper.name) found.push({ model: list[i].model || list[i].engine, helper: helper })
        }
        found.sort(function (a, b) { return (b.helper.reading ? 1 : 0) - (a.helper.reading ? 1 : 0) })
        return found.slice(0, 3)
    }

    ColumnLayout {
        width: parent.width
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label { Layout.fillWidth: true; text: card.report ? card.report.host : card.machine.address; font.bold: true; font.pixelSize: Look.px(14); elide: Text.ElideRight }
                Label {
                    Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: card.here ? "This machine" + (card.report && card.report.chip ? "  ·  " + card.report.chip : "")
                        : card.report ? (card.report.chip ? card.report.chip + "  ·  " : "") + card.machine.address : "Not heard from yet"
                }
            }
            ShareButton { visible: card.online; onClicked: card.shareRequested() }
            Rectangle {
                radius: height / 2; color: card.online ? card.tones.green : card.tones.grey
                implicitWidth: state.implicitWidth + 18; implicitHeight: state.implicitHeight + 6
                Label { id: state; anchors.centerIn: parent; text: card.online ? "Online" : "No Answer"; color: card.tones.onTone; font.pixelSize: Look.px(11); font.weight: Font.DemiBold }
            }
        }

        Label {
            Layout.fillWidth: true; visible: !card.online
            wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
            text: (card.machine.seen
                ? "No answer from " + card.machine.address + " since " + Format.clock(Date.parse(card.machine.seen) / 1000) + "."
                : "Nothing from " + card.machine.address + " yet. On that machine, switch off \"Keep This Machine to Itself\" in Tokenmeter's settings.")
              + (card.machine.problem ? "\n" + card.machine.problem + "." : "")
        }

        RowLayout {
            Layout.fillWidth: true; visible: card.online
            Row {
                spacing: 4
                Label { id: speed; text: card.online ? card.report.totals.throughput.toFixed(1) : ""; font.pixelSize: Look.px(22); font.weight: Font.DemiBold; font.family: "monospace" }
                Label { text: "tok/s"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); anchors.baseline: speed.baseline }
            }
            Item { Layout.fillWidth: true }
            Label { text: card.online ? card.report.totals.online + "/" + card.report.totals.servers + " servers" : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
        }
        Meter {
            Layout.fillWidth: true
            visible: card.online && Format.has(card.report.system.gpuPercent)
            title: "GPU"; tint: card.tones.violet
            fraction: card.online ? (card.report.system.gpuPercent || 0) / 100 : 0
            value: card.online && Format.has(card.report.system.gpuPercent) ? card.report.system.gpuPercent.toFixed(0) + "%" : ""
        }
        Meter {
            id: memory
            Layout.fillWidth: true
            readonly property real total: card.online ? card.report.system.memoryTotalGB || 0 : 0
            readonly property real used: card.online ? total - (card.report.system.memoryAvailableGB || 0) : 0
            readonly property int pressure: card.online ? card.report.system.memoryPressure || 0 : 0
            visible: total > 0
            title: "Memory"; tint: pressure >= 4 ? card.tones.red : pressure >= 2 ? card.tones.amber : card.tones.pink
            fraction: total > 0 ? used / total : 0
            value: used.toFixed(0) + " of " + total.toFixed(0) + " GB"
        }
        Label {
            Layout.fillWidth: true; visible: card.online && memory.total > 0; wrapMode: Text.Wrap; font.pixelSize: Look.px(10)
            readonly property real swap: card.online ? card.system.swapUsedGB || 0 : 0
            text: (memory.pressure >= 4 ? "Memory pressure critical.  " : memory.pressure >= 2 ? "Memory pressure elevated.  " : "")
                + (swap > 0.05 ? swap.toFixed(1) + " GB of swap in use. Swapping slows inference sharply." : "No swap in use.")
            color: memory.pressure >= 4 ? card.tones.red : memory.pressure >= 2 || swap > 0.05 ? card.tones.amber : palette.windowText
            opacity: memory.pressure >= 2 || swap > 0.05 ? 1 : 0.5
        }
        ColumnLayout {
            Layout.fillWidth: true; visible: card.online
            spacing: 5
            Repeater {
                model: card.online ? card.report.servers.slice(0, 6) : []
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Rectangle { width: 7; height: 7; radius: 3.5; color: modelData.status === "online" ? card.tones.green : card.tones.grey }
                    Label { Layout.fillWidth: true; text: modelData.model || "No model"; font.pixelSize: Look.px(11); elide: Text.ElideMiddle }
                    Label {
                        font.pixelSize: Look.px(11); font.family: "monospace"; opacity: Look.dim(0.7)
                        text: modelData.status !== "online" ? Format.statusLabel(modelData.status)
                            : Format.has(modelData.generationTPS) ? modelData.generationTPS.toFixed(0) + " tok/s" : modelData.engine
                    }
                }
            }
            Label {
                visible: card.online && card.report.servers.length > 6
                text: card.online ? "and " + (card.report.servers.length - 6) + " more" : ""; font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
            }
        }
        RowLayout {
            Layout.fillWidth: true; visible: card.online
            Label {
                Layout.fillWidth: true; font.pixelSize: Look.px(10); opacity: Look.dim(0.5); elide: Text.ElideRight
                text: card.online ? "Today: " + Format.compactTokens((card.report.today.prompt || 0) + (card.report.today.output || 0)) + " tokens in "
                    + (card.report.today.requests || 0) + " requests" + (card.here && Format.has(card.report.today.streak) ? "  ·  " + card.report.today.streak + "-day streak" : "") : ""
            }
            Label {
                visible: card.here; font.pixelSize: Look.px(10)
                text: "<a href='usage'>View Usage</a>"; linkColor: palette.highlight
                onLinkActivated: card.usageRequested()
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }

        // The machine's network, from traffic already flowing: Tokenmeter sends nothing only to measure it.
        ColumnLayout {
            Layout.fillWidth: true
            visible: card.online && (card.cards.length > 0 || card.links.length > 0 || card.helped.length > 0 || card.sending.length > 0)
            spacing: 5
            Rectangle { Layout.fillWidth: true; height: 1; color: palette.mid; opacity: 0.5 }
            Label { text: "Network"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: 0.8 }
            Repeater {
                model: card.cards
                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    Label { text: modelData.name; font.pixelSize: Look.px(11); font.weight: Font.Medium }
                    Label { text: Format.cardLink(modelData); font.pixelSize: Look.px(10); opacity: Look.dim(0.6) }
                    Item { Layout.fillWidth: true }
                    Label { text: "↓ " + Format.rate(modelData.receivedPerSecond) + "  ↑ " + Format.rate(modelData.sentPerSecond); font.pixelSize: Look.px(11); font.family: "monospace" }
                    HoverHandler { id: cardHover }
                    ToolTip.visible: cardHover.hovered; ToolTip.delay: 600
                    ToolTip.text: "Bytes a second through " + modelData.name + " since the last refresh, from the counters the system keeps for it."
                }
            }
            Repeater {
                model: card.links
                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    Rectangle { width: 6; height: 6; radius: 3; color: card.tones.blue }
                    Label { text: "to " + card.nameOf(modelData.host); font.pixelSize: Look.px(11); elide: Text.ElideRight; Layout.fillWidth: true }
                    Label { text: Format.millis(modelData.roundTripMs) + "  ·  jitter " + Format.millis(modelData.jitterMs); font.pixelSize: Look.px(11); font.family: "monospace"; opacity: Look.dim(0.7) }
                    HoverHandler { id: linkHover }
                    ToolTip.visible: linkHover.hovered; ToolTip.delay: 600
                    ToolTip.text: "The fastest of the calls this machine's Tokenmeter already made to that machine in the last minute; jitter is how much slower the slower ones ran. Nothing is sent only to measure."
                }
            }
            // oMLX's Prefill Accelerator: models here reading their prompts with a helper, and a helper here.
            Repeater {
                model: card.helped
                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    Rectangle { width: 6; height: 6; radius: 3; color: modelData.helper.reading ? card.tones.lime : card.tones.grey }
                    Label {
                        Layout.fillWidth: true; font.pixelSize: Look.px(11); elide: Text.ElideMiddle
                        text: (modelData.helper.reading ? "Prefill via " : "Prefill helper ") + card.nameOf(modelData.helper.name) + "  ·  " + modelData.model
                    }
                    Label {
                        font.pixelSize: Look.px(11); font.family: "monospace"
                        color: modelData.helper.reading ? card.tones.lime : palette.windowText
                        opacity: modelData.helper.reading ? 1 : 0.6
                        text: modelData.helper.reading && Format.has(modelData.helper.held)
                            ? (Format.has(modelData.helper.used) ? modelData.helper.used + "/" : "") + modelData.helper.held + " layers"
                            : Format.helperState(modelData.helper)
                    }
                    HoverHandler { id: helpedHover }
                    ToolTip.visible: helpedHover.hovered; ToolTip.delay: 600
                    ToolTip.text: Format.helperLine(modelData.helper) + (Format.helperLast(modelData.helper) ? "\n" + Format.helperLast(modelData.helper) : "")
                }
            }
            Repeater {
                model: card.sending
                RowLayout {
                    Layout.fillWidth: true; spacing: 6
                    Rectangle { width: 6; height: 6; radius: 3; color: card.tones.lime }
                    Label { text: "Prefill helper → " + card.nameOf(modelData.peer); font.pixelSize: Look.px(11); elide: Text.ElideRight; Layout.fillWidth: true }
                    Label { text: "↑ " + Format.rate(modelData.sentPerSecond); font.pixelSize: Look.px(11); font.family: "monospace"; color: card.tones.lime }
                    HoverHandler { id: sendHover }
                    ToolTip.visible: sendHover.hovered; ToolTip.delay: 600
                    ToolTip.text: "What the oMLX prefill helper on this machine sends to the Mac it helps, from the byte counts the kernel keeps for its open connections (ports 8851 and 8852). Nothing is sent only to measure."
                }
            }
        }
    }
}
