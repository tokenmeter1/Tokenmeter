import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami
// The pages shared with the app; install.sh copies ../../ui here.
import "shared"

// Tokenmeter in the system tray or a panel: the gauge, with the speed beside it where there is room; a click
// opens the servers, GPU and memory. It reads the tokenmeter service, like the app.
PlasmoidItem {
    id: root

    // The reader, by a name the popup's own `backend` property doesn't hide.
    readonly property alias reader: backend
    Backend {
        id: backend
        base: Plasmoid.configuration.serviceUrl || "http://127.0.0.1:7733"
        detailed: false
        // Folded, the widget is a gauge and a number: it tells the service nobody is looking, and asks less often
        // while no server is up.
        watching: root.expanded
        interval: root.expanded || backend.online.length > 0 ? 2000 : 6000
    }

    // What Insights noticed, read every half minute: the widget isn't detailed, so the backend doesn't ask by itself.
    Timer { interval: 30000; running: true; repeat: true; triggeredOnStart: true; onTriggered: backend.refreshInsights() }
    readonly property string headline: (backend.insights || {}).headline || ""
    // A high-priority finding asks for attention, as a tray icon does.
    Plasmoid.status: (backend.insights.open || []).some(function (i) { return i.priority >= 2 }) ? PlasmaCore.Types.NeedsAttentionStatus : PlasmaCore.Types.ActiveStatus

    toolTipMainText: "Tokenmeter"
    toolTipSubText: (!backend.connected ? "The Tokenmeter service isn't running"
        : backend.online.length === 0 ? "No server running"
        : backend.totalThroughput.toFixed(1) + " tok/s · " + backend.online.length + (backend.online.length === 1 ? " server online" : " servers online"))
        + (root.headline ? "\n" + root.headline : "")

    // Runs a command: the way a widget starts the app.
    P5Support.DataSource {
        id: runner
        engine: "executable"
        connectedSources: []
        onNewData: function (source) { disconnectSource(source) }
    }
    // Opens the app's window, on the page named when there is one.
    function openApp(page) {
        runner.connectSource("\"$HOME/.local/bin/tokenmeter-app\"" + (page ? " --page " + page : ""))
        root.expanded = false
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: "Open Tokenmeter"
            icon.name: "tokenmeter"
            onTriggered: root.openApp()
        }
    ]

    compactRepresentation: MouseArea {
        id: compact
        readonly property bool roomForSpeed: Plasmoid.configuration.showSpeed && backend.online.length > 0
            && width >= height + speed.implicitWidth + Kirigami.Units.smallSpacing
        Layout.minimumWidth: height + (Plasmoid.configuration.showSpeed && backend.online.length > 0 ? speed.implicitWidth + Kirigami.Units.smallSpacing : 0)
        acceptedButtons: Qt.LeftButton
        onClicked: root.expanded = !root.expanded

        Gauge {
            id: glyph
            width: Math.min(compact.height, compact.width); height: width
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: compact.roomForSpeed ? parent.left : undefined
            anchors.horizontalCenter: compact.roomForSpeed ? undefined : parent.horizontalCenter
            ink: Kirigami.Theme.textColor
            level: backend.level
            active: backend.online.length > 0
        }
        PlasmaComponents.Label {
            id: speed
            visible: compact.roomForSpeed
            anchors.left: glyph.right
            anchors.leftMargin: Kirigami.Units.smallSpacing
            anchors.verticalCenter: parent.verticalCenter
            text: backend.totalThroughput.toFixed(0) + " tok/s"
            font.features: { "tnum": 1 }
        }
    }

    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 20
        Layout.preferredWidth: Kirigami.Units.gridUnit * 22
        Layout.minimumHeight: popup.implicitHeight
        Layout.preferredHeight: popup.implicitHeight
        // The shared pages take their colours from the palette; give them the Plasma theme's.
        // The window colour tells them whether the theme is light or dark, for the state colours.
        palette.window: Kirigami.Theme.backgroundColor
        palette.text: Kirigami.Theme.textColor
        palette.windowText: Kirigami.Theme.textColor
        palette.buttonText: Kirigami.Theme.textColor
        palette.highlight: Kirigami.Theme.highlightColor

        TrayPopup {
            id: popup
            anchors.fill: parent
            // Not `backend: backend`: inside TrayPopup that name is its own (empty) property, not the reader above,
            // so the popup read nothing and always said the service wasn't running.
            backend: root.reader
            onOpenRequested: function (page) { root.openApp(page) }
        }
    }
}
