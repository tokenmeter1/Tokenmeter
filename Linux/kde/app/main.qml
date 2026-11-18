import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../ui"
import "../ui/Format.js" as Format

// The Tokenmeter window: a sidebar of pages and saved engines, like the Mac app's. It shows what the tokenmeter
// service reports, so the service must be running (see Linux/README.md).
ApplicationWindow {
    id: window
    width: 1180; height: 800
    minimumWidth: 760; minimumHeight: 520
    visible: true
    title: "Tokenmeter"

    // Every page wears the Machine Room's colours, whatever the desktop's theme: the window hands them to every
    // control as its palette, and pages that colour themselves from `palette` follow.
    readonly property var room: Format.room
    color: room.background
    palette.window: room.background
    palette.windowText: room.ink
    palette.base: room.field
    palette.alternateBase: room.surface
    palette.text: room.ink
    palette.button: room.raised
    palette.buttonText: room.ink
    palette.brightText: "#ffffff"
    palette.highlight: room.accent
    palette.highlightedText: room.onAccent
    palette.placeholderText: room.faint
    palette.toolTipBase: room.raised
    palette.toolTipText: room.ink
    palette.link: room.accent
    palette.linkVisited: Format.darkTones.lilac
    palette.light: "#2c3850"
    palette.midlight: "#253046"
    palette.mid: "#1c2536"
    palette.dark: "#0a0f1a"
    palette.shadow: "#05080f"

    // "monitor", "usage", "performance", "gizmo", "room", "engines", "settings", a saved engine's id for that engine's
    // own Usage page, the key of an engine saved on another machine ("remote:<machine>/<id>"), or a machine of
    // the Servers section ("server:here", or "server:" and the address it was added by), or that machine's Dig Deeper
    // page ("dig:here", "dig:<address>").
    property string current: {
        // `--page usage` (or any other page's name) opens on that page.
        var index = Qt.application.arguments.indexOf("--page")
        return index >= 0 && index + 1 < Qt.application.arguments.length ? Qt.application.arguments[index + 1] : "monitor"
    }
    readonly property var engine: backend.engines.find(function (e) { return e.id === current }) || null
    readonly property bool remote: current.indexOf("remote:") === 0
    readonly property bool serverPage: current.indexOf("server:") === 0
    // Dig Deeper for a machine of the Servers section: "dig:here" or "dig:" and its address.
    readonly property bool digPage: current.indexOf("dig:") === 0
    readonly property var shared: backend.sharedEngines.find(function (e) { return e.key === current }) || null

    Backend {
        id: backend
        // `--mock <folder>` shows sample answers instead of a running service.
        mock: {
            var index = Qt.application.arguments.indexOf("--mock")
            return index >= 0 && index + 1 < Qt.application.arguments.length ? Qt.application.arguments[index + 1] : ""
        }
    }

    component SidebarRow: ItemDelegate {
        property string page
        width: ListView.view ? ListView.view.width : parent.width
        highlighted: window.current === page
        onClicked: window.current = page
        leftPadding: 16
        rightPadding: 16
        implicitHeight: 28
        // Like the Machine Room's lens tabs: the chosen row lit in ink, with the Room's blue at its edge.
        contentItem: Label {
            text: parent.text; elide: Text.ElideRight; verticalAlignment: Text.AlignVCenter
            color: parent.highlighted ? window.room.ink : window.room.soft
            font.weight: parent.highlighted ? Font.DemiBold : Font.Normal
        }
        background: Rectangle {
            color: parent.highlighted ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.1) : parent.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.05) : "transparent"
            Rectangle { visible: parent.parent.highlighted; width: 3; height: parent.height; color: window.room.accent }
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 215
            color: window.room.sidebar

            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: 10
                spacing: 0

                SidebarRow { Layout.fillWidth: true; page: "monitor"; text: "Monitor" }
                SidebarRow {
                    id: insightsRow
                    Layout.fillWidth: true; page: "insights"; text: "Insights"
                    rightPadding: 34
                    // How many findings are open, while any is.
                    Rectangle {
                        readonly property int count: (backend.insights.open || []).length
                        visible: count > 0
                        anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                        radius: height / 2; height: 16; width: Math.max(16, badge.implicitWidth + 10)
                        color: Format.tones(palette.window).amber
                        Label { id: badge; anchors.centerIn: parent; text: parent.count; font.pixelSize: 10; font.weight: Font.DemiBold; color: Format.tones(palette.window).onTone }
                    }
                }
                SidebarRow { Layout.fillWidth: true; page: "usage"; text: "Usage" }
                SidebarRow { Layout.fillWidth: true; page: "performance"; text: "Performance" }
                SidebarRow { Layout.fillWidth: true; page: "sessions"; text: "Sessions" }
                SidebarRow { Layout.fillWidth: true; page: "lab"; text: "Tuning Lab" }
                SidebarRow { Layout.fillWidth: true; page: "room"; text: "Machine Room" }
                SidebarRow { Layout.fillWidth: true; page: "gizmo"; text: "Gizmo" }

                Label {
                    text: "ENGINES"; font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 0.9; color: window.room.muted
                    Layout.leftMargin: 16; Layout.topMargin: 16; Layout.bottomMargin: 4
                    visible: backend.engines.length + backend.sharedEngines.length > 0
                }
                Repeater {
                    model: backend.engines
                    SidebarRow { Layout.fillWidth: true; page: modelData.id; text: modelData.name }
                }
                // Engines saved on other machines' Tokenmeters: marked, and only to look at.
                Repeater {
                    model: backend.sharedEngines
                    SidebarRow {
                        id: row
                        Layout.fillWidth: true; page: modelData.key; text: modelData.engine.name
                        rightPadding: 34
                        RemoteMark {
                            anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                            from: modelData.machineName
                            tint: window.room.ink
                        }
                    }
                }
                // This computer first, then the machines added under Other Machines, each with whether it answers.
                Label {
                    text: "SERVERS"; font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 0.9; color: window.room.muted
                    Layout.leftMargin: 16; Layout.topMargin: 16; Layout.bottomMargin: 4
                }
                Repeater {
                    model: backend.serverKeys.keys
                    SidebarRow {
                        readonly property var row: backend.serverRow(modelData)
                        Layout.fillWidth: true; page: "server:" + modelData
                        text: row.local ? "This PC" : row.name || row.address
                        rightPadding: 34
                        ToolTip.visible: hovered && (!row.local || row.name !== "")
                        ToolTip.text: row.local ? row.name : row.address + (row.online ? "" : " · not answering")
                        Rectangle {
                            anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
                            width: 8; height: 8; radius: 4
                            color: row.online ? Format.tones(palette.window).green : Format.tones(palette.window).grey
                        }
                    }
                }
                // Last, like the Mac's App section: managing engines, then Settings.
                Label {
                    text: "APP"; font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 0.9; color: window.room.muted
                    Layout.leftMargin: 16; Layout.topMargin: 16; Layout.bottomMargin: 4
                }
                SidebarRow { Layout.fillWidth: true; page: "engines"; text: "Engines" }
                SidebarRow { Layout.fillWidth: true; page: "settings"; text: "Settings" }
                Item { Layout.fillHeight: true }

                RowLayout {
                    Layout.margins: 14
                    spacing: 8
                    // This computer's servers that are up, then the connected machines' (their Monitor cards).
                    readonly property var up: backend.online.filter(Format.serving).map(function (s) { return { model: s.model, machine: "", tps: s.generationTPS || 0 } })
                        .concat(backend.remoteCards.filter(function (c) { return Format.serving(c.server) })
                                .map(function (c) { return { model: c.server.model, machine: c.machineName, tps: c.server.generationTPS || 0 } }))
                    Rectangle { width: 8; height: 8; radius: 4; color: parent.up.length > 0 ? Format.tones(palette.window).green : Format.tones(palette.window).grey }
                    ColumnLayout {
                        spacing: 1
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 11; font.weight: Font.Medium
                            readonly property var up: parent.parent.up
                            text: !backend.connected ? "Service Not Running"
                                : up.length === 1 ? up[0].model + (up[0].machine ? " on " + up[0].machine : "")
                                : up.length === 0 ? "No Server Running" : up.length + " Servers Online"
                        }
                        Label {
                            font.pixelSize: 10; opacity: 0.6
                            readonly property var up: parent.parent.up
                            text: up.length === 0 ? "Watching for servers"
                                : up.reduce(function (sum, s) { return sum + s.tps }, 0).toFixed(1) + " tok/s"
                        }
                    }
                }
            }
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: window.room.line }
        }

        StackLayout {
            Layout.fillWidth: true; Layout.fillHeight: true
            // A saved engine's id shows that engine's Usage.
            readonly property var pages: ["monitor", "usage", "engines", "performance", "gizmo", "settings"]
            currentIndex: window.current === "insights" ? 12 : window.digPage ? 9 : window.current === "sessions" ? 10 : window.current === "lab" ? 11 : window.current === "room" ? 8 : window.remote ? 6 : window.serverPage ? 7 : pages.indexOf(window.current) >= 0 ? pages.indexOf(window.current) : 1
            MonitorPage { backend: backend; onUsageRequested: window.current = "usage"; onInsightsRequested: window.current = "insights" }
            // All use, or a saved engine's, which also has a Telemetry tab: what Tokenmeter can see of it.
            Item {
                id: usageTabs
                property string tab: "usage"
                readonly property bool telemetry: window.engine !== null && tab === "telemetry"
                UsagePage { anchors.fill: parent; visible: !usageTabs.telemetry; backend: backend; engine: window.engine; active: usageTabs.StackLayout.isCurrentItem && visible }
                TelemetryPage { anchors.fill: parent; visible: usageTabs.telemetry; backend: backend; engine: window.engine }
                Row {
                    visible: window.engine !== null
                    anchors.top: parent.top; anchors.right: parent.right; anchors.topMargin: 24; anchors.rightMargin: 28
                    Repeater {
                        model: [{ id: "usage", title: "Usage" }, { id: "telemetry", title: "Telemetry" }]
                        Button {
                            text: modelData.title
                            checkable: true; autoExclusive: true
                            checked: usageTabs.tab === modelData.id
                            flat: !checked
                            onClicked: usageTabs.tab = modelData.id
                        }
                    }
                }
            }
            EnginesPage {
                backend: backend
                onUsageRequested: function (engine) { window.current = engine.id }
                onRemoteRequested: function (shared) { window.current = shared.key }
            }
            PerformancePage { backend: backend; active: StackLayout.isCurrentItem }
            GizmoPage { backend: backend; active: StackLayout.isCurrentItem }
            SettingsPage { backend: backend; active: StackLayout.isCurrentItem }
            RemoteEnginePage { backend: backend; shared: window.shared }
            ServerPage {
                backend: backend; serverId: window.serverPage ? window.current.slice(7) : "here"; active: StackLayout.isCurrentItem
                onDigRequested: window.current = "dig:" + serverId
                onLabRequested: function (finding) { labPage.ask(finding); window.current = "lab" }
            }
            RoomPage {
                backend: backend; active: StackLayout.isCurrentItem
                onPerformanceRequested: window.current = "performance"
                onServerRequested: function (machine) { window.current = "server:" + machine }
            }
            DigPage {
                backend: backend; active: StackLayout.isCurrentItem
                machineId: window.digPage ? window.current.slice(4) : "here"
                machineName: machineId === "here" ? "This PC" : machineId
                onBackRequested: window.current = "server:" + machineId
            }
            SessionsPage { backend: backend; active: StackLayout.isCurrentItem }
            LabPage { id: labPage; backend: backend; active: StackLayout.isCurrentItem }
            InsightsPage { backend: backend; onDoctorRequested: window.current = "server:here" }
        }
    }
}
