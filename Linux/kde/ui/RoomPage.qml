import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "CampusPainter.js" as Painter
import "InsidePainter.js" as Inside
import "Look"

// The Machine Room: an isometric campus. A plot is a machine, with a tower that is the machine itself; a
// building is one model on one engine. The service says where everything stands and which parts of a building
// may be drawn (`GET /room/campus`, which the Mac app builds the same way); CampusPainter.js paints it, this
// page lays the room out around it, and nothing is drawn while it isn't the page showing. A double-click on a
// building goes inside it (InsidePainter.js), and the Activity lens shows the same state as lanes.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    // The service's answer: the laid-out scene, and Gizmo's looks for the bubble. Null until they come.
    property var scene: null
    // The campus as the Work view and the Wire view draw it (what the network carried); `scene` is the one
    // showing.
    property var workScene: null
    property var wireScene: null
    property bool wire: false
    function showWire(on) {
        page.wire = on
        page.scene = on && page.wireScene !== null ? page.wireScene : page.workScene
        canvas.requestPaint()
        writing.requestPaint()
    }
    property var gizmo: null
    // Everything there is to say about each building and plot, and the activity feed, as the service built them.
    property var drawers: []
    property var entries: []
    // The building or plot whose drawer is open; "" for none.
    property string opened: ""
    readonly property var openedDrawer: {
        if (page.opened === "") return null
        for (var i = 0; i < page.drawers.length; i++) if (page.drawers[i].id === page.opened) return page.drawers[i]
        return null
    }
    // The inside of every building and the Activity lens's lanes, as the service built them.
    property var insides: []
    property var lanes: []
    // The Performance lens, as the service laid it out. Kept as it is while an answer says the same, so a
    // refresh doesn't rebuild what the pointer is resting on.
    property var measures: null
    property string lensesSeen: ""
    // Which lens is showing: "campus", "activity", "topology" or "performance".
    property string lens: "campus"
    // The full Performance page, asked for from the Performance lens.
    signal performanceRequested()
    // A machine's page, asked for by clicking an engine in the Topology lens: "here" or the machine's address.
    signal serverRequested(string machine)
    // A task on the Sessions page, asked for from a picked stretch: { session, start, end, number }.
    signal taskRequested(var link)
    // A picked stretch to send again in the Tuning Lab (seconds since 1970).
    signal workloadRequested(real from, real to)
    // A stretch picked on the replay scrubber (seconds since 1970) and the service's answer about it
    // (`GET /room/stretch`); 0 and null while none is picked.
    property real stretchFrom: 0
    property real stretchTo: 0
    property var stretch: null
    property bool stretchLoading: false
    function pickStretch(from, to) {
        page.stretchFrom = from; page.stretchTo = to
        page.stretch = null
        if (to <= from) { page.stretchLoading = false; return }
        page.stretchLoading = true
        backend.get("/room/stretch?from=" + Math.floor(from) + "&to=" + Math.ceil(to), function (answer) {
            if (page.stretchFrom !== from || page.stretchTo !== to) return
            page.stretch = answer
            page.stretchLoading = false
        })
    }
    // The building whose inside is showing; "" for the campus.
    property string inside: ""
    readonly property var room: {
        if (page.inside === "") return null
        for (var i = 0; i < page.insides.length; i++) if (page.insides[i].id === page.inside) return page.insides[i]
        return null
    }
    // The desk Gizmo was sent to inside a building; -1 while it makes its own rounds.
    property int pinned: -1
    // The service's clock when the campus last came, and this app's at that moment: the couriers' errands are
    // timed on the service's clock, so the page follows that one rather than its own.
    property real serviceClock: 0
    property real fetchedAt: 0
    function now() { return page.motion ? page.serviceClock + (Date.now() / 1000 - page.fetchedAt) : 0 }
    function enter(id) {
        for (var i = 0; i < page.insides.length; i++) {
            if (page.insides[i].id === id) { page.opened = ""; page.pinned = -1; page.inside = id; return }
        }
    }
    // Seconds since the page opened, for everything that moves.
    property real clock: 0
    // Gizmo's rounds on the campus. A click on Gizmo stops it for a moment while it gives the Doctor's finding:
    // `guideHeld` is when it stopped, `guideUntil` when it walks on, and `guideLag` how long it has stood
    // still before, so it carries on from where it was.
    property real guideHeld: 0
    property real guideUntil: 0
    property real guideLag: 0
    readonly property bool guideTelling: page.motion && page.clock < page.guideUntil
    readonly property real guideClock: !page.motion || page.replaying ? 0
        : page.clock < page.guideUntil ? page.guideHeld - page.guideLag
        : page.clock - page.guideLag - (page.guideUntil - page.guideHeld)
    readonly property var guidePlace: page.scene && page.scene.guide ? Painter.guidePlace(page.scene.guide, page.guideClock) : null
    // What Gizmo is saying on the campus: the Doctor's finding when it is asked or stands still, else what
    // it finds at the stop it has reached; "" while it walks. Over a replayed moment it doesn't make its rounds:
    // it stands by the tower and says which moment this is.
    readonly property string guideSays: {
        if (!page.scene) return ""
        var place = page.guidePlace
        if (!page.motion || page.replaying || page.guideTelling || !place || page.scene.guide.route.length < 2) return page.scene.mechanic
        return place.stop >= 0 ? page.scene.guide.route[place.stop].say : ""
    }
    function tell() {
        if (!page.guideTelling) {
            page.guideLag += page.guideUntil - page.guideHeld
            page.guideHeld = page.clock
        }
        page.guideUntil = page.clock + Painter.guideHold
    }
    // A small button on the stage, dark like the stage itself.
    component StageButton: Rectangle {
        id: button
        property string text
        property string tip
        property bool on: false
        signal clicked()
        width: Math.max(28, words.implicitWidth + 16); height: 28; radius: 8
        opacity: enabled ? 1 : 0.4
        color: on ? page.alpha(page.colors.blue, 0.22) : area.containsMouse ? Qt.rgba(32 / 255, 42 / 255, 62 / 255, 0.95)
                                                     : Qt.rgba(12 / 255, 17 / 255, 29 / 255, 0.9)
        border.color: activeFocus ? page.colors.blue : on ? page.alpha(page.colors.blue, 0.6) : page.alpha(page.colors.ink, 0.16)
        border.width: activeFocus ? 2 : 1
        activeFocusOnTab: true
        Keys.onSpacePressed: if (button.enabled) button.clicked()
        Keys.onReturnPressed: if (button.enabled) button.clicked()
        Accessible.role: Accessible.Button
        Accessible.onPressAction: if (button.enabled) button.clicked()
        Accessible.name: button.tip !== "" ? button.tip : button.text
        Label {
            id: words
            anchors.centerIn: parent
            text: button.text; color: page.alpha(page.colors.ink, 0.88); font.pixelSize: Look.px(13)
        }
        MouseArea {
            id: area
            anchors.fill: parent; hoverEnabled: true
            cursorShape: button.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (button.enabled) button.clicked()
        }
        ToolTip.visible: area.containsMouse && button.tip !== ""
        ToolTip.delay: 600
        ToolTip.text: button.tip
    }

    property bool motion: true
    // How closely the campus is looked at (CampusPainter.js `zoomed`): scale 1 is the whole campus fitted to the
    // stage, and while zoomed in, x and y move it about. It stays as it was left while the app is open.
    property var zoom: ({ scale: 1, x: 0, y: 0 })
    readonly property bool zoomedIn: zoom.scale > 1.0001
    function zoomBy(factor, px, py) {
        var w = canvas.width, h = canvas.height
        page.zoom = Painter.zoomAround(page.zoom, factor, px === undefined ? w / 2 : px, py === undefined ? h / 2 : py, w, h)
    }
    function panBy(dx, dy) { page.zoom = Painter.zoomPanned(page.zoom, dx, dy, canvas.width, canvas.height) }
    function fit() { page.zoom = { scale: 1, x: 0, y: 0 } }
    // The legend under the campus is folded behind the ? button until it is opened, and stays as it was left.
    // The campus in words (see the canvas): the summary line, the machines, then the buildings.
    readonly property string said: {
        if (!scene) return ""
        var lines = [(scene.totals || []).map(function (t) { return (t.figure !== "" ? t.figure + " " : "") + t.text }).join(", ")]
        var plots = scene.plots || [], buildings = scene.buildings || []
        for (var i = 0; i < plots.length; i++) {
            lines.push("Machine " + plots[i].name + (plots[i].sub ? ", " + plots[i].sub : "") + (plots[i].trouble ? ", " + plots[i].trouble : ""))
        }
        for (var j = 0; j < buildings.length; j++) {
            var b = buildings[j]
            lines.push((b.model || "A building") + (b.line ? ": " + b.line : "") + (b.trouble ? ", " + b.trouble : ""))
        }
        return lines.join(". ") + "."
    }
    readonly property bool legendShown: backend !== null && backend.isFolded("roomLegendShown")
    // What the labels and the machines' names keep off: Gizmo's bubble in the top left corner (it comes and goes,
    // so its corner is always kept) and the zoom buttons. In the stage's points, as [x0, y0, x1, y1].
    readonly property var keepClear: [[14, 12, 314, 80],
                                      [zoomBar.x - 4, zoomBar.y - 4, zoomBar.x + zoomBar.width + 4, zoomBar.y + zoomBar.height + 4]]
    readonly property bool moving: page.active && page.motion && page.scene !== null && page.lens === "campus"
                                   && (page.scene.moving || page.room !== null)
    // When a finished request left each building, on the page's clock: a parcel rides out along its stream.
    property var leaving: ({})
    property var heard: null

    // The replay: the scrubber's track as the service works it out, the moment being replayed (seconds since
    // 1970; 0 while the room is live), and what the service says about that moment.
    property var timeline: null
    property real replayAt: 0
    property var replay: null
    readonly property bool replaying: replayAt > 0
    // Goes to a recorded moment, or back to the live room with 0.
    function seek(at) {
        if (at === page.replayAt) return
        page.replayAt = at
        if (at === 0) page.replay = null
        // What had happened by then is history: it launches no parcels.
        page.heard = null
        page.leaving = ({})
        page.load()
    }

    // The owner's own layout: whether anything was arranged, and asking the service to make two connected
    // machines, or two buildings on one machine, trade places (see RoomLayout in App/RoomLayout.swift).
    property bool arranged: false
    function arrange(body) {
        if (page.replaying) body.at = Math.round(page.replayAt)
        backend.send("POST", "/room/layout", body, function (error) { if (error === "") page.load() })
    }

    function load() {
        var asked = page.replayAt
        backend.get(asked > 0 ? "/room/campus?at=" + Math.round(asked) : "/room/campus", function (answer) { page.take(answer, asked) })
    }
    // The campus as the service answered it for the moment `asked` (0 is now).
    function take(answer, asked) {
        // An answer about a moment the scrubber has since left.
        if (asked !== page.replayAt) return
        page.timeline = answer.timeline !== undefined ? answer.timeline : null
        page.replay = asked > 0 && answer.replay !== undefined ? answer.replay : null
        page.arranged = answer.arranged === true
        page.workScene = answer.scene
        page.wireScene = answer.wire !== undefined ? answer.wire : null
        page.scene = page.wire && page.wireScene !== null ? page.wireScene : answer.scene
        page.drawers = answer.drawers !== undefined ? answer.drawers : []
        page.entries = answer.entries !== undefined ? answer.entries : []
        page.insides = answer.insides !== undefined ? answer.insides : []
        page.lanes = answer.lanes !== undefined ? answer.lanes : []
        var lenses = JSON.stringify(answer.measures)
        if (lenses !== page.lensesSeen) {
            page.lensesSeen = lenses
            page.measures = answer.measures !== undefined ? answer.measures : null
        }
        page.serviceClock = answer.clock !== undefined ? answer.clock : Date.now() / 1000
        page.fetchedAt = Date.now() / 1000
        page.depart(page.entries)
        // A building that has gone leaves no drawer behind, and nobody stays inside it.
        if (page.opened !== "" && page.openedDrawer === null) page.opened = ""
        if (page.inside !== "" && page.room === null) page.inside = ""
    }
    // Live, the campus comes with the feed: in the one request that brings everything read again and again, when
    // the service has taken a new sample. (Before 0.9.4 the page asked by itself every two seconds.) A replayed
    // moment, a drill and a service from before the feed are asked for as they were.
    readonly property bool fed: active && !replaying && backend.feeding && !backend.drill
    function follow() {
        if (fed) backend.watch("campus", "/room/campus", function (answer) { page.take(answer, 0) })
        else backend.unwatch("campus")
    }
    onFedChanged: follow()
    Component.onDestruction: backend.unwatch("campus")

    // A parcel for each request the feed says has just finished. The lines already there when the page opens
    // are history, so they launch nothing.
    function depart(entries) {
        var first = page.heard === null, heard = first ? ({}) : page.heard, gone = page.leaving, i
        for (i = 0; i < entries.length; i++) {
            var entry = entries[i]
            if (heard[entry.id]) continue
            heard[entry.id] = true
            if (first || entry.kind !== "requestFinished" || entry.facility === "") continue
            var list = gone[entry.facility] !== undefined ? gone[entry.facility] : []
            for (var n = 0; n < Math.min(3, entry.count); n++) list.push(page.clock + n * 0.35)
            gone[entry.facility] = list
        }
        // A parcel that has left the plot is forgotten.
        for (var id in gone) gone[id] = gone[id].filter(function (at) { return page.clock - at < 12 })
        page.heard = heard
        page.leaving = gone
    }

    // A drill (Backend.drill) is its own recording: the room stands at the drill's moment, on its own scrubber.
    Connections {
        target: page.backend
        function onDrillChanged() {
            page.opened = ""
            page.inside = ""
            page.heard = null
            page.leaving = ({})
            page.timeline = null
            page.replay = null
            page.replayAt = page.backend.drill ? page.backend.drill.moment : 0
            if (page.active || page.backend.drill) page.load()
        }
    }
    onActiveChanged: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Component.onCompleted: {
        // Built while a drill is already being played: start at its moment.
        if (backend.drill) replayAt = backend.drill.moment
        if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
        follow()
    }
    // A replayed moment doesn't change, so it is asked for once; only the scrubber's track moves on with the day.
    Timer { interval: 2000; running: page.active && !page.replaying && !page.fed; repeat: true; onTriggered: page.load() }
    Timer {
        interval: 30000; running: page.active && page.replaying; repeat: true
        onTriggered: backend.get("/room/campus", function (answer) {
            if (page.replaying && answer.timeline !== undefined) page.timeline = answer.timeline
        })
    }
    // Twenty-five frames a second, unless a frame takes this machine longer to paint than that leaves room for:
    // then fewer, so painting never takes more than about half of one core. The clock moves on by the real gap,
    // so everything keeps its speed.
    property real paintCost: 0
    readonly property int frameGap: Math.max(40, Math.min(200, Math.ceil(paintCost * 2 / 20) * 20))
    // At rest: no work is in flight on the campus (the service says so, `busy`) and the pointer hasn't moved over
    // it for a few seconds. Only the fans, the flags and Gizmo's walk are left to move, and those are drawn four
    // times a second. A request arriving, or the pointer, brings the full pace back at once.
    property bool stirred: false
    function stir() { stirred = true; settle.restart() }
    Timer { id: settle; interval: 4000; onTriggered: page.stirred = false }
    readonly property bool resting: page.room === null && page.scene !== null && page.scene.busy === false && !page.stirred
                                    && !page.guideTelling
    Timer { interval: page.resting ? Math.max(250, page.frameGap) : page.frameGap; running: page.moving; repeat: true; onTriggered: page.clock += interval / 1000 }

    // The room is always dark, whatever the desktop theme, because the campus is lit from inside. The same
    // colours as the Mac's RoomPalette: state, never engine kind.
    readonly property var colors: Painter.C
    function tone(name) { return Painter.tone(name) }
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }
    function open(id) {
        for (var i = 0; i < page.drawers.length; i++) if (page.drawers[i].id === id) { page.opened = id; return }
    }

    contentWidth: width
    contentHeight: column.height + 40 + replayFlag.height + replayDock.height
    clip: true
    // Above the docked replay bars, so it stops where they start.
    ScrollBar.vertical: ScrollBar { z: 3; topPadding: replayFlag.height; bottomPadding: replayDock.height }
    readonly property real columnWidth: Math.min(1500, width - 32)
    // The feed stands beside the campus when there is room, and under it when there isn't. The Topology lens takes
    // the whole width, so its four columns stay readable, and the feed goes under it.
    readonly property bool wide: columnWidth >= 900 && lens !== "topology"
    // Beside the campus the activity list is a narrow rail of dots, one per thing that happened, so the drawing has
    // the width; the arrow at its top opens the list and folds it again. It starts as the rail unless the window is
    // wide enough for both (1,250 points of page), and what was chosen since is kept.
    readonly property bool activityRail: wide && backend !== null
        && (backend.isFolded("roomActivityRail") || (!backend.isFolded("roomActivityOpen") && columnWidth < 1250))
    function setActivityRail(rail) {
        if (backend.isFolded("roomActivityRail") !== rail) backend.toggleFold("roomActivityRail")
        if (backend.isFolded("roomActivityOpen") === rail) backend.toggleFold("roomActivityOpen")
    }

    Rectangle { parent: page; anchors.fill: parent; color: page.colors.background; z: -1 }

    // While a moment is replayed, an orange bar pinned across the top of the window says at a glance that what
    // is shown isn't live, on every lens and inside a building alike. Like the scrubber, it never moves.
    Rectangle {
        id: replayFlag
        parent: page
        z: 2
        // A drill has its own bar across the window (DrillBar.qml).
        visible: page.replaying && page.backend.drill === null
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: visible ? 64 : 0
        color: page.colors.background
        Rectangle {
            x: (page.width - width) / 2; y: 12
            width: page.columnWidth; height: 40; radius: 10
            color: page.colors.amber
            RowLayout {
                anchors { fill: parent; leftMargin: 14; rightMargin: 6 }
                spacing: 10
                Rectangle { width: 9; height: 9; radius: 4.5; color: Format.darkTones.onTone }
                Label {
                    text: "REPLAY"; color: Format.darkTones.onTone
                    font.pixelSize: Look.px(13); font.weight: Font.Black; font.letterSpacing: 1.2
                }
                Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: page.replay && page.replay.recorded === false
                        ? "Not live. There is no recording of " + replayBar.clock(page.replayAt) + "."
                        : "Not live. This is the room as it was at " + replayBar.clock(page.replayAt) + "."
                    color: Format.darkTones.onTone; font.pixelSize: Look.px(13); font.weight: Font.DemiBold
                }
                Rectangle {
                    implicitWidth: flagLive.implicitWidth + 24; implicitHeight: 28; radius: 8
                    color: flagLiveArea.containsMouse ? page.alpha(Format.darkTones.onTone, 0.85) : Format.darkTones.onTone
                    Label {
                        id: flagLive; anchors.centerIn: parent; text: "Back to live"
                        color: page.colors.amber; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
                    }
                    MouseArea {
                        id: flagLiveArea; anchors.fill: parent; hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor; onClicked: page.seek(0)
                    }
                }
            }
        }
    }

    // The replay: the last day, and the room as it was at any moment of it. It is docked to the bottom of the
    // window rather than laid out with the page, so it never moves while its handle is dragged, however much a
    // replayed moment changes the height of what is above it.
    Rectangle {
        id: replayDock
        parent: page
        z: 2
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: replayBar.height + 24 + (stretchBox.visible ? stretchBox.height + 10 : 0)
        color: page.colors.background
        Rectangle { width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.06) }
        // The stretch picked on the bar, above it, scrolling on its own past two fifths of the page.
        Flickable {
            id: stretchBox
            visible: page.stretchTo > page.stretchFrom
            x: (page.width - width) / 2; y: 12
            width: page.columnWidth
            height: Math.min(stretchCard.implicitHeight, Math.max(160, page.height * 0.4))
            contentHeight: stretchCard.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            StretchCard {
                id: stretchCard
                width: stretchBox.width
                stretch: page.stretch
                loading: page.stretchLoading
                onClosed: { replayBar.pickFrom = 0; replayBar.pickTo = 0; page.pickStretch(0, 0) }
                onTaskRequested: function (link) { page.taskRequested(link) }
                onWorkloadRequested: page.workloadRequested(page.stretchFrom, page.stretchTo)
            }
        }
        RoomReplayBar {
            id: replayBar
            x: (page.width - width) / 2; y: 12 + (stretchBox.visible ? stretchBox.height + 10 : 0)
            width: page.columnWidth
            timeline: page.timeline
            at: page.replayAt
            note: page.replay && page.replay.note !== undefined ? page.replay.note : ""
            drill: page.backend.drill !== null
            onMoved: function (at) { page.seek(at) }
            onPicked: function (from, to) { page.pickStretch(from, to) }
        }
    }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 20 + replayFlag.height
        width: page.columnWidth
        spacing: 14

        // The lenses and switches, in a row of their own, so what is running keeps to one line under it.
        RowLayout {
            id: totalsRow
            Layout.fillWidth: true
            spacing: 12
            // Work or Wire: the same campus, telling the work or what the network carried.
            Rectangle {
                visible: page.lens === "campus" && page.inside === "" && page.wireScene !== null
                implicitWidth: sides.width + 8; implicitHeight: 34; radius: 10
                color: page.colors.surface
                Row {
                    id: sides
                    objectName: "workWireSwitch"
                    x: 4; y: 4; spacing: 2
                    Repeater {
                        model: [{ wire: false, name: "Work", tip: "Requests, prompt reading, writing and tool waits" },
                                { wire: true, name: "Wire", tip: "What the network carried: cards, round trips and MCP calls by size" }]
                        Rectangle {
                            objectName: modelData.wire ? "wireButton" : "workButton"
                            width: sideLabel.implicitWidth + 24; height: 26; radius: 7
                            color: page.wire === modelData.wire ? page.alpha(page.colors.ink, 0.12) : "transparent"
                            border.width: activeFocus ? 2 : 0; border.color: page.colors.blue
                            activeFocusOnTab: true
                            Keys.onSpacePressed: page.showWire(modelData.wire)
                            Keys.onReturnPressed: page.showWire(modelData.wire)
                            Accessible.role: Accessible.Button
                            Accessible.onPressAction: page.showWire(modelData.wire)
                            Accessible.name: modelData.name + ": " + modelData.tip + (page.wire === modelData.wire ? ", chosen" : "")
                            Label {
                                id: sideLabel
                                anchors.centerIn: parent
                                text: modelData.name; font.pixelSize: Look.px(12)
                                color: page.wire === modelData.wire ? page.colors.ink : page.colors.muted
                            }
                            MouseArea {
                                id: sideArea
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor; hoverEnabled: true
                                onClicked: page.showWire(modelData.wire)
                            }
                            ToolTip.visible: sideArea.containsMouse
                            ToolTip.text: modelData.tip
                        }
                    }
                }
            }
            // The lenses: the same campus, looked at another way.
            Rectangle {
                implicitWidth: tabs.width + 8; implicitHeight: 34; radius: 10
                color: page.colors.surface
                Row {
                    id: tabs
                    x: 4; y: 4; spacing: 2
                    Repeater {
                        model: [{ id: "campus", name: "Campus" }, { id: "activity", name: "Activity" },
                                { id: "topology", name: "Topology" }, { id: "performance", name: "Performance" }]
                        Rectangle {
                            width: tabLabel.implicitWidth + 24; height: 26; radius: 7
                            color: page.lens === modelData.id ? page.alpha(page.colors.ink, 0.12) : "transparent"
                            border.width: activeFocus ? 2 : 0; border.color: page.colors.blue
                            activeFocusOnTab: true
                            Keys.onSpacePressed: { page.lens = modelData.id; canvas.requestPaint() }
                            Keys.onReturnPressed: { page.lens = modelData.id; canvas.requestPaint() }
                            Accessible.role: Accessible.Button
                            Accessible.onPressAction: { page.lens = modelData.id; canvas.requestPaint() }
                            Accessible.name: modelData.name + " lens" + (page.lens === modelData.id ? ", chosen" : "")
                            Label {
                                id: tabLabel
                                anchors.centerIn: parent
                                text: modelData.name; font.pixelSize: Look.px(12)
                                color: page.lens === modelData.id ? page.colors.ink : page.colors.muted
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: { page.lens = modelData.id; canvas.requestPaint() }
                            }
                        }
                    }
                }
            }
            Item { Layout.fillWidth: true }
            // Stop everything moving.
            Rectangle {
                implicitWidth: motionLabel.implicitWidth + 24; implicitHeight: 30; radius: 9
                color: "transparent"; border.color: activeFocus ? page.colors.blue : page.alpha(page.colors.ink, 0.16)
                border.width: activeFocus ? 2 : 1
                activeFocusOnTab: true
                Keys.onSpacePressed: { page.motion = !page.motion; canvas.requestPaint() }
                Keys.onReturnPressed: { page.motion = !page.motion; canvas.requestPaint() }
                Accessible.role: Accessible.Button
                Accessible.onPressAction: { page.motion = !page.motion; canvas.requestPaint() }
                Accessible.name: page.motion ? "Motion is on. Stop everything moving" : "Motion is off. Let the campus move"
                Label {
                    id: motionLabel
                    anchors.centerIn: parent
                    text: page.motion ? "Motion: on" : "Motion: off"
                    color: page.alpha(page.colors.ink, page.motion ? 0.85 : 0.55); font.pixelSize: Look.px(12)
                }
                MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: { page.motion = !page.motion; canvas.requestPaint() }
                }
            }
            // A picture of what the lens shows: the campus (now, or at the replayed moment), the topology, or the
            // performance panels; never during a drill.
            ShareButton {
                implicitHeight: 30
                visible: page.backend && page.backend.drill === null && page.scene !== null
                onClicked: page.backend.share(page.lens === "topology" ? "topology" : page.lens === "performance" ? "performance" : "room",
                                              page.replaying && page.lens !== "topology" ? { at: String(Math.round(page.replayAt)) } : {})
            }
        }

        // What is running, in one line. When the window is too narrow for all of it, the end fades out and the whole
        // line is said on hover.
        Item {
            id: summary
            Layout.fillWidth: true
            implicitHeight: summaryRow.height
            clip: true
            readonly property bool cut: summaryRow.width > width
            readonly property string said: page.scene ? page.scene.totals.map(function (t) { return (t.figure !== "" ? t.figure + " " : "") + t.text }).join(", ") : ""
            Accessible.role: Accessible.StaticText
            Accessible.name: summary.said
            Row {
                id: summaryRow
                spacing: 20
                Repeater {
                    model: page.scene ? page.scene.totals : []
                    Row {
                        spacing: 6
                        Rectangle {
                            visible: modelData.tone !== ""
                            width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter
                            color: page.tone(modelData.tone)
                        }
                        Label {
                            visible: modelData.figure !== ""
                            text: modelData.figure; color: page.colors.ink; font.pixelSize: Look.px(13); font.weight: Font.Bold
                        }
                        Label { text: modelData.text; color: page.colors.muted; font.pixelSize: Look.px(13) }
                    }
                }
                Label {
                    visible: page.scene === null
                    text: backend.connected ? "Opening the doors…" : "The Tokenmeter service isn't running, so there is nothing to show."
                    color: page.colors.muted; font.pixelSize: Look.px(13)
                }
            }
            Rectangle {
                visible: summary.cut
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                width: 48
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: page.alpha(page.colors.background, 0) }
                    GradientStop { position: 1; color: page.colors.background }
                }
            }
            HoverHandler { id: summaryHover }
            ToolTip.visible: summary.cut && summaryHover.hovered
            ToolTip.delay: 300
            ToolTip.text: summary.said
        }

        GridLayout {
            Layout.fillWidth: true
            columns: page.wide ? 2 : 1
            columnSpacing: 12; rowSpacing: 12

        // The campus itself.
        Rectangle {
            id: stage
            visible: page.lens === "campus"
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            implicitHeight: canvas.height + legendBar.height
            radius: 14
            color: page.colors.background
            border.color: page.alpha(page.colors.ink, 0.08)
            clip: true
            // After a click on the campus: + and − zoom, 0 fits the whole campus, and the arrows look around.
            Keys.onPressed: function (event) {
                if (page.room || !page.scene) return
                var w = canvas.width, h = canvas.height
                if (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal) page.zoomBy(Painter.zoomStep)
                else if (event.key === Qt.Key_Minus || event.key === Qt.Key_Underscore) page.zoomBy(1 / Painter.zoomStep)
                else if (event.key === Qt.Key_0) page.fit()
                else if (!page.zoomedIn) return
                else if (event.key === Qt.Key_Left) page.panBy(w * Painter.zoomNudge, 0)
                else if (event.key === Qt.Key_Right) page.panBy(-w * Painter.zoomNudge, 0)
                else if (event.key === Qt.Key_Up) page.panBy(0, h * Painter.zoomNudge)
                else if (event.key === Qt.Key_Down) page.panBy(0, -h * Painter.zoomNudge)
                else return
                event.accepted = true
            }

            Canvas {
                id: canvas
                anchors { left: parent.left; right: parent.right; top: parent.top }
                // The drawing in words, for a screen reader: what is running, then each machine and each building
                // with the line its label carries.
                Accessible.role: Accessible.Graphic
                Accessible.name: page.room ? "Inside " + (page.room.model || "a building") : "The Machine Room campus"
                Accessible.description: page.said
                // As tall as the campus needs, and, beside the feed, as tall as the window allows, so a large
                // window gives the campus and the drawer its whole height rather than leaving it empty below.
                readonly property real fitted: page.scene && width > 0 ? Math.min(720, Painter.stageHeight(page.scene, width, 24)) : 320
                readonly property real spare: page.wide ? page.height - 40 - replayFlag.height - totalsRow.height - summary.height - replayDock.height
                                                         - 2 * column.spacing - legendBar.height : 0
                height: Math.max(fitted, spare)
                readonly property real tick: page.moving ? page.clock : 0
                onTickChanged: if (page.active) requestPaint()
                onWidthChanged: { page.zoom = Painter.zoomClamped(page.zoom, width, height); requestPaint() }
                onHeightChanged: { page.zoom = Painter.zoomClamped(page.zoom, width, height); requestPaint() }
                onViewChanged: requestPaint()
                Connections {
                    target: page
                    function onSceneChanged() { canvas.requestPaint() }
                    function onOpenedChanged() { canvas.requestPaint() }
                    function onInsideChanged() { pointer.overHit = null; canvas.requestPaint() }
                    function onInsidesChanged() { if (page.room) canvas.requestPaint() }
                    function onPinnedChanged() { canvas.requestPaint() }
                    function onMotionChanged() { canvas.requestPaint() }
                }
                // What can be hovered inside a building, as the painter last drew it, and the view it drew it in.
                property var hits: []
                readonly property var roomView: Inside.projection(width, height, 12)
                // Tiles of the campus to points in the view: the same arithmetic as CampusProjection on the Mac,
                // looked at through the zoom.
                readonly property var fittedView: page.scene ? Painter.projection(page.scene, width, height, 24) : null
                readonly property var view: Painter.zoomed(fittedView, page.zoom)

                onPaint: {
                    var began = Date.now()
                    draw()
                    page.paintCost = page.paintCost * 0.8 + (Date.now() - began) * 0.2
                }
                function draw() {
                    var c = getContext("2d")
                    c.reset()
                    // The stage is lit from above and behind, as in the rendering.
                    var light = c.createRadialGradient(width * 0.6, height * 0.2, 0, width * 0.6, height * 0.2, width * 0.7)
                    light.addColorStop(0, "#182139"); light.addColorStop(1, "#101522")
                    c.beginPath(); c.roundedRect(1, 1, width - 2, height + (page.room ? -2 : 20), 13, 13)
                    c.fillStyle = light; c.fill()
                    if (page.room) {
                        hits = Inside.paint(c, page.room, roomView, page.motion ? page.clock : 0, page.now(), page.pinned)
                        return
                    }
                    if (!page.scene || !view) return
                    var guide = page.guidePlace
                    // While something is dragged, the outlines are for it and for what it would trade places with.
                    var hovered = pointer.dragging ? (pointer.dropOn && pointer.grabbed.building ? pointer.dropOn.id : "")
                        : pointer.overBuilding ? pointer.overBuilding.id : ""
                    var marked = !pointer.dragging ? page.opened
                        : pointer.grabbed.building || !pointer.dropOn ? pointer.grabbed.id : pointer.dropOn.id
                    Painter.paint(c, page.scene, view, page.clock, hovered, marked, page.leaving,
                                  guide ? { x: guide.x, y: guide.y, walking: guide.walking, facing: guide.facing,
                                            speaking: page.guideSays !== "" } : undefined, "scene")
                }
            }

            // The campus's names and labels, over everything that moves. They are painted when the scene changes
            // (every two seconds at most) and not with every frame: placing them was half of a frame's work.
            Canvas {
                id: writing
                anchors.fill: canvas
                visible: !page.room
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Connections {
                    target: page
                    function onSceneChanged() { writing.requestPaint() }
                    function onInsideChanged() { writing.requestPaint() }
                    function onKeepClearChanged() { writing.requestPaint() }
                }
                Connections {
                    target: canvas
                    function onViewChanged() { writing.requestPaint() }
                }
                onPaint: {
                    var c = getContext("2d")
                    c.reset()
                    if (page.room || !page.scene || !canvas.view) return
                    Painter.paint(c, page.scene, canvas.view, 0, "", "", {}, undefined, "writing", page.keepClear)
                }
            }

            // What Gizmo says: on the campus what it finds at the stop it has reached (nothing while it walks)
            // or the Doctor's finding when it is asked, inside a building the desk it is standing at.
            Rectangle {
                visible: page.room !== null || page.guideSays !== ""
                x: 14; y: page.room ? canvas.height - height - 14 : 12
                width: Math.min(page.room ? 330 : 300, stage.width - 28)
                height: said.height + 18
                radius: 12
                color: Qt.rgba(12 / 255, 17 / 255, 29 / 255, 0.9)
                border.color: page.alpha(page.colors.ink, 0.1)
                GizmoAvatar {
                    id: avatar
                    x: 9; y: 9; width: 34; height: 34
                    stage: page.gizmo ? page.gizmo.stage : 0
                    mood: page.gizmo ? page.gizmo.mood : "content"
                    accessories: page.gizmo ? page.gizmo.wearing : []
                    animated: page.active && page.motion
                }
                Column {
                    id: said
                    anchors { left: avatar.right; leftMargin: 9; right: parent.right; rightMargin: 11; top: parent.top; topMargin: 9 }
                    spacing: 2
                    Label { text: "GIZMO"; color: page.colors.green; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.8 }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; color: page.colors.ink; font.pixelSize: Look.px(13)
                        text: {
                            if (!page.room) return page.guideSays
                            if (!page.room.visible || page.room.stations.length === 0) return page.room.say
                            return page.room.stations[Inside.focus(page.room, page.motion ? page.clock : 0, page.pinned)].say
                        }
                    }
                }
            }

            // Inside a building: what the room shows, top right.
            Rectangle {
                visible: page.room !== null
                anchors { right: parent.right; top: parent.top; rightMargin: 14; topMargin: 12 }
                width: Math.min(330, stage.width * 0.4)
                height: roomNote.implicitHeight + 18
                radius: 12
                color: Qt.rgba(12 / 255, 17 / 255, 29 / 255, 0.9)
                border.color: page.alpha(page.colors.ink, 0.1)
                Label {
                    id: roomNote
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 9; leftMargin: 11; rightMargin: 11 }
                    wrapMode: Text.Wrap; color: page.colors.muted; font.pixelSize: Look.px(12)
                    text: page.room ? page.room.note : ""
                }
            }

            // Nothing to show yet.
            Label {
                anchors.centerIn: canvas
                width: Math.min(420, canvas.width - 60)
                visible: page.scene !== null && page.scene.buildings.length === 0
                wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
                color: page.colors.muted; font.pixelSize: Look.px(13)
                text: !page.replaying ? "No engine is running yet. Add one under Engines and a building goes up for it."
                    : page.replay && page.replay.recorded === false ? "There is no recording of this moment."
                    : "Nothing was running at this moment."
            }

            // The hover card. It follows the pointer, so nothing on it may react to the pointer: a tooltip of
            // its own took the pointer away from the campus, which hid the card, which brought the pointer back,
            // and the card flickered. So it stands under the pointer's area, where nothing reaches it, and beside
            // the pointer, never beneath it. Where a figure came from is in the drawer a click opens.
            Rectangle {
                id: card
                readonly property var over: pointer.onGuide ? pointer.guideCard
                    : page.room ? pointer.overHit : pointer.overBuilding ? pointer.overBuilding
                    : pointer.overTiles ? pointer.overTiles : pointer.overPlot
                visible: over !== null && over !== undefined && page.opened === "" && !pointer.dragging && !pointer.panning
                width: 290
                height: cardColumn.implicitHeight + 24
                radius: 12
                color: page.alpha(page.colors.surface, 0.97)
                border.color: page.alpha(page.colors.ink, 0.12)
                Column {
                    id: cardColumn
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    spacing: 5
                    Label {
                        width: parent.width; elide: Text.ElideMiddle
                        text: card.over ? (card.over.model !== undefined ? card.over.model : card.over.name) : ""
                        color: page.colors.ink; font.pixelSize: Look.px(13); font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.over ? (card.over.model !== undefined ? card.over.engine + " · " + card.over.caption : card.over.detail) : ""
                        color: page.alpha(page.colors.ink, 0.7); font.pixelSize: Look.px(11)
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.over && card.over.trouble !== undefined ? card.over.trouble : ""
                        color: page.colors.amber; font.pixelSize: Look.px(11); font.weight: Font.Medium
                    }
                    Rectangle {
                        width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.15)
                        visible: card.over !== null && card.over !== undefined
                                 && ((card.over.meters !== undefined && card.over.meters.length > 0)
                                     || (card.over.rows !== undefined && card.over.rows.length > 0))
                    }
                    // Inside a building: a figure, then what it is.
                    Repeater {
                        model: card.over && card.over.rows ? card.over.rows : []
                        Row {
                            width: cardColumn.width
                            spacing: 10
                            Label {
                                width: 62; horizontalAlignment: Text.AlignRight
                                text: modelData[0]; color: page.colors.ink; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width - 72; wrapMode: Text.Wrap
                                text: modelData[1]; color: page.alpha(page.colors.ink, 0.65); font.pixelSize: Look.px(11)
                            }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap
                        visible: card.over !== null && card.over !== undefined && card.over.foot !== undefined && card.over.foot !== ""
                        text: visible ? card.over.foot : ""
                        color: page.alpha(page.colors.ink, 0.55); font.pixelSize: Look.px(11)
                    }
                    Repeater {
                        model: card.over && card.over.meters ? card.over.meters : []
                        RowLayout {
                            width: cardColumn.width
                            spacing: 8
                            Label {
                                text: modelData.name; color: page.alpha(page.colors.ink, 0.6); font.pixelSize: Look.px(11)
                                Layout.preferredWidth: 110
                            }
                            Label {
                                text: modelData.text; font.pixelSize: Look.px(11); font.weight: Font.Medium
                                color: modelData.known ? page.tone(modelData.tone) : page.colors.grey
                            }
                            Item { Layout.fillWidth: true }
                        }
                    }
                }
            }

            // Hover: what the pointer is over, and the figures behind it.
            MouseArea {
                id: pointer
                anchors.fill: canvas
                hoverEnabled: true
                // The pointer moving over the campus wakes it from its resting pace.
                onMouseXChanged: page.stir()
                onMouseYChanged: page.stir()
                property var overBuilding: null
                property var overPlot: null
                // A prefill helper's lime tiles, as a card: the courier itself is in `tiles`.
                property var overTiles: null
                // Inside a building: the desk, courier or equipment under the pointer, as a card to show.
                property var overHit: null
                // On the campus: whether Gizmo is under the pointer at this moment. It walks, so this follows
                // the clock as well as the pointer, and its card goes when it has walked on.
                readonly property bool onGuide: !page.room && containsMouse && canvas.view !== null
                                                && Painter.guideHolds(canvas.view, page.guidePlace, mouseX, mouseY)
                readonly property var guideCard: ({ name: "Gizmo", detail: "Click for the Doctor's latest finding.", rows: [], foot: "" })
                // The owner's own layout: what was picked up ({ id, name, building, plot }), whether it has been
                // moved far enough to be a drag and not a click, and what it is over that it could trade places with.
                property var grabbed: null
                // The page scrolls when it is dragged; something picked up is dragged across the campus instead, and
                // so is the campus itself while it is zoomed in (`panFrom` is the zoom when the ground was pressed).
                preventStealing: grabbed !== null || panFrom !== null
                property var panFrom: null
                property bool panning: false
                property bool dragging: false
                property var dropOn: null
                property real pressedX: 0
                property real pressedY: 0
                // A drag ends in a release, which is also a click: that click opens nothing.
                property bool dropped: false
                // What could be picked up at a point: a building with another on its machine to trade places
                // with, or a connected machine with another connected machine. This machine stays in front.
                function liftable(x, y) {
                    var i, found = Painter.buildingAt(page.scene, canvas.view, x, y)
                    if (found) {
                        // A prefill helper stands where its machine has room; it isn't one of the owner's to move.
                        if (found.id.indexOf("helper|") === 0 || found.id.indexOf("tools|") === 0) return null
                        for (i = 0; i < page.scene.buildings.length; i++) {
                            var other = page.scene.buildings[i]
                            if (other.plot === found.plot && other.id !== found.id && other.id.indexOf("helper|") !== 0 && other.id.indexOf("tools|") !== 0)
                                return { id: found.id, name: found.model, building: true, plot: found.plot }
                        }
                        return null
                    }
                    var ground = Painter.plotAt(page.scene, canvas.view, x, y)
                    if (!ground || !ground.remote) return null
                    for (i = 0; i < page.scene.plots.length; i++) {
                        if (page.scene.plots[i].remote && page.scene.plots[i].id !== ground.id)
                            return { id: ground.id, name: ground.name, building: false, plot: ground.id }
                    }
                    return null
                }
                // What the thing picked up would trade places with at a point, if anything.
                function target(x, y) {
                    var found = Painter.buildingAt(page.scene, canvas.view, x, y)
                    if (grabbed.building) return found && found.plot === grabbed.plot && found.id !== grabbed.id
                                                 && found.id.indexOf("helper|") !== 0 && found.id.indexOf("tools|") !== 0 ? found : null
                    var ground = null
                    if (found) {
                        for (var i = 0; i < page.scene.plots.length; i++) if (page.scene.plots[i].id === found.plot) ground = page.scene.plots[i]
                    } else {
                        ground = Painter.plotAt(page.scene, canvas.view, x, y)
                    }
                    return ground && ground.remote && ground.id !== grabbed.id ? ground : null
                }
                function letGo() { grabbed = null; dragging = false; dropOn = null; panFrom = null; panning = false; canvas.requestPaint() }
                onPressed: function (mouse) {
                    dropped = false
                    stage.forceActiveFocus()
                    if (page.room || !page.scene || !canvas.view || onGuide) return
                    grabbed = liftable(mouse.x, mouse.y)
                    panFrom = !grabbed && page.zoomedIn ? page.zoom : null
                    pressedX = mouse.x; pressedY = mouse.y
                }
                onReleased: {
                    if (panning) dropped = true
                    if (dragging) {
                        dropped = true
                        if (dropOn) page.arrange({ move: grabbed.id, onto: dropOn.id })
                    }
                    letGo()
                }
                onCanceled: letGo()
                cursorShape: dragging || panning ? Qt.ClosedHandCursor
                    : onGuide || overBuilding || overTiles || overPlot || (overHit && overHit.desk >= 0) ? Qt.PointingHandCursor
                    : page.zoomedIn && !page.room ? Qt.OpenHandCursor : Qt.ArrowCursor
                // Ctrl and the wheel zoom about the pointer. While zoomed in the wheel (or two fingers on a touchpad)
                // moves about the campus; otherwise it scrolls the page as anywhere else.
                onWheel: function (wheel) {
                    if (page.room || !page.scene) { wheel.accepted = false; return }
                    if (wheel.modifiers & Qt.ControlModifier) {
                        if (wheel.angleDelta.y !== 0) page.zoomBy(Math.pow(1.0015, wheel.angleDelta.y), wheel.x, wheel.y)
                        return
                    }
                    if (!page.zoomedIn) { wheel.accepted = false; return }
                    var dx = wheel.pixelDelta.x !== 0 || wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.x : wheel.angleDelta.x / 2
                    var dy = wheel.pixelDelta.x !== 0 || wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.y : wheel.angleDelta.y / 2
                    if ((wheel.modifiers & Qt.ShiftModifier) && dx === 0) { dx = dy; dy = 0 }
                    page.panBy(dx, dy)
                }
                function place(mouse) {
                    // The card stands beside the pointer, never under it: on the left when there is no room on
                    // the right. A card under the pointer would cover what is being pointed at.
                    var right = mouse.x + 16, left = mouse.x - 16 - card.width
                    card.x = right + card.width + 8 <= stage.width || left < 8 ? Math.max(8, right) : left
                    card.y = Math.min(Math.max(8, mouse.y - 40), Math.max(8, canvas.height - card.height - 8))
                }
                onPositionChanged: function (mouse) {
                    if (page.room) {
                        var hit = Inside.hitAt(canvas.hits, mouse.x, mouse.y), about = null
                        if (hit) {
                            for (var i = 0; i < page.room.tips.length; i++) if (page.room.tips[i].id === hit.tip) about = page.room.tips[i]
                            if (about) {
                                about = { name: hit.title !== "" ? hit.title : about.title, detail: hit.sub !== "" ? hit.sub : about.sub,
                                          rows: about.rows, foot: about.foot,
                                          desk: hit.id.indexOf("slot") === 0 && page.room.visible ? parseInt(hit.id.substr(4)) : -1 }
                            }
                        }
                        overHit = about
                        overBuilding = null; overPlot = null; overTiles = null
                        place(mouse)
                        return
                    }
                    if (!page.scene || !canvas.view) return
                    overHit = null
                    if (panFrom && pressed) {
                        if (!panning && Math.abs(mouse.x - pressedX) + Math.abs(mouse.y - pressedY) > 4) {
                            panning = true
                            overBuilding = null; overPlot = null; overTiles = null
                        }
                        if (panning) {
                            page.zoom = Painter.zoomPanned(panFrom, mouse.x - pressedX, mouse.y - pressedY, canvas.width, canvas.height)
                            return
                        }
                    }
                    if (grabbed && pressed && !dragging && Math.abs(mouse.x - pressedX) + Math.abs(mouse.y - pressedY) > 8) {
                        dragging = true
                        overBuilding = null; overPlot = null; overTiles = null
                    }
                    if (dragging) {
                        var onto = target(mouse.x, mouse.y)
                        if ((onto ? onto.id : "") !== (dropOn ? dropOn.id : "")) { dropOn = onto; canvas.requestPaint() }
                        carried.x = Math.min(Math.max(8, mouse.x + 14), Math.max(8, stage.width - carried.width - 8))
                        carried.y = Math.min(Math.max(8, mouse.y + 16), Math.max(8, canvas.height - carried.height - 8))
                        return
                    }
                    var found = Painter.buildingAt(page.scene, canvas.view, mouse.x, mouse.y)
                    var changed = (found ? found.id : "") !== (overBuilding ? overBuilding.id : "")
                    overBuilding = found
                    if (changed) canvas.requestPaint()
                    var tiles = found ? null : Painter.courierAt(page.scene, canvas.view, mouse.x, mouse.y)
                    overTiles = tiles ? { name: tiles.title, detail: tiles.sub, rows: tiles.rows, foot: tiles.foot,
                                          opens: tiles.from !== "" ? tiles.from : tiles.id } : null
                    // A solar panel or a wind turbine in a machine's power yard has a card of its own.
                    overPlot = found || tiles ? null : (Painter.partAt(page.scene, canvas.view, mouse.x, mouse.y)
                                                        || Painter.plotAt(page.scene, canvas.view, mouse.x, mouse.y))
                    place(mouse)
                }
                onExited: { overBuilding = null; overPlot = null; overTiles = null; overHit = null; canvas.requestPaint() }
                // A click opens the drawer for whatever is under the pointer, and clicking the ground shuts it.
                // Inside a building, a click on a desk sends Gizmo there, and a second one lets it go.
                onClicked: function (mouse) {
                    if (page.room) {
                        if (overHit && overHit.desk >= 0) page.pinned = page.pinned === overHit.desk ? -1 : overHit.desk
                        return
                    }
                    if (!page.scene || !canvas.view) return
                    if (dropped) { dropped = false; return }
                    // A click on Gizmo asks it for the Doctor's finding.
                    if (onGuide) { page.tell(); return }
                    var found = Painter.buildingAt(page.scene, canvas.view, mouse.x, mouse.y)
                    var id = found ? found.id : ""
                    // The tiles open the helper's drawer, or the model's when the helper's machine isn't here.
                    if (id === "") {
                        var tiles = Painter.courierAt(page.scene, canvas.view, mouse.x, mouse.y)
                        if (tiles) id = tiles.opens ? tiles.opens : tiles.from !== "" ? tiles.from : tiles.id
                    }
                    if (id === "") {
                        var ground = Painter.plotAt(page.scene, canvas.view, mouse.x, mouse.y)
                        id = ground ? ground.id : ""
                    }
                    page.opened = (id === "" || id === page.opened) ? "" : id
                }
                // A double-click on a building goes inside it.
                onDoubleClicked: function (mouse) {
                    if (page.room || !page.scene || !canvas.view) return
                    if (onGuide) return
                    var found = Painter.buildingAt(page.scene, canvas.view, mouse.x, mouse.y)
                    if (found) page.enter(found.id)
                }
            }

            // What is being dragged, beside the pointer, and what letting go would do.
            Rectangle {
                id: carried
                visible: pointer.dragging
                width: carriedLabel.implicitWidth + 22; height: 28; radius: 8
                color: Qt.rgba(12 / 255, 17 / 255, 29 / 255, 0.94)
                border.color: pointer.dropOn ? page.colors.blue : page.alpha(page.colors.ink, 0.2)
                Label {
                    id: carriedLabel
                    anchors.centerIn: parent
                    font.pixelSize: Look.px(12)
                    color: pointer.dropOn ? page.colors.ink : page.colors.muted
                    text: !pointer.grabbed ? ""
                        : pointer.dropOn ? pointer.grabbed.name + " trades places with " + (pointer.grabbed.building ? pointer.dropOn.model : pointer.dropOn.name)
                        : pointer.grabbed.building ? "Drop " + pointer.grabbed.name + " on another building of this machine"
                        : "Drop " + pointer.grabbed.name + " on another connected machine"
                }
            }

            // The way back out of a building.
            Rectangle {
                visible: page.room !== null
                x: 14; y: 12
                width: backLabel.implicitWidth + 26; height: 32; radius: 9
                color: Qt.rgba(12 / 255, 17 / 255, 29 / 255, 0.9)
                border.color: page.alpha(page.colors.ink, 0.16)
                Label {
                    id: backLabel
                    anchors.centerIn: parent
                    text: "← Back to campus"; color: page.alpha(page.colors.ink, 0.85); font.pixelSize: Look.px(12)
                }
                MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: page.inside = ""
                }
            }

            // The open drawer: everything Tokenmeter knows about one building or one machine, each figure with
            // where it came from or why it is missing. The service wrote the sections, so this only lays them out.
            Rectangle {
                id: drawer
                visible: page.openedDrawer !== null
                anchors { right: parent.right; top: parent.top; bottom: legendBar.top }
                width: Math.min(360, stage.width - 40)
                color: page.alpha(page.colors.surface, 0.98)
                readonly property var shown: page.openedDrawer

                Rectangle { width: 1; height: parent.height; color: page.alpha(page.colors.ink, 0.12) }

                Column {
                    id: head
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                    spacing: 5
                    Row {
                        width: parent.width
                        spacing: 8
                        Rectangle {
                            width: 9; height: 9; radius: 5; y: 5
                            color: drawer.shown ? page.tone(drawer.shown.tone) : page.colors.grey
                        }
                        Label {
                            width: parent.width - 40; elide: Text.ElideMiddle
                            text: drawer.shown ? drawer.shown.title : ""
                            color: page.colors.ink; font.pixelSize: Look.px(15); font.weight: Font.DemiBold
                        }
                        Label {
                            text: "✕"; color: page.alpha(page.colors.ink, 0.6); font.pixelSize: Look.px(13)
                            MouseArea { anchors.fill: parent; anchors.margins: -6; onClicked: page.opened = "" }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: drawer.shown ? drawer.shown.subtitle : ""
                        color: page.alpha(page.colors.ink, 0.6); font.pixelSize: Look.px(11)
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap
                        text: drawer.shown ? drawer.shown.state : ""
                        color: drawer.shown ? page.tone(drawer.shown.tone) : page.colors.grey
                        font.pixelSize: Look.px(11); font.weight: Font.Medium
                    }
                    // A building can be entered: the same as a double-click on it.
                    Rectangle {
                        readonly property bool enterable: {
                            if (!drawer.shown) return false
                            for (var i = 0; i < page.insides.length; i++) if (page.insides[i].id === drawer.shown.id) return true
                            return false
                        }
                        visible: enterable
                        // The one thing to do from here, so it is the one filled button in the drawer.
                        width: goInside.implicitWidth + 28; height: visible ? 30 : 0; radius: 8
                        color: enterArea.containsMouse ? Qt.lighter(page.colors.blue, 1.12) : page.colors.blue
                        Label {
                            id: goInside
                            anchors.centerIn: parent
                            text: "Go inside  →"; color: "#0B111E"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: enterArea
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor; hoverEnabled: true
                            onClicked: page.enter(drawer.shown.id)
                        }
                    }
                    Flow {
                        width: parent.width; spacing: 6
                        Repeater {
                            model: drawer.shown ? drawer.shown.badges : []
                            Rectangle {
                                height: 17; radius: 8; width: chip.implicitWidth + 14
                                color: page.alpha(page.colors.blue, 0.18)
                                Label {
                                    id: chip
                                    anchors.centerIn: parent
                                    text: modelData; color: page.colors.blue; font.pixelSize: Look.px(10); font.weight: Font.Medium
                                }
                            }
                        }
                    }
                    Rectangle {
                        width: parent.width
                        height: visible ? trouble.implicitHeight + 16 : 0
                        visible: drawer.shown !== null && drawer.shown.trouble !== ""
                        radius: 8
                        color: page.alpha(page.colors.amber, 0.12)
                        Column {
                            id: trouble
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                            spacing: 3
                            Label {
                                width: parent.width; wrapMode: Text.Wrap
                                text: drawer.shown ? drawer.shown.trouble : ""
                                color: page.colors.amber; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                text: drawer.shown ? drawer.shown.advice : ""
                                color: page.alpha(page.colors.ink, 0.75); font.pixelSize: Look.px(10)
                            }
                        }
                    }
                }

                Flickable {
                    anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom
                              leftMargin: 14; rightMargin: 14; topMargin: 12; bottomMargin: 12 }
                    contentWidth: width
                    contentHeight: sections.height
                    clip: true
                    ScrollBar.vertical: ScrollBar {}

                    Column {
                        id: sections
                        width: parent.width
                        spacing: 14
                        Repeater {
                            model: drawer.shown ? drawer.shown.sections : []
                            Column {
                                id: part
                                property var section: modelData
                                width: sections.width
                                spacing: 5
                                Label {
                                    text: part.section.title.toUpperCase()
                                    color: page.alpha(page.colors.ink, 0.45); font.pixelSize: Look.px(10); font.weight: Font.Bold
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                    text: part.section.note
                                    color: page.alpha(page.colors.ink, 0.55); font.pixelSize: Look.px(10)
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap
                                    visible: part.section.rows.length === 0
                                    text: part.section.empty
                                    color: page.colors.grey; font.pixelSize: Look.px(10)
                                }
                                Repeater {
                                    model: part.section.rows
                                    Item {
                                        id: drawerRow
                                        width: part.width
                                        height: Math.max(name.implicitHeight, figures.height) + 4
                                        // In a drill, a figure can be pinned as the evidence (Drills.anchor names it).
                                        readonly property string anchor: drawer.shown ? page.backend.drillAnchor(drawer.shown.kind, part.section.id, modelData.name) : ""
                                        readonly property bool pinnable: page.backend.drill !== null && modelData.known
                                        objectName: page.backend.drill !== null ? "anchor:" + anchor : ""
                                        Rectangle {
                                            anchors { fill: parent; leftMargin: -4; rightMargin: -4 }
                                            radius: 4
                                            visible: drawerRow.pinnable && (page.backend.pinned(drawerRow.anchor) || rowArea.containsMouse)
                                            color: page.alpha(page.colors.violet, page.backend.pinned(drawerRow.anchor) ? 0.28 : 0.1)
                                            border.color: page.backend.pinned(drawerRow.anchor) ? page.colors.violet : "transparent"
                                        }
                                        Label {
                                            id: name
                                            width: 120; wrapMode: Text.Wrap
                                            text: modelData.name
                                            color: page.alpha(page.colors.ink, 0.6); font.pixelSize: Look.px(11)
                                        }
                                        Column {
                                            id: figures
                                            anchors { left: name.right; leftMargin: 8; right: parent.right; top: parent.top }
                                            spacing: 2
                                            Flow {
                                                width: parent.width
                                                spacing: 6
                                                Label {
                                                    width: Math.min(implicitWidth, parent.width)
                                                    wrapMode: Text.Wrap
                                                    text: modelData.text
                                                    color: modelData.known ? page.tone(modelData.tone) : page.colors.grey
                                                    font.pixelSize: Look.px(11); font.weight: Font.Medium
                                                }
                                                Rectangle {
                                                    visible: modelData.pill !== ""
                                                    height: 15; radius: 7; width: pill.implicitWidth + 10; y: 1
                                                    color: page.alpha(page.tone(modelData.tone), 0.16)
                                                    Label {
                                                        id: pill
                                                        anchors.centerIn: parent
                                                        text: modelData.pill; color: page.tone(modelData.tone); font.pixelSize: Look.px(9)
                                                    }
                                                }
                                            }
                                            Label {
                                                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                                text: modelData.detail
                                                color: page.alpha(page.colors.ink, 0.42); font.pixelSize: Look.px(10)
                                            }
                                        }
                                        MouseArea {
                                            id: rowArea
                                            anchors.fill: parent
                                            enabled: modelData.opens !== "" || drawerRow.pinnable
                                            hoverEnabled: drawerRow.pinnable
                                            cursorShape: Qt.PointingHandCursor
                                            ToolTip.visible: drawerRow.pinnable && containsMouse
                                            ToolTip.delay: 500
                                            ToolTip.text: page.backend.pinned(drawerRow.anchor) ? "Pinned as your evidence. Click to unpin." : "Click to pin this as your evidence."
                                            onClicked: {
                                                if (drawerRow.pinnable) page.backend.pin(drawerRow.anchor, drawer.shown.title + ": " + modelData.name + " " + modelData.text)
                                                else page.opened = modelData.opens
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // The campus's own buttons, bottom right: while zoomed in the arrows look around, − and + zoom about
            // the middle, Fit shows the whole campus again, ? opens the legend, and Reset layout (once something
            // was moved) puts the campus back as the Monitor lists it. The labels keep off them (`keepClear`).
            Row {
                id: zoomBar
                visible: page.room === null && page.scene !== null
                anchors { right: drawer.visible ? drawer.left : parent.right; bottom: legendBar.top; margins: 10 }
                spacing: 4
                StageButton { visible: page.zoomedIn; text: "←"; tip: "Look further left"; onClicked: page.panBy(canvas.width * Painter.zoomNudge, 0) }
                StageButton { visible: page.zoomedIn; text: "↑"; tip: "Look further up"; onClicked: page.panBy(0, canvas.height * Painter.zoomNudge) }
                StageButton { visible: page.zoomedIn; text: "↓"; tip: "Look further down"; onClicked: page.panBy(0, -canvas.height * Painter.zoomNudge) }
                StageButton { visible: page.zoomedIn; text: "→"; tip: "Look further right"; onClicked: page.panBy(-canvas.width * Painter.zoomNudge, 0) }
                Item { visible: page.zoomedIn; width: 4; height: 1 }
                StageButton { text: "−"; tip: "Zoom out"; enabled: page.zoomedIn; onClicked: page.zoomBy(1 / Painter.zoomStep) }
                Label {
                    visible: page.zoomedIn
                    width: 44; height: 28
                    horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                    text: Math.round(page.zoom.scale * 100) + "%"
                    color: page.colors.muted; font.pixelSize: Look.px(12)
                }
                StageButton { text: "+"; tip: "Zoom in (or Ctrl and the scroll wheel)"; enabled: page.zoom.scale < Painter.zoomMost - 0.001; onClicked: page.zoomBy(Painter.zoomStep) }
                StageButton { text: "Fit"; tip: "Show the whole campus"; enabled: page.zoomedIn; onClicked: page.fit() }
                Item { width: 4; height: 1 }
                StageButton {
                    text: "?"; on: page.legendShown
                    tip: page.legendShown ? "Fold the legend away" : "What the drawing stands for, what is exact on it, and how to move around it"
                    onClicked: backend.toggleFold("roomLegendShown")
                }
                StageButton { visible: page.arranged; text: "Reset layout"; tip: "Put the campus back as the Monitor lists it"; onClicked: page.arrange({ reset: true }) }
            }

            // What is exact on the campus, along the bottom of the stage.
            Rectangle {
                id: legendBar
                // Inside a building the note says what the room shows, so the legend steps aside. On the campus it is
                // folded behind the ? button until it is opened.
                visible: page.room === null && page.legendShown
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: visible ? legend.height + 22 : 0
                color: page.colors.background
                Rectangle { width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.08) }
                Column {
                    id: legend
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 11; leftMargin: 14; rightMargin: 14 }
                    spacing: 6
                    Flow {
                        width: parent.width
                        spacing: 18
                        Label { text: "What is exact"; color: page.colors.ink; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
                        Repeater {
                            model: page.scene ? page.scene.legend : []
                            Row {
                                spacing: 6
                                Rectangle {
                                    width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter
                                    color: page.tone(modelData.tone)
                                }
                                Label { text: modelData.label; color: page.colors.muted; font.pixelSize: Look.px(12) }
                            }
                        }
                    }
                    Label {
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: "Hover a building for its figures, click it or a machine's tower for the details, double-click it to go inside. Drag a building onto another of its machine, or a connected machine onto another, and they trade places. Click Gizmo for the Doctor's latest finding. Zoom with + and − (or Ctrl and the scroll wheel); while zoomed in, drag the ground, scroll or use the arrows to look around, and Fit shows the whole campus again."
                        color: page.colors.muted; font.pixelSize: Look.px(12)
                    }
                    // What the drawing stands for.
                    Label {
                        width: parent.width
                        wrapMode: Text.Wrap
                        visible: text !== ""
                        text: page.scene ? page.scene.note : ""
                        color: page.colors.muted; font.pixelSize: Look.px(12)
                    }
                }
            }
        }

        // The Activity lens: the same state as lanes, one per building.
        Rectangle {
            id: activity
            visible: page.lens === "activity"
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            implicitHeight: lanesColumn.height + 32
            radius: 14
            color: page.colors.surface
            border.color: page.alpha(page.colors.ink, 0.08)
            Column {
                id: lanesColumn
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
                spacing: 0
                Label { text: "Activity"; color: page.colors.ink; font.pixelSize: Look.px(16); font.weight: Font.Bold; bottomPadding: 6 }
                Label {
                    width: Math.min(parent.width, 620); wrapMode: Text.Wrap; bottomPadding: 14
                    color: page.colors.muted; font.pixelSize: Look.px(13)
                    text: "The same state as lanes: who is waiting, which workstations are busy, and how fast tokens leave. A building only shows the parts its engine reports."
                }
                Label {
                    visible: page.lanes.length === 0
                    text: "No engine is running yet."; color: page.colors.muted; font.pixelSize: Look.px(12)
                }
                Repeater {
                    model: page.lanes
                    Item {
                        id: lane
                        width: lanesColumn.width
                        height: Math.max(who.height, 44) + 24
                        // The lane, for the cells inside it, whose own modelData is their number.
                        readonly property var row: modelData
                        readonly property real first: Math.max(180, width * 0.22)
                        readonly property real second: Math.max(120, width * 0.16)
                        readonly property real third: Math.max(200, width * 0.32)
                        Rectangle { width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.08) }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { page.lens = "campus"; page.inside = ""; page.open(modelData.id) }
                        }
                        Column {
                            id: who
                            y: 12; width: lane.first - 14
                            spacing: 2
                            Label {
                                width: parent.width; elide: Text.ElideMiddle
                                text: modelData.model; color: page.colors.ink; font.pixelSize: Look.px(13); font.weight: Font.DemiBold
                            }
                            Label { width: parent.width; elide: Text.ElideRight; text: modelData.sub; color: page.colors.muted; font.pixelSize: Look.px(11) }
                            Row {
                                width: parent.width; spacing: 6
                                Rectangle { width: 8; height: 8; radius: 4; y: 4; color: page.tone(modelData.tone) }
                                Label { width: parent.width - 14; elide: Text.ElideRight; text: modelData.status; color: page.colors.muted; font.pixelSize: Look.px(11) }
                            }
                        }
                        Column {
                            x: lane.first; y: 18; width: lane.second - 14
                            spacing: 5
                            Label { text: "Waiting"; color: page.colors.muted; font.pixelSize: Look.px(11) }
                            Row {
                                spacing: 4
                                visible: modelData.waiting > 0
                                Repeater {
                                    model: modelData.waiting
                                    Rectangle { width: 13; height: 13; radius: 3; color: page.colors.amber }
                                }
                                Label { visible: text !== ""; text: modelData.waitingMore; color: page.colors.amber; font.pixelSize: Look.px(11) }
                            }
                            Label { visible: text !== ""; text: modelData.waitingText; color: page.alpha(page.colors.ink, 0.75); font.pixelSize: Look.px(11) }
                        }
                        Column {
                            x: lane.first + lane.second; y: 18; width: lane.third - 14
                            spacing: 5
                            Label { text: modelData.desksHead; color: page.colors.muted; font.pixelSize: Look.px(11) }
                            Flow {
                                width: parent.width; spacing: 4
                                visible: modelData.desks > 0
                                Repeater {
                                    model: modelData.desks
                                    Rectangle {
                                        width: 26; height: 18; radius: 5
                                        color: index < lane.row.busy ? page.colors.violet : page.alpha(page.colors.ink, 0.1)
                                    }
                                }
                            }
                            Label { visible: text !== ""; text: modelData.desksText; color: page.alpha(page.colors.ink, 0.75); font.pixelSize: Look.px(11) }
                        }
                        Column {
                            x: lane.first + lane.second + lane.third; y: 18; width: lane.width - x
                            spacing: 7
                            Label { text: modelData.outputHead; color: page.colors.muted; font.pixelSize: Look.px(11) }
                            Rectangle {
                                visible: modelData.output >= 0
                                width: parent.width; height: 6; radius: 3
                                color: page.alpha(page.colors.ink, 0.08)
                                Rectangle { width: Math.max(modelData.output > 0 ? 6 : 0, parent.width * modelData.output); height: 6; radius: 3; color: page.colors.blue }
                            }
                            Label { visible: text !== ""; text: modelData.outputText; color: page.alpha(page.colors.ink, 0.75); font.pixelSize: Look.px(11) }
                        }
                    }
                }
            }
        }

        // The Topology lens: who talks to what, as observed in the last day.
        RoomTopologyLens {
            visible: page.lens === "topology"
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            backend: page.backend
            active: page.active && visible
            onServerRequested: function (machine) { page.serverRequested(machine) }
        }

        // The Performance lens: one measure per panel.
        RoomMeasuresLens {
            visible: page.lens === "performance"
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            measures: page.measures
            onPerformanceRequested: page.performanceRequested()
        }

        // Live activity: the same events that move the campus, in words. Clicking a line opens the drawer of
        // the building it happened at.
        Rectangle {
            visible: !page.activityRail
            Layout.alignment: Qt.AlignTop
            Layout.fillWidth: !page.wide
            Layout.preferredWidth: 280
            implicitHeight: happened.height + 28
            radius: 14
            color: page.colors.surface
            border.color: page.alpha(page.colors.ink, 0.08)
            Column {
                id: happened
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                spacing: 0
                Item {
                    width: parent.width; height: Math.max(heading.height, 28)
                    Label {
                        id: heading
                        text: page.replaying ? "ACTIVITY UP TO " + replayBar.clock(page.replayAt).toUpperCase() : "LIVE ACTIVITY"; bottomPadding: 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: page.colors.muted; font.pixelSize: Look.px(11); font.weight: Font.Bold; font.letterSpacing: 0.9
                    }
                    StageButton {
                        visible: page.wide
                        anchors { right: parent.right; top: parent.top; topMargin: -4 }
                        text: "›"; tip: "Fold the list to a rail, so the campus has the width"
                        onClicked: page.setActivityRail(true)
                    }
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap
                    visible: page.entries.length === 0
                    text: "Nothing yet. A request starting, a queue forming, a model loading or a server going quiet all turn up here."
                    color: page.colors.muted; font.pixelSize: Look.px(12)
                }
                Repeater {
                    model: page.entries.slice(0, page.wide ? 9 : 6)
                    Item {
                        width: happened.width
                        height: line.height + 17
                        Rectangle {
                            x: 2; y: 13; width: 8; height: 8; radius: 4
                            color: page.tone(modelData.tone)
                        }
                        Column {
                            id: line
                            x: 24; y: 8; width: parent.width - 24
                            spacing: 2
                            Label {
                                width: parent.width; wrapMode: Text.Wrap
                                text: modelData.text; color: page.colors.ink; font.pixelSize: Look.px(13)
                            }
                            Label { text: modelData.time; color: page.colors.muted; font.pixelSize: Look.px(11) }
                        }
                        Rectangle {
                            anchors.bottom: parent.bottom; width: parent.width; height: 1
                            color: page.alpha(page.colors.ink, 0.06)
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.open(modelData.facility !== "" ? modelData.facility : modelData.machineID)
                        }
                    }
                }
            }
        }
        // The same list as a rail: a dot for each of the latest things that happened, newest on top, which says
        // what and when on hover and opens the building's drawer on a click.
        Rectangle {
            id: rail
            objectName: "activityRail"
            visible: page.activityRail
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: 44
            Layout.preferredHeight: Math.max(stage.height, 120)
            radius: 14
            color: page.colors.surface
            border.color: page.alpha(page.colors.ink, 0.08)
            Accessible.role: Accessible.List
            Accessible.name: page.entries.length === 0 ? "Activity: nothing yet" : "Activity, " + page.entries.length + " lines. Latest: " + page.entries[0].text
            Column {
                anchors { top: parent.top; topMargin: 8; horizontalCenter: parent.horizontalCenter }
                spacing: 4
                StageButton {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "‹"; tip: page.replaying ? "Show the activity list up to this moment" : "Show the live activity list"
                    onClicked: page.setActivityRail(false)
                }
                Item { width: 1; height: 4 }
                Repeater {
                    model: page.entries.slice(0, Math.max(0, Math.floor((rail.height - 60) / 24)))
                    Item {
                        width: 28; height: 20
                        anchors.horizontalCenter: parent.horizontalCenter
                        Rectangle {
                            anchors.centerIn: parent
                            width: dotArea.containsMouse ? 12 : 8; height: width; radius: width / 2
                            color: page.tone(modelData.tone)
                        }
                        MouseArea {
                            id: dotArea
                            anchors.fill: parent; hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.open(modelData.facility !== "" ? modelData.facility : modelData.machineID)
                        }
                        ToolTip.visible: dotArea.containsMouse
                        ToolTip.text: modelData.text + "\n" + modelData.time
                    }
                }
            }
        }
        }

    }
}
