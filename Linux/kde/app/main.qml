import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../ui"
import "../ui/Format.js" as Format
import "../ui/Look"
import "AppVersion.js" as AppVersion

// The Tokenmeter window: a sidebar of pages and saved engines, like the Mac app's. It shows what the tokenmeter
// service reports, so the service must be running (see Linux/README.md).
ApplicationWindow {
    id: window
    width: 1180; height: 800
    minimumWidth: 760; minimumHeight: 520
    // Shown once it has been given back the size and place it was left at (see `place` below).
    visible: false
    title: "Tokenmeter"
    // Text with no size of its own follows the desktop's font at the chosen text size (Settings › General).
    font.pointSize: (Qt.application.font.pointSize > 0 ? Qt.application.font.pointSize : 10) * Look.scale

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

    // "monitor", "usage", "performance", "gizmo", "room", "engines", "agents", "settings", a saved engine's id for that engine's
    // own Usage page, the key of an engine saved on another machine ("remote:<machine>/<id>"), or a machine of
    // the Machines section ("server:here", or "server:" and the address it was added by), or that machine's Dig Deeper
    // page ("dig:here", "dig:<address>").
    property string current: {
        // `--page usage` (or any other page's name) opens on that page.
        var index = Qt.application.arguments.indexOf("--page")
        return index >= 0 && index + 1 < Qt.application.arguments.length ? Qt.application.arguments[index + 1] : "monitor"
    }
    // Welcome (`GET /setup`): whether its row is in the sidebar. A window that was given no page opens on it
    // while it is, so a new install starts there; once closed or done, the window opens on the Monitor.
    property bool welcome: false
    property bool welcomeAsked: false
    // Things to improve on the Setup page, for the dot by its row; bumped after a fix so the pages read again.
    property int setupImprove: 0
    property int setupRevision: 0
    property int tourAsked: 0
    function askSetup() { backend.get("/setup/map", function (got) { if (got) window.setupImprove = got.improve }) }
    onSetupRevisionChanged: askSetup()
    Timer { interval: 30000; repeat: true; triggeredOnStart: true; running: window.shown && backend.running; onTriggered: window.askSetup() }
    function askWelcome() {
        service.get("/setup", function (answer) {
            // With sample answers (screenshots, tests) the row shows only on the page itself.
            welcome = answer.shown === true && backend.mock === ""
            if (!welcomeAsked && welcome && current === "monitor" && Qt.application.arguments.indexOf("--page") < 0) current = "welcome"
            welcomeAsked = true
        })
    }
    readonly property var engine: backend.engines.find(function (e) { return e.id === current }) || null
    readonly property bool remote: current.indexOf("remote:") === 0
    readonly property bool serverPage: current.indexOf("server:") === 0
    // Dig Deeper for a machine of the Machines section: "dig:here" or "dig:" and its address.
    readonly property bool digPage: current.indexOf("dig:") === 0
    readonly property var shared: backend.sharedEngines.find(function (e) { return e.key === current }) || null

    // The window opens where it was left, at the size it was left, kept in the Window category of
    // ~/.config/tokenmeter-kde.conf as {"x", "y", "width", "height", "maximized"}. On Wayland a program can't
    // choose or learn where its window is (the compositor places it), so there only the size and maximized are kept;
    // KWin can remember the place itself with a window rule (see docs/wiki/Troubleshooting.md). With --mock (sample answers, for
    // screenshots and tests) nothing is read or saved, so the window always opens at 1180 x 800.
    readonly property bool keepsPlace: Qt.platform.pluginName.indexOf("wayland") < 0
    readonly property var kept: backend.mock === "" ? backend.keptSettings("Window", "geometry") : null
    property bool placed: false

    // The service hasn't answered for a second and a half (see ServiceStopped).
    property bool serviceDown: false
    Timer {
        running: !backend.connected && backend.error !== "" && !window.serviceDown
        interval: 1500
        onTriggered: window.serviceDown = true
    }
    Connections { target: backend; function onConnectedChanged() { if (backend.connected) { window.serviceDown = false; if (!window.welcomeAsked) window.askWelcome() } } }

    function keptGeometry() {
        if (!kept || kept.geometry === "") return null
        try { return JSON.parse(kept.geometry) } catch (e) { return null }
    }

    // Whether enough of a window at x, y (its top left inside the frame) and `w` wide is on a screen to drag it by
    // its title bar: a screen unplugged since it was saved leaves it nowhere to be seen.
    function reachable(x, y, w) {
        var screens = Qt.application.screens
        for (var i = 0; i < screens.length; i++) {
            var s = screens[i]
            var across = Math.min(x + w, s.virtualX + s.width) - Math.max(x, s.virtualX)
            var down = Math.min(y + 30, s.virtualY + s.height) - Math.max(y - 30, s.virtualY)
            if (across >= Math.min(120, w) && down >= 20) return true
        }
        return false
    }

    function place() {
        var g = keptGeometry()
        if (g) {
            // No bigger than the screen it opens on (a smaller display may have taken the big one's place).
            if (g.width >= minimumWidth) width = Math.min(g.width, Math.max(minimumWidth, screen.desktopAvailableWidth))
            if (g.height >= minimumHeight) height = Math.min(g.height, Math.max(minimumHeight, screen.desktopAvailableHeight))
            if (keepsPlace && typeof g.x === "number" && typeof g.y === "number") {
                if (reachable(g.x, g.y, width)) {
                    x = g.x; y = g.y
                } else {
                    // Off every screen now: the middle of the screen the window opens on instead.
                    x = screen.virtualX + Math.max(0, (screen.width - width) / 2)
                    y = screen.virtualY + Math.max(0, (screen.height - height) / 2)
                }
            }
        }
        placed = true
        if (g && g.maximized) showMaximized(); else show()
    }

    function savePlace() {
        if (!kept || !placed || !visible) return
        var g = keptGeometry() || {}
        if (visibility === Window.Maximized || visibility === Window.FullScreen) {
            // Maximized, the size and place to keep are the ones it goes back to, saved before.
            g.maximized = true
        } else if (visibility === Window.Windowed) {
            g.maximized = false
            g.width = width; g.height = height
            if (keepsPlace) { g.x = x; g.y = y }
        } else {
            return
        }
        var text = JSON.stringify(g)
        if (text !== kept.geometry) kept.geometry = text
    }

    Timer { id: saveSoon; interval: 400; onTriggered: window.savePlace() }
    onXChanged: if (placed) saveSoon.restart()
    onYChanged: if (placed) saveSoon.restart()
    onWidthChanged: if (placed) saveSoon.restart()
    onHeightChanged: if (placed) saveSoon.restart()
    onVisibilityChanged: if (placed) saveSoon.restart()
    onClosing: savePlace()
    Component.onCompleted: place()

    // Whether the window can be seen: not while it is minimized, or closed with the notification area icon still
    // there. Out of sight, nothing asks the service and no page reads or moves; everything is read again at once
    // when the window comes back.
    readonly property bool shown: visible && visibility !== Window.Minimized && visibility !== Window.Hidden

    // The pages are built inside LazyPage, where a bare `backend` would mean the page's own property, so they
    // are handed the service by this name.
    readonly property alias service: backend

    Backend {
        id: backend
        running: window.shown
        // `--mock <folder>` shows sample answers instead of a running service.
        mock: {
            var index = Qt.application.arguments.indexOf("--mock")
            return index >= 0 && index + 1 < Qt.application.arguments.length ? Qt.application.arguments[index + 1] : ""
        }
    }

    // The window's way to start the service (Linux/flatpak/window/service.cpp); null when run without it.
    readonly property var control: typeof serviceControl !== "undefined" ? serviceControl : null

    // Does an action of the command palette or of Welcome (see App/CommandPalette.swift).
    function perform(action) {
        var colon = action.indexOf(":")
        var kind = colon < 0 ? action : action.slice(0, colon), rest = colon < 0 ? "" : action.slice(colon + 1)
        switch (kind) {
        case "page": current = rest; break
        case "server": current = "server:" + rest; break
        case "engine": current = rest; break
        case "settings":
            if (rest === "agents") { current = "agents"; break }
            // Other Machines moved from Settings to the Mesh page.
            if (rest === "machines") { current = "mesh"; break }
            current = "settings"; settingsSlot.active = true
            Qt.callLater(function () { settingsSlot.item.reveal(rest) })
            break
        case "connect-agent":
            current = "agents"; agentsSlot.active = true
            Qt.callLater(function () { agentsSlot.item.connectAgent(rest) })
            break
        case "pin-strip": pinnedStrip.toggle(); break
        case "watch-live":
            current = "performance"; performanceSlot.active = true
            Qt.callLater(function () { performanceSlot.item.watchLive() })
            break
        case "add-engine":
            current = "engines"; enginesSlot.active = true
            Qt.callLater(function () { enginesSlot.item.addEngine() })
            break
        case "lab":
            labSlot.active = true; labSlot.item.server = rest; current = "lab"
            break
        case "copy":
            clipboard.text = rest; clipboard.selectAll(); clipboard.copy()
            toast.say("Copied " + rest)
            break
        case "login":
            if (control && control.canStartAtLogin) { control.start(true); toast.say("The service now starts when you log in.") }
            break
        case "drill": backend.startDrill(rest); break
        case "gizmo-presence":
            backend.send("POST", "/gizmo", { action: "presence", value: rest }, function (error) {
                if (!error) toast.say("Gizmo on pages: " + rest.charAt(0).toUpperCase() + rest.slice(1))
            })
            break
        case "figure":
            // A figure found by its words: its page, with Gizmo pointing at it and saying what it is.
            current = rest.split(".")[0]
            gizmoDock.showFigure(rest)
            break
        case "gizmo-explain": gizmoDock.explain(true); break
        case "setup-fix":
            // A button of the Setup page or of Welcome's tour: a proxy made, an MCP server routed through one.
            backend.send("POST", "/setup/fix", { fix: rest }, function (error) {
                toast.say(error ? error : rest.indexOf("engine|") === 0 ? "Engine Proxy made. Point the agent at its port." : "Routed through the MCP Proxy. Restart the agent to use it.")
                window.setupRevision++
            })
            break
        case "tour":
            // Welcome's tour from its first step, even with Welcome closed.
            window.tourAsked++
            current = "welcome"
            break
        case "setup":
            backend.send("POST", "/setup", { shown: true }, function () { window.welcome = true; if (welcomeSlot.item) welcomeSlot.item.load() })
            current = "welcome"
            break
        }
    }

    // Ctrl K opens the command palette; Ctrl 1 to 9 open the pages in the sidebar's order (Settings is 9), as
    // ⌘1 to ⌘9 do on the Mac.
    Shortcut { sequence: "Ctrl+K"; context: Qt.ApplicationShortcut; onActivated: commandPalette.opened ? commandPalette.close() : commandPalette.open() }
    // ? starts Gizmo's Explain mode (not while typing), Esc ends it.
    Shortcut {
        sequence: "?"
        context: Qt.ApplicationShortcut
        enabled: !(window.activeFocusItem && window.activeFocusItem.cursorPosition !== undefined) && !commandPalette.opened
        onActivated: gizmoDock.explain(!gizmoDock.explaining)
    }
    Shortcut { sequence: "Esc"; context: Qt.ApplicationShortcut; enabled: gizmoDock.explaining; onActivated: gizmoDock.explain(false) }
    readonly property var numbered: ["monitor", "insights", "usage", "performance", "sessions", "lab", "room", "gizmo", "settings"]
    Instantiator {
        model: 9
        delegate: Shortcut {
            sequence: "Ctrl+" + (index + 1)
            context: Qt.ApplicationShortcut
            onActivated: { commandPalette.close(); window.current = window.numbered[index] }
        }
    }

    // The empty pages' buttons (EmptyState.qml) do the same actions as the command palette.
    Connections {
        target: window.service
        function onActionRequested(action) { window.perform(action) }
    }

    // The pinned strip (speed, queue, GPU, power above the other windows): the command palette shows and hides it,
    // `--strip` opens it with the window (for pictures and the checks), and it comes back if it was left showing.
    PinnedStrip {
        id: pinnedStrip
        backend: window.service
        onOpenRequested: { window.show(); window.raise(); window.requestActivate() }
        Component.onCompleted: {
            if (Qt.application.arguments.indexOf("--strip") >= 0) show_()
            else if (Qt.application.arguments.indexOf("--mock") < 0) restore()
        }
    }
    CommandPalette {
        id: commandPalette
        parent: Overlay.overlay
        backend: window.service
        unavailable: window.control && window.control.canStartAtLogin ? [] : ["login"]
        onChosen: function (item) { window.perform(item.action) }
    }

    // The Share buttons' sheet: a picture of a card with names and addresses taken out.
    ShareSheet {
        id: shareSheet
        parent: Overlay.overlay
        backend: window.service
    }
    Connections {
        target: window.service
        function onShareRequested(kind, params) { shareSheet.show(kind, params) }
    }

    // For "Copy the API address of …".
    TextEdit { id: clipboard; visible: false }

    // A line at the bottom of the window for a moment, after a copy.
    Rectangle {
        id: toast
        parent: Overlay.overlay
        z: 10
        function say(text) { words.text = text; opacity = 1; hideToast.restart() }
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
        y: parent ? parent.height - height - 24 : 0
        width: words.implicitWidth + 28; height: 32; radius: 8
        color: window.room.raised; border.color: window.room.line
        Label { id: words; anchors.centerIn: parent; color: window.room.ink; font.pixelSize: Look.px(12) }
        Timer { id: hideToast; interval: 2200; onTriggered: toast.opacity = 0 }
    }

    component SidebarRow: ItemDelegate {
        property string page
        // During a drill only the pages it has a recording for can be opened.
        enabled: backend.drill === null || window.drillPages.indexOf(page) >= 0
        opacity: enabled ? 1 : 0.35
        width: ListView.view ? ListView.view.width : parent.width
        highlighted: window.current === page
        onClicked: window.current = page
        leftPadding: 16
        rightPadding: 16
        implicitHeight: 28
        // Like the Machine Room's lens tabs: the chosen row lit in ink, with the Room's blue at its edge.
        // The pages' rows carry a line icon in the Room's blue, like the Mac's sidebar; engines and servers don't.
        property string glyph
        contentItem: RowLayout {
            spacing: 9
            SidebarIcon { visible: name !== ""; name: parent.parent.glyph; color: window.room.accent }
            Label {
                Layout.fillWidth: true
                text: parent.parent.text; elide: Text.ElideRight; verticalAlignment: Text.AlignVCenter
                color: parent.parent.highlighted ? window.room.ink : window.room.soft
                font.weight: parent.parent.highlighted ? Font.DemiBold : Font.Normal
            }
        }
        background: Rectangle {
            color: parent.highlighted ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.1) : parent.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.05) : "transparent"
            Rectangle { visible: parent.parent.highlighted; width: 3; height: parent.height; color: window.room.accent }
            // Reached with Tab or the arrow keys: a ring in the Room's blue.
            border.width: parent.visualFocus ? 2 : 0; border.color: window.room.accent
        }
        Accessible.role: Accessible.PageTab
        Keys.onDownPressed: nextItemInFocusChain(true).forceActiveFocus(Qt.TabFocusReason)
        Keys.onUpPressed: nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason)
    }

    // The sidebar has three groups: the pages, MACHINES (each machine opens to show its engines) and APP. The two
    // named groups fold at their heading and a machine at its arrow. Which are folded is kept across launches as
    // the names that are not as they start out, one per line: "machines", "app" and "machine:<key>". Groups and
    // this computer start open, the other machines shut, so a mesh of many machines stays a short list.
    readonly property var sidebarKept: backend.mock === "" ? backend.keptSettings("Sidebar", "flipped") : null
    property var sidebarFlipped: (sidebarKept ? sidebarKept.flipped : "").split("\n").filter(function (name) { return name !== "" })
    function shut(name) {
        var usual = name.indexOf("machine:") === 0 && name !== "machine:here"
        return (sidebarFlipped.indexOf(name) >= 0) !== usual
    }
    function fold(name) {
        var at = sidebarFlipped.indexOf(name), next = sidebarFlipped.slice()
        if (at >= 0) next.splice(at, 1); else next.push(name)
        sidebarFlipped = next
        if (sidebarKept) sidebarKept.flipped = next.join("\n")
    }
    // An address without its port, so "studio.local" and "studio.local:7733" are one machine.
    function machineHost(address) { return String(address).replace(/:\d+$/, "") }
    // The engines saved on the machine at `address`, as its Tokenmeter lists them (Backend.sharedEngines).
    function enginesOn(address) {
        return backend.sharedEngines.filter(function (shared) { return window.machineHost(shared.machine) === window.machineHost(address) })
    }
    // The machines with engines that the sidebar's machine list doesn't hold, one address per line.
    readonly property string strayMachines: {
        var known = backend.serverKeys.keys.map(function (key) { return window.machineHost(backend.serverRow(key).address || key) }), seen = []
        backend.sharedEngines.forEach(function (shared) {
            if (known.indexOf(window.machineHost(shared.machine)) < 0 && seen.indexOf(shared.machine) < 0) seen.push(shared.machine)
        })
        return seen.join("\n")
    }
    // The page an engine row opens belongs to a machine: when it is opened from elsewhere (the command palette, an
    // engine's card), its machine and the group open, so the lit row is in view.
    function showRow(page) {
        if (page === "engines" || page === "agents" || page === "mesh" || page === "settings") { if (shut("app")) fold("app"); return }
        var name = ""
        if (page.indexOf("server:") === 0) name = "machines"
        else if (page.indexOf("remote:") === 0) {
            var shared = backend.sharedEngines.filter(function (s) { return s.key === page })[0]
            if (!shared) return
            var keys = backend.serverKeys.keys.filter(function (key) { return window.machineHost(backend.serverRow(key).address || key) === window.machineHost(shared.machine) })
            name = "machine:" + (keys.length > 0 ? keys[0] : shared.machine)
        } else if (backend.engines.some(function (engine) { return engine.id === page })) name = "machine:here"
        if (name === "") return
        if (shut("machines")) fold("machines")
        if (name !== "machines" && shut(name)) fold(name)
    }

    // A group's heading: a click folds the group or opens it again.
    component SidebarHead: ItemDelegate {
        id: head
        property string name
        Layout.fillWidth: true
        Layout.topMargin: 12
        implicitHeight: 24
        leftPadding: 16; rightPadding: 14
        onClicked: window.fold(name)
        Accessible.role: Accessible.Button
        Accessible.name: text + (window.shut(name) ? ", folded" : ", open")
        contentItem: RowLayout {
            spacing: 6
            Label {
                Layout.fillWidth: true
                text: head.text; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.9; color: window.room.muted
                verticalAlignment: Text.AlignVCenter
            }
            SidebarArrow { open: !window.shut(head.name); visible: head.hovered || head.visualFocus || !open }
        }
        background: Rectangle { color: "transparent"; border.width: head.visualFocus ? 1 : 0; border.color: window.room.accent; radius: 4 }
    }
    // The small arrow of a heading or a machine: pointing right when folded, down when open.
    component SidebarArrow: Canvas {
        property bool open: true
        property color tint: window.room.muted
        implicitWidth: 9; implicitHeight: 9
        onOpenChanged: requestPaint()
        onTintChanged: requestPaint()
        onPaint: {
            var c = getContext("2d")
            c.reset()
            c.strokeStyle = tint; c.lineWidth = 1.4; c.lineCap = "round"; c.lineJoin = "round"
            c.beginPath()
            if (open) { c.moveTo(1.5, 3); c.lineTo(4.5, 6.5); c.lineTo(7.5, 3) }
            else { c.moveTo(3, 1.5); c.lineTo(6.5, 4.5); c.lineTo(3, 7.5) }
            c.stroke()
        }
    }
    // A machine's row: its arrow opens its engines, the row itself opens the machine's page.
    component MachineRow: SidebarRow {
        id: machineRow
        property string fold
        property int engines: 0
        property bool online: false
        leftPadding: 30
        rightPadding: 34
        Accessible.name: text + ", machine, " + (online ? "online" : "not answering") + ", " + (engines === 1 ? "1 engine" : engines + " engines")
        Item {
            visible: machineRow.engines > 0
            x: 8; width: 20; height: parent.height
            SidebarArrow { anchors.centerIn: parent; open: !window.shut(machineRow.fold); tint: window.room.soft }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: window.fold(machineRow.fold)
            }
        }
        // How many engines are behind a folded machine.
        Label {
            visible: machineRow.engines > 0 && window.shut(machineRow.fold)
            anchors.right: parent.right; anchors.rightMargin: 34; anchors.verticalCenter: parent.verticalCenter
            text: machineRow.engines; font.pixelSize: Look.px(10); color: window.room.muted
        }
        Rectangle {
            anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
            width: 8; height: 8; radius: 4
            color: machineRow.online ? Format.tones(palette.window).green : Format.tones(palette.window).grey
        }
        Keys.onRightPressed: if (engines > 0 && window.shut(fold)) window.fold(fold)
        Keys.onLeftPressed: if (engines > 0 && !window.shut(fold)) window.fold(fold)
    }

    // Gizmo's incident drills (App/Drills.swift): while one is played, the striped bar across the top, Gizmo's card
    // over the pages, and only the pages the drill has a recording for. `--drill queue` opens on one.
    readonly property var drillPages: ["room", "sessions"]
    DrillBar {
        id: drillBar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        backend: window.service
        z: 3
    }
    Connections {
        target: window.service
        function onDrillChanged() {
            if (backend.drill !== null && window.drillPages.indexOf(window.current) < 0) window.current = "room"
        }
        function onConnectedChanged() { if (backend.connected) window.askedDrill() }
    }
    onCurrentChanged: {
        if (backend.drill !== null && window.drillPages.indexOf(current) < 0) current = "room"
        showRow(current)
    }
    property bool drillAsked: false
    function askedDrill() {
        var index = Qt.application.arguments.indexOf("--drill")
        if (drillAsked || index < 0 || index + 1 >= Qt.application.arguments.length) return
        drillAsked = true
        backend.startDrill(Qt.application.arguments[index + 1])
    }

    // `--drill-check` (Linux/tests/drill-screens.sh): lists every figure the drill's pages offer to pin, then quits.
    Loader {
        active: Qt.application.arguments.indexOf("--drill-check") >= 0
        sourceComponent: DrillCheck {
            app: window; backend: window.service
            room: roomSlot.item
            sessions: function () { sessionsSlot.active = true; return sessionsSlot.item }
        }
    }

    RowLayout {
        anchors { left: parent.left; right: parent.right; top: drillBar.bottom; bottom: parent.bottom }
        spacing: 0

        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 215
            color: window.room.sidebar

            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: 10
                spacing: 0

                // The rows scroll when a small window can't hold them all; what is under them stays in view.
                Flickable {
                    id: sidebarRows
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    contentHeight: rowsColumn.implicitHeight + 8
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: sidebarRows.contentHeight > sidebarRows.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

                    ColumnLayout {
                        id: rowsColumn
                        width: sidebarRows.width
                        spacing: 0

                        // Until it is closed or all its steps are done, and while it is being looked at.
                        SidebarRow { Layout.fillWidth: true; page: "welcome"; glyph: "welcome"; text: "Welcome"; visible: window.welcome || window.current === "welcome" }
                        SidebarRow { Layout.fillWidth: true; page: "monitor"; glyph: "monitor"; text: "Monitor" }
                        SidebarRow {
                            id: insightsRow
                            Layout.fillWidth: true; page: "insights"; glyph: "insights"; text: "Insights"
                            rightPadding: 34
                            // How many findings are open, while any is.
                            Rectangle {
                                readonly property int count: (backend.insights.open || []).length
                                visible: count > 0
                                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                                radius: height / 2; height: 16; width: Math.max(16, badge.implicitWidth + 10)
                                color: Format.tones(palette.window).amber
                                Label { id: badge; anchors.centerIn: parent; text: parent.count; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; color: Format.tones(palette.window).onTone }
                            }
                        }
                        SidebarRow { Layout.fillWidth: true; page: "usage"; glyph: "usage"; text: "Usage" }
                        SidebarRow { Layout.fillWidth: true; page: "performance"; glyph: "performance"; text: "Performance" }
                        SidebarRow { Layout.fillWidth: true; page: "models"; glyph: "models"; text: "Models" }
                        SidebarRow { Layout.fillWidth: true; page: "sessions"; glyph: "sessions"; text: "Sessions" }
                        SidebarRow { Layout.fillWidth: true; page: "lab"; glyph: "lab"; text: "Tuning Lab" }
                        SidebarRow { Layout.fillWidth: true; page: "room"; glyph: "room"; text: "Machine Room" }
                        SidebarRow { Layout.fillWidth: true; page: "gizmo"; glyph: "gizmo"; text: "Gizmo" }

                        // Every machine, this computer first, then the ones added under Other Machines, each with
                        // whether it answers. A machine opens to show the engines saved on it: this computer's own,
                        // and for another machine the ones its Tokenmeter lists, which are only to look at.
                        SidebarHead { name: "machines"; text: "MACHINES" }
                        Repeater {
                            model: window.shut("machines") ? [] : backend.serverKeys.keys
                            ColumnLayout {
                                id: machine
                                readonly property string key: modelData
                                readonly property var row: backend.serverRow(key)
                                readonly property var saved: row.local ? backend.engines : window.enginesOn(row.address || key)
                                Layout.fillWidth: true
                                spacing: 0
                                MachineRow {
                                    Layout.fillWidth: true; page: "server:" + machine.key; fold: "machine:" + machine.key
                                    text: machine.row.local ? "This PC" : machine.row.name || machine.row.address
                                    engines: machine.saved.length; online: machine.row.online === true
                                    ToolTip.visible: hovered && (!machine.row.local || machine.row.name !== "")
                                    ToolTip.text: machine.row.local ? machine.row.name : machine.row.address + (machine.row.online ? "" : " · not answering")
                                }
                                Repeater {
                                    model: window.shut("machine:" + machine.key) ? [] : machine.saved
                                    SidebarRow {
                                        Layout.fillWidth: true; leftPadding: 36
                                        page: machine.row.local ? modelData.id : modelData.key
                                        text: machine.row.local ? modelData.name : modelData.engine.name
                                        Accessible.name: text + ", engine on " + (machine.row.local ? "this PC" : machine.row.name || machine.row.address)
                                    }
                                }
                            }
                        }
                        // A machine whose engines are known but which the list above doesn't hold (it was added a
                        // moment ago): its engines still have their rows.
                        Repeater {
                            model: window.shut("machines") || window.strayMachines === "" ? [] : window.strayMachines.split("\n")
                            ColumnLayout {
                                id: stray
                                readonly property string key: modelData
                                readonly property var saved: window.enginesOn(key)
                                Layout.fillWidth: true
                                spacing: 0
                                MachineRow {
                                    Layout.fillWidth: true; page: "server:" + stray.key; fold: "machine:" + stray.key
                                    text: stray.saved.length > 0 ? stray.saved[0].machineName : stray.key
                                    engines: stray.saved.length; online: stray.saved.length > 0 && stray.saved[0].online
                                }
                                Repeater {
                                    model: window.shut("machine:" + stray.key) ? [] : stray.saved
                                    SidebarRow { Layout.fillWidth: true; leftPadding: 36; page: modelData.key; text: modelData.engine.name }
                                }
                            }
                        }

                        // Last, like the Mac's App section: managing engines, the coding agents, then Settings.
                        SidebarHead { name: "app"; text: "APP" }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            visible: !window.shut("app")
                            SidebarRow {
                                Layout.fillWidth: true; page: "setup"; glyph: "setup"; text: "Setup"
                                rightPadding: 34
                                // Something on the Setup page could be better: an agent without a reporter, a line no proxy is on.
                                Rectangle {
                                    objectName: "setupDot"
                                    visible: window.setupImprove > 0
                                    anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
                                    width: 8; height: 8; radius: 4
                                    color: Format.tones(palette.window).amber
                                }
                            }
                            SidebarRow { Layout.fillWidth: true; page: "engines"; glyph: "engines"; text: "Engines" }
                            SidebarRow { Layout.fillWidth: true; page: "agents"; glyph: "agents"; text: "Agents" }
                            SidebarRow {
                                Layout.fillWidth: true; page: "mesh"; glyph: "mesh"; text: "Mesh"
                                rightPadding: 34
                                // How many machines are waiting to be let in.
                                Rectangle {
                                    readonly property int count: (backend.mesh.requests || []).length
                                    visible: count > 0
                                    anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                                    radius: height / 2; height: 16; width: Math.max(16, meshBadge.implicitWidth + 10)
                                    color: Format.tones(palette.window).amber
                                    Label { id: meshBadge; anchors.centerIn: parent; text: parent.count; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; color: Format.tones(palette.window).onTone }
                                }
                            }
                            SidebarRow { Layout.fillWidth: true; page: "settings"; glyph: "settings"; text: "Settings" }
                        }
                    }
                }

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
                            Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: Look.px(11); font.weight: Font.Medium
                            readonly property var up: parent.parent.up
                            text: !backend.connected ? "Service Not Running"
                                : up.length === 1 ? up[0].model + (up[0].machine ? " on " + up[0].machine : "")
                                : up.length === 0 ? "No Server Running" : up.length + " Servers Online"
                        }
                        Label {
                            font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
                            readonly property var up: parent.parent.up
                            text: up.length === 0 ? "Watching for servers"
                                : up.reduce(function (sum, s) { return sum + s.tps }, 0).toFixed(1) + " tok/s"
                        }
                    }
                }
                // The window's own version (AppVersion.js, read when it opened). When the service runs another one
                // (an update replaced it, or install.sh ran while this window was open), both show in amber, and
                // a click opens the window again as the installed version. Beside it, the search glass that opens
                // the command palette (Ctrl K).
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 14; Layout.rightMargin: 10; Layout.bottomMargin: 8; Layout.topMargin: -8
                    spacing: 6
                    Label {
                        id: versionLabel
                        Layout.alignment: Qt.AlignBottom
                        readonly property string service: backend.snapshot && backend.snapshot.version ? backend.snapshot.version : ""
                        readonly property bool differs: service !== "" && service !== AppVersion.version
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        font.pixelSize: Look.px(10)
                        color: differs ? Format.tones(palette.window).amber : window.room.muted
                        text: differs ? "Window " + AppVersion.version + "\nService " + service : "Tokenmeter " + AppVersion.version
                        ToolTip.visible: differs && versionArea.containsMouse
                        ToolTip.delay: 300
                        ToolTip.text: window.control && window.control.restartWindow
                            ? "This window is an earlier or other version than the service.\nClick to open it again as the installed version."
                            : "This window is an earlier or other version than the service.\nClose Tokenmeter and open it again to use the installed version."
                        MouseArea {
                            id: versionArea
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: versionLabel.differs
                            cursorShape: versionLabel.differs && window.control && window.control.restartWindow ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: if (window.control && window.control.restartWindow) window.control.restartWindow()
                        }
                    }
                    ToolButton {
                        id: searchGlass
                        Layout.alignment: Qt.AlignBottom
                        implicitHeight: 26
                        leftPadding: 8; rightPadding: 8
                        onClicked: commandPalette.open()
                        ToolTip.visible: hovered
                        ToolTip.delay: 400
                        ToolTip.text: "Search models, machines, pages, settings and actions (Ctrl K)"
                        Accessible.name: "Search"
                        contentItem: RowLayout {
                            spacing: 6
                            SidebarIcon { name: "search"; color: searchGlass.hovered ? window.room.ink : window.room.accent; Layout.preferredWidth: 14; Layout.preferredHeight: 14 }
                            Label { text: "Ctrl K"; font.pixelSize: Look.px(10); color: window.room.muted }
                        }
                        background: Rectangle {
                            radius: 6
                            color: searchGlass.hovered ? Qt.rgba(232 / 255, 237 / 255, 247 / 255, 0.08) : "transparent"
                            border.color: window.room.line
                        }
                    }
                }
            }
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: window.room.line }
        }

        Item {
            Layout.fillWidth: true; Layout.fillHeight: true

        // What Gizmo says by himself when a page opens: one line above the pages, which start under it.
        GizmoLine {
            id: gizmoLine
            dock: gizmoDock
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: implicitHeight
            z: 5
        }
        StackLayout {
            id: pagesStack
            anchors { left: parent.left; right: parent.right; top: gizmoLine.bottom; bottom: parent.bottom }
            // A saved engine's id shows that engine's Usage.
            readonly property var pages: ["monitor", "usage", "engines", "performance", "gizmo", "settings"]
            currentIndex: window.current === "models" ? 17 : window.current === "setup" ? 16 : window.current === "welcome" ? 15 : window.current === "mesh" ? 14 : window.current === "agents" ? 13 : window.current === "insights" ? 12 : window.digPage ? 9 : window.current === "sessions" ? 10 : window.current === "lab" ? 11 : window.current === "room" ? 8 : window.remote ? 6 : window.serverPage ? 7 : pages.indexOf(window.current) >= 0 ? pages.indexOf(window.current) : 1
            // Each page is built the first time it is opened (LazyPage), so the window opens with one page, not thirteen.
            LazyPage {
                id: monitorSlot
                sourceComponent: MonitorPage {
                    backend: window.service; active: monitorSlot.current && window.shown
                    onUsageRequested: window.current = "usage"; onInsightsRequested: window.current = "insights"
                    onTaskRequested: function (link) { if (window.service.machine !== "all" && window.service.machine !== "here") window.service.machine = "all"; sessionsSlot.active = true; sessionsSlot.item.ask(link); window.current = "sessions" }
                }
            }
            // All use, or a saved engine's, which also has a Telemetry tab: what Tokenmeter can see of it.
            LazyPage {
                id: usageSlot
                sourceComponent: Item {
                    id: usageTabs
                    property string tab: "usage"
                    readonly property bool telemetry: window.engine !== null && tab === "telemetry"
                    UsagePage { anchors.fill: parent; visible: !usageTabs.telemetry; backend: window.service; engine: window.engine; active: usageSlot.current && visible && window.shown }
                    TelemetryPage { anchors.fill: parent; visible: usageTabs.telemetry; backend: window.service; engine: window.engine }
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
            }
            LazyPage {
                id: enginesSlot
                sourceComponent: EnginesPage {
                    backend: window.service
                    onUsageRequested: function (engine) { window.current = engine.id }
                    onRemoteRequested: function (shared) { window.current = shared.key }
                }
            }
            LazyPage { id: performanceSlot; sourceComponent: PerformancePage { backend: window.service; active: performanceSlot.current && window.shown } }
            LazyPage { id: gizmoSlot; sourceComponent: GizmoPage { backend: window.service; active: gizmoSlot.current && window.shown } }
            LazyPage { id: settingsSlot; sourceComponent: SettingsPage { backend: window.service; windowVersion: AppVersion.version; active: settingsSlot.current && window.shown; onMeshRequested: window.current = "mesh"; onWelcomeShown: function (shown) { window.welcome = shown } } }
            LazyPage { sourceComponent: RemoteEnginePage { backend: window.service; shared: window.shared } }
            LazyPage {
                id: serverSlot
                sourceComponent: ServerPage {
                    backend: window.service; serverId: window.serverPage ? window.current.slice(7) : "here"; active: serverSlot.current && window.shown
                    onDigRequested: window.current = "dig:" + serverId
                    // The Lab is built if it wasn't yet, so it can take the finding.
                    onLabRequested: function (finding) { labSlot.active = true; labSlot.item.ask(finding); window.current = "lab" }
                    onWorkloadRequested: function (from, to) { labSlot.active = true; labSlot.item.askWorkload(from, to); window.current = "lab" }
                    // The task's machine must be in what Sessions shows.
                    onTaskRequested: function (link) {
                        if (window.service.machine !== "all" && window.service.machine !== serverId) window.service.machine = serverId === "here" ? "here" : "all"
                        sessionsSlot.active = true; sessionsSlot.item.ask(link); window.current = "sessions"
                    }
                }
            }
            LazyPage {
                id: roomSlot
                sourceComponent: RoomPage {
                    backend: window.service; active: roomSlot.current && window.shown
                    onPerformanceRequested: window.current = "performance"
                    onServerRequested: function (machine) { window.current = "server:" + machine }
                    onTaskRequested: function (link) { if (window.service.machine !== "all") window.service.machine = "all"; sessionsSlot.active = true; sessionsSlot.item.ask(link); window.current = "sessions" }
                    onWorkloadRequested: function (from, to) { labSlot.active = true; labSlot.item.askWorkload(from, to); window.current = "lab" }
                }
            }
            LazyPage {
                id: digSlot
                sourceComponent: DigPage {
                    backend: window.service; active: digSlot.current && window.shown
                    machineId: window.digPage ? window.current.slice(4) : "here"
                    machineName: machineId === "here" ? "This PC" : machineId
                    onBackRequested: window.current = "server:" + machineId
                }
            }
            LazyPage { id: sessionsSlot; sourceComponent: SessionsPage { backend: window.service; active: sessionsSlot.current && window.shown } }
            LazyPage { id: labSlot; sourceComponent: LabPage { backend: window.service; active: labSlot.current && window.shown } }
            LazyPage { sourceComponent: InsightsPage { backend: window.service; onDoctorRequested: window.current = "server:here"; onActionRequested: function (action) { window.perform(action) } } }
            LazyPage { id: agentsSlot; sourceComponent: AgentsPage { backend: window.service; active: agentsSlot.current && window.shown } }
            LazyPage {
                id: meshSlot
                sourceComponent: MeshPage {
                    backend: window.service; active: meshSlot.current && window.shown
                    onSettingsRequested: function (part) { window.perform("settings:" + part) }
                }
            }
            LazyPage {
                id: welcomeSlot
                sourceComponent: WelcomePage {
                    backend: window.service; active: welcomeSlot.current && window.shown
                    control: window.control
                    tourAsked: window.tourAsked
                    onActionRequested: function (action) { window.perform(action) }
                    onAnswerChanged: if (answer && backend.mock === "") window.welcome = answer.shown === true
                    onClosed: window.current = "monitor"
                }
            }
            LazyPage {
                id: setupSlot
                sourceComponent: SetupPage {
                    backend: window.service; active: setupSlot.current && window.shown; revision: window.setupRevision
                    onActionRequested: function (action) { window.perform(action) }
                    onTourRequested: window.perform("tour")
                }
            }
            LazyPage { id: modelsSlot; sourceComponent: ModelsPage { backend: window.service; active: modelsSlot.current && window.shown } }
        }

        DrillPanel {
            objectName: "drillPanel"
            backend: window.service
            // Bottom right, over the activity feed rather than the campus or the drawer.
            anchors { right: parent.right; bottom: parent.bottom; margins: 16; bottomMargin: 86 }
            z: 4
        }

        // Gizmo in the corner of the pages (not on the Machine Room or his own page): what is worth knowing here,
        // pointed at on the page. Settings › Gizmo › Gizmo on Pages says how often he speaks up.
        GizmoDock {
            id: gizmoDock
            backend: window.service
            page: window.current
            area: pagesStack
            windowShown: window.shown
            anchors { right: parent.right; bottom: parent.bottom; rightMargin: 18; bottomMargin: 10 }
            z: 5
        }

        // In place of the pages while the service isn't running: they would all be empty. Shown once the service
        // hasn't answered for a moment, so a restart doesn't flash it.
        ServiceStopped {
            anchors.fill: parent
            backend: window.service
            control: typeof serviceControl !== "undefined" ? serviceControl : null
            visible: backend.mock === "" && window.serviceDown
        }
        }
    }
}
