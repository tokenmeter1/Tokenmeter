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

    // "monitor", "usage", "performance", "gizmo", "room", "topology", "engines", "settings", a saved engine's id for that engine's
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
        background: Rectangle {
            color: parent.highlighted ? palette.highlight : parent.hovered ? Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.06) : "transparent"
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 215
            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.03)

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
                SidebarRow { Layout.fillWidth: true; page: "topology"; text: "Topology" }
                SidebarRow { Layout.fillWidth: true; page: "gizmo"; text: "Gizmo" }

                Label {
                    text: "ENGINES"; font.pixelSize: 10; font.weight: Font.DemiBold; opacity: 0.5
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
                            tint: row.highlighted ? palette.highlightedText : palette.text
                        }
                    }
                }
                // This computer first, then the machines added under Other Machines, each with whether it answers.
                Label {
                    text: "SERVERS"; font.pixelSize: 10; font.weight: Font.DemiBold; opacity: 0.5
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
                    text: "APP"; font.pixelSize: 10; font.weight: Font.DemiBold; opacity: 0.5
                    Layout.leftMargin: 16; Layout.topMargin: 16; Layout.bottomMargin: 4
                }
                SidebarRow { Layout.fillWidth: true; page: "engines"; text: "Engines" }
                SidebarRow { Layout.fillWidth: true; page: "settings"; text: "Settings" }
                Item { Layout.fillHeight: true }

                RowLayout {
                    Layout.margins: 14
                    spacing: 8
                    Rectangle { width: 8; height: 8; radius: 4; color: backend.online.length > 0 ? Format.tones(palette.window).green : Format.tones(palette.window).grey }
                    ColumnLayout {
                        spacing: 1
                        Label {
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 11; font.weight: Font.Medium
                            text: !backend.connected ? "Service Not Running"
                                : backend.online.length === 1 ? backend.online[0].model
                                : backend.online.length === 0 ? "No Server Running" : backend.online.length + " Servers Online"
                        }
                        Label {
                            font.pixelSize: 10; opacity: 0.6
                            text: backend.online.length === 0 ? "Watching for servers" : backend.totalThroughput.toFixed(1) + " tok/s"
                        }
                    }
                }
            }
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.1) }
        }

        StackLayout {
            Layout.fillWidth: true; Layout.fillHeight: true
            // A saved engine's id shows that engine's Usage.
            readonly property var pages: ["monitor", "usage", "engines", "performance", "gizmo", "settings"]
            currentIndex: window.current === "topology" ? 13 : window.current === "insights" ? 12 : window.digPage ? 9 : window.current === "sessions" ? 10 : window.current === "lab" ? 11 : window.current === "room" ? 8 : window.remote ? 6 : window.serverPage ? 7 : pages.indexOf(window.current) >= 0 ? pages.indexOf(window.current) : 1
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
                onTopologyRequested: window.current = "topology"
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
            TopologyPage { backend: backend; active: StackLayout.isCurrentItem; onServerRequested: function (machine) { window.current = "server:" + machine } }
        }
    }
}
