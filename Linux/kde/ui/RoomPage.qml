import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "CampusPainter.js" as Painter

// The Machine Room: an isometric campus. A plot is a machine, with a tower that is the machine itself; a
// building is one model on one engine. The service says where everything stands and which parts of a building
// may be drawn (`GET /room/campus`, which the Mac app builds the same way); CampusPainter.js paints it, this
// page lays the room out around it, and nothing is drawn while it isn't the page showing.
Flickable {
    id: page
    property Backend backend
    property bool active: false
    // The service's answer: the laid-out scene, and Gizmo's looks for the bubble. Null until they come.
    property var scene: null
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
    // Seconds since the page opened, for everything that moves.
    property real clock: 0
    property bool motion: true
    readonly property bool moving: page.active && page.motion && page.scene !== null && page.scene.moving
    // When a finished request left each building, on the page's clock: a parcel rides out along its stream.
    property var leaving: ({})
    property var heard: null

    function load() {
        backend.get("/room/campus", function (answer) {
            page.scene = answer.scene
            page.drawers = answer.drawers !== undefined ? answer.drawers : []
            page.entries = answer.entries !== undefined ? answer.entries : []
            page.depart(page.entries)
            // A building that has gone leaves no drawer behind.
            if (page.opened !== "" && page.openedDrawer === null) page.opened = ""
        })
    }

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

    onActiveChanged: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Component.onCompleted: if (active) { load(); backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    Timer { interval: 2000; running: page.active; repeat: true; onTriggered: page.load() }
    Timer { interval: 40; running: page.moving; repeat: true; onTriggered: page.clock += 0.04 }

    // The room is always dark, whatever the desktop theme, because the campus is lit from inside. The same
    // colours as the Mac's RoomPalette: state, never engine kind.
    readonly property var colors: Painter.C
    function tone(name) { return Painter.tone(name) }
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }
    function open(id) {
        for (var i = 0; i < page.drawers.length; i++) if (page.drawers[i].id === id) { page.opened = id; return }
    }

    contentWidth: width
    contentHeight: column.height + 40
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1500, width - 32)
    // The feed stands beside the campus when there is room, and under it when there isn't.
    readonly property bool wide: columnWidth >= 900

    Rectangle { parent: page; anchors.fill: parent; color: page.colors.background; z: -1 }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 20
        width: page.columnWidth
        spacing: 14

        // What is running, in a line.
        RowLayout {
            id: totalsRow
            Layout.fillWidth: true
            spacing: 12
            Flow {
                Layout.fillWidth: true
                spacing: 22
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
                            text: modelData.figure; color: page.colors.ink; font.pixelSize: 13; font.weight: Font.Bold
                        }
                        Label { text: modelData.text; color: page.colors.muted; font.pixelSize: 13 }
                    }
                }
                Label {
                    visible: page.scene === null
                    text: backend.connected ? "Opening the doors…" : "The Tokenmeter service isn't running, so there is nothing to show."
                    color: page.colors.muted; font.pixelSize: 13
                }
            }
            // Stop everything moving.
            Rectangle {
                implicitWidth: motionLabel.implicitWidth + 24; implicitHeight: 30; radius: 9
                color: "transparent"; border.color: page.alpha(page.colors.ink, 0.16)
                Label {
                    id: motionLabel
                    anchors.centerIn: parent
                    text: page.motion ? "Motion: on" : "Motion: off"
                    color: page.alpha(page.colors.ink, page.motion ? 0.85 : 0.55); font.pixelSize: 12
                }
                MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: { page.motion = !page.motion; canvas.requestPaint() }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: page.wide ? 2 : 1
            columnSpacing: 12; rowSpacing: 12

        // The campus itself.
        Rectangle {
            id: stage
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            implicitHeight: canvas.height + legendBar.height
            radius: 14
            color: page.colors.background
            border.color: page.alpha(page.colors.ink, 0.08)
            clip: true

            Canvas {
                id: canvas
                anchors { left: parent.left; right: parent.right; top: parent.top }
                // As tall as the campus needs, and, beside the feed, as tall as the window allows, so a large
                // window gives the campus and the drawer its whole height rather than leaving it empty below.
                readonly property real fitted: page.scene && width > 0 ? Math.min(720, Painter.stageHeight(page.scene, width, 24)) : 320
                readonly property real spare: page.wide ? page.height - 40 - totalsRow.height - about.height - 2 * column.spacing - legendBar.height : 0
                height: Math.max(fitted, spare)
                readonly property real tick: page.moving ? page.clock : 0
                onTickChanged: if (page.active) requestPaint()
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Connections {
                    target: page
                    function onSceneChanged() { canvas.requestPaint() }
                    function onOpenedChanged() { canvas.requestPaint() }
                }
                // Tiles of the campus to points in the view: the same arithmetic as CampusProjection on the Mac.
                readonly property var view: page.scene ? Painter.projection(page.scene, width, height, 24) : null

                onPaint: {
                    var c = getContext("2d")
                    c.reset()
                    // The stage is lit from above and behind, as in the rendering.
                    var light = c.createRadialGradient(width * 0.6, height * 0.2, 0, width * 0.6, height * 0.2, width * 0.7)
                    light.addColorStop(0, "#182139"); light.addColorStop(1, "#101522")
                    c.beginPath(); c.roundedRect(1, 1, width - 2, height + 20, 13, 13)
                    c.fillStyle = light; c.fill()
                    if (!page.scene || !view) return
                    Painter.paint(c, page.scene, view, page.clock, pointer.overBuilding ? pointer.overBuilding.id : "",
                                  page.opened, page.leaving)
                }
            }

            // Gizmo, and what it has found.
            Rectangle {
                x: 14; y: 12
                width: Math.min(300, stage.width - 28)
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
                    Label { text: "GIZMO"; color: page.colors.green; font.pixelSize: 10; font.weight: Font.Bold; font.letterSpacing: 0.8 }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; color: page.colors.ink; font.pixelSize: 13
                        text: page.scene ? page.scene.mechanic : ""
                    }
                }
            }

            // Nothing to show yet.
            Label {
                anchors.centerIn: canvas
                width: Math.min(420, canvas.width - 60)
                visible: page.scene !== null && page.scene.buildings.length === 0
                wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
                color: page.colors.muted; font.pixelSize: 13
                text: "No engine is running yet. Add one under Engines and a building goes up for it."
            }

            // The hover card. It follows the pointer, so nothing on it may react to the pointer: a tooltip of
            // its own took the pointer away from the campus, which hid the card, which brought the pointer back,
            // and the card flickered. So it stands under the pointer's area, where nothing reaches it, and beside
            // the pointer, never beneath it. Where a figure came from is in the drawer a click opens.
            Rectangle {
                id: card
                readonly property var over: pointer.overBuilding ? pointer.overBuilding : pointer.overPlot
                visible: over !== null && over !== undefined && page.opened === ""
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
                        color: page.colors.ink; font.pixelSize: 13; font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.over ? (card.over.model !== undefined ? card.over.engine + " · " + card.over.caption : card.over.detail) : ""
                        color: page.alpha(page.colors.ink, 0.7); font.pixelSize: 11
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: card.over && card.over.trouble !== undefined ? card.over.trouble : ""
                        color: page.colors.amber; font.pixelSize: 11; font.weight: Font.Medium
                    }
                    Rectangle { width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.15) }
                    Repeater {
                        model: card.over && card.over.meters ? card.over.meters : []
                        RowLayout {
                            width: cardColumn.width
                            spacing: 8
                            Label {
                                text: modelData.name; color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 11
                                Layout.preferredWidth: 110
                            }
                            Label {
                                text: modelData.text; font.pixelSize: 11; font.weight: Font.Medium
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
                property var overBuilding: null
                property var overPlot: null
                cursorShape: overBuilding || overPlot ? Qt.PointingHandCursor : Qt.ArrowCursor
                onPositionChanged: function (mouse) {
                    if (!page.scene || !canvas.view) return
                    var found = Painter.buildingAt(page.scene, canvas.view, mouse.x, mouse.y)
                    var changed = (found ? found.id : "") !== (overBuilding ? overBuilding.id : "")
                    overBuilding = found
                    if (changed) canvas.requestPaint()
                    overPlot = found ? null : Painter.plotAt(page.scene, canvas.view, mouse.x, mouse.y)
                    // The card stands beside the pointer, never under it: on the left when there is no room on
                    // the right. A card under the pointer would cover what is being pointed at.
                    var right = mouse.x + 16, left = mouse.x - 16 - card.width
                    card.x = right + card.width + 8 <= stage.width || left < 8 ? Math.max(8, right) : left
                    card.y = Math.min(Math.max(8, mouse.y - 40), Math.max(8, canvas.height - card.height - 8))
                }
                onExited: { overBuilding = null; overPlot = null; canvas.requestPaint() }
                // A click opens the drawer for whatever is under the pointer, and clicking the ground shuts it.
                onClicked: function (mouse) {
                    if (!page.scene || !canvas.view) return
                    var found = Painter.buildingAt(page.scene, canvas.view, mouse.x, mouse.y)
                    var id = found ? found.id : ""
                    if (id === "") {
                        var ground = Painter.plotAt(page.scene, canvas.view, mouse.x, mouse.y)
                        id = ground ? ground.id : ""
                    }
                    page.opened = (id === "" || id === page.opened) ? "" : id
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
                            color: page.colors.ink; font.pixelSize: 15; font.weight: Font.DemiBold
                        }
                        Label {
                            text: "✕"; color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 13
                            MouseArea { anchors.fill: parent; anchors.margins: -6; onClicked: page.opened = "" }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                        text: drawer.shown ? drawer.shown.subtitle : ""
                        color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 11
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap
                        text: drawer.shown ? drawer.shown.state : ""
                        color: drawer.shown ? page.tone(drawer.shown.tone) : page.colors.grey
                        font.pixelSize: 11; font.weight: Font.Medium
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
                                    text: modelData; color: page.colors.blue; font.pixelSize: 10; font.weight: Font.Medium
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
                                color: page.colors.amber; font.pixelSize: 11; font.weight: Font.DemiBold
                            }
                            Label {
                                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                text: drawer.shown ? drawer.shown.advice : ""
                                color: page.alpha(page.colors.ink, 0.75); font.pixelSize: 10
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
                                    color: page.alpha(page.colors.ink, 0.45); font.pixelSize: 10; font.weight: Font.Bold
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                    text: part.section.note
                                    color: page.alpha(page.colors.ink, 0.55); font.pixelSize: 10
                                }
                                Label {
                                    width: parent.width; wrapMode: Text.Wrap
                                    visible: part.section.rows.length === 0
                                    text: part.section.empty
                                    color: page.colors.grey; font.pixelSize: 10
                                }
                                Repeater {
                                    model: part.section.rows
                                    Item {
                                        width: part.width
                                        height: Math.max(name.implicitHeight, figures.height) + 4
                                        Label {
                                            id: name
                                            width: 120; wrapMode: Text.Wrap
                                            text: modelData.name
                                            color: page.alpha(page.colors.ink, 0.6); font.pixelSize: 11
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
                                                    font.pixelSize: 11; font.weight: Font.Medium
                                                }
                                                Rectangle {
                                                    visible: modelData.pill !== ""
                                                    height: 15; radius: 7; width: pill.implicitWidth + 10; y: 1
                                                    color: page.alpha(page.tone(modelData.tone), 0.16)
                                                    Label {
                                                        id: pill
                                                        anchors.centerIn: parent
                                                        text: modelData.pill; color: page.tone(modelData.tone); font.pixelSize: 9
                                                    }
                                                }
                                            }
                                            Label {
                                                width: parent.width; wrapMode: Text.Wrap; visible: text !== ""
                                                text: modelData.detail
                                                color: page.alpha(page.colors.ink, 0.42); font.pixelSize: 10
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: modelData.opens !== ""
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: page.opened = modelData.opens
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // What is exact on the campus, along the bottom of the stage.
            Rectangle {
                id: legendBar
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: legend.height + 22
                color: page.colors.background
                Rectangle { width: parent.width; height: 1; color: page.alpha(page.colors.ink, 0.08) }
                Column {
                    id: legend
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 11; leftMargin: 14; rightMargin: 14 }
                    spacing: 6
                    Flow {
                        width: parent.width
                        spacing: 18
                        Label { text: "What is exact"; color: page.colors.ink; font.pixelSize: 12; font.weight: Font.DemiBold }
                        Repeater {
                            model: page.scene ? page.scene.legend : []
                            Row {
                                spacing: 6
                                Rectangle {
                                    width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter
                                    color: page.tone(modelData.tone)
                                }
                                Label { text: modelData.label; color: page.colors.muted; font.pixelSize: 12 }
                            }
                        }
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap
                        text: "Hover a building for its figures, click it or a machine's tower for the details."
                        color: page.colors.muted; font.pixelSize: 12
                    }
                }
            }
        }

        // Live activity: the same events that move the campus, in words. Clicking a line opens the drawer of
        // the building it happened at.
        Rectangle {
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
                Label {
                    text: "LIVE ACTIVITY"; bottomPadding: 8
                    color: page.colors.muted; font.pixelSize: 11; font.weight: Font.Bold; font.letterSpacing: 0.9
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap
                    visible: page.entries.length === 0
                    text: "Nothing yet. A request starting, a queue forming, a model loading or a server going quiet all turn up here."
                    color: page.colors.muted; font.pixelSize: 12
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
                                text: modelData.text; color: page.colors.ink; font.pixelSize: 13
                            }
                            Label { text: modelData.time; color: page.colors.muted; font.pixelSize: 11 }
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
        }

        Label {
            id: about
            Layout.fillWidth: true
            wrapMode: Text.Wrap; font.pixelSize: 11; color: page.colors.muted
            text: page.scene ? page.scene.note : ""
        }
    }
}
