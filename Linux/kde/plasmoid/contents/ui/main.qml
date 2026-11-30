import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami
// The pages shared with the app; install.sh copies ../../ui here.
import "shared"
import "shared/Format.js" as Format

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
        // Every connected machine's servers too, added up with this one's (see Backend.meshServers).
        readsMachines: true
        // Folded, the widget is a gauge and a number: it tells the service nobody is looking, and asks less often
        // while no server is up.
        watching: root.expanded
        interval: root.expanded || backend.meshOnline.length > 0 ? 2000 : 6000
    }

    // What Insights noticed, read every half minute: the widget isn't detailed, so the backend doesn't ask by itself.
    Timer { interval: 30000; running: true; repeat: true; triggeredOnStart: true; onTriggered: backend.refreshInsights() }
    readonly property string headline: (backend.insights || {}).headline || ""
    // A high-priority finding asks for attention, as a tray icon does.
    Plasmoid.status: (backend.insights.open || []).some(function (i) { return i.priority >= 2 }) ? PlasmaCore.Types.NeedsAttentionStatus : PlasmaCore.Types.ActiveStatus

    toolTipMainText: "Tokenmeter"
    // What the popup shows, as lines: the speed of the whole mesh, a line per model (the same model on several
    // machines as one, with where it runs), today's tokens on every machine, and Insights' headline.
    toolTipSubText: {
        if (!backend.connected) return "The Tokenmeter service isn't running"
        if (backend.meshServers.length === 0) return "No server running" + (root.headline ? "\n" + root.headline : "")
        var wide = backend.meshMachines.length > 0
        var lines = [backend.meshThroughput.toFixed(1) + " tok/s · " + backend.meshOnline.length + " of " + backend.meshServers.length
                     + (backend.meshServers.length === 1 ? " server online" : " servers online")
                     + (wide ? " on " + (backend.meshMachines.length + 1) + " machines" : "")]
        backend.meshModels.forEach(function (row) {
            var lead = row.servers[0].server
            var state = row.online === 0 ? Format.statusLabel(lead.status)
                : row.servers.some(function (e) { return Format.has(e.server.generationTPS) }) ? row.throughput.toFixed(1) + " tok/s" : "Online"
            var places = []
            row.servers.forEach(function (e) { if (places.indexOf(e.machineName) < 0) places.push(e.machineName) })
            lines.push((row.model || "No model") + " · " + state + (wide ? " · " + places.join(", ") : ""))
        })
        lines.push("Today: " + Format.compactTokens(backend.meshToday.tokens) + " tokens in " + backend.meshToday.requests + " requests")
        if (root.headline) lines.push(root.headline)
        return lines.join("\n")
    }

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
        // In the system tray the tray gives the widget an icon-sized cell (larger only when it scales its icons to
        // fit), so the dial fills it. On a panel the widget gets the whole thickness: there the dial is drawn at the
        // size the tray draws its icons, not as tall as the panel (it was, and looked huge next to the tray).
        readonly property bool inTray: !!Plasmoid.containment && ["org.kde.plasma.systemtray", "org.kde.plasma.private.systemtray"].indexOf(Plasmoid.containment.pluginName) >= 0
        readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
        readonly property int thickness: vertical ? width : height
        readonly property int glyphSize: inTray ? Math.min(width, height)
            : Math.min(thickness, Kirigami.Units.iconSizes.smallMedium)
        readonly property bool wantsSpeed: !inTray && !vertical && Plasmoid.configuration.showSpeed && backend.meshOnline.length > 0
        readonly property bool roomForSpeed: wantsSpeed && width >= glyphSize + speed.implicitWidth + Kirigami.Units.smallSpacing
        Layout.minimumWidth: vertical ? -1 : glyphSize + (wantsSpeed ? speed.implicitWidth + Kirigami.Units.smallSpacing : 0)
        Layout.preferredWidth: Layout.minimumWidth
        Layout.minimumHeight: vertical ? glyphSize : -1
        acceptedButtons: Qt.LeftButton
        onClicked: root.expanded = !root.expanded

        Gauge {
            id: glyph
            width: compact.glyphSize; height: width
            // Placed by x, not by swapping a left anchor for a centre one: for a moment the swap held both, which
            // stretched the dial to the whole widget's width, and it stayed that big (the huge icon on a panel).
            x: compact.roomForSpeed ? 0 : Math.round((compact.width - width) / 2)
            anchors.verticalCenter: parent.verticalCenter
            ink: Kirigami.Theme.textColor
            level: backend.meshLevel
            active: backend.meshOnline.length > 0
        }
        PlasmaComponents.Label {
            id: speed
            visible: compact.roomForSpeed
            anchors.left: glyph.right
            anchors.leftMargin: Kirigami.Units.smallSpacing
            anchors.verticalCenter: parent.verticalCenter
            text: backend.meshThroughput.toFixed(0) + " tok/s"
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
            widgetVersion: Plasmoid.metaData.version || ""
            onOpenRequested: function (page) { root.openApp(page) }
            onRestartPlasmaRequested: {
                root.expanded = false
                runner.connectSource("systemctl --user restart plasma-plasmashell")
            }
        }
    }
}
