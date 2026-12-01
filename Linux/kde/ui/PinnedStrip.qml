import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "Format.js" as Format
import "Look"

// The pinned strip: a small window that stays above the others with the speed, the queue, the GPU and the power,
// for watching a model while working somewhere else. The figures are the ones the notification area icon and the
// sidebar show: every server that is up, here and on the connected machines. Drag it anywhere; a click on the
// figures opens the main window; × puts it away. It asks the service nothing of its own.
Window {
    id: strip
    property Backend backend
    // Remembered across launches: whether it is shown, and where ("x,y").
    property var kept: backend ? backend.keptSettings("PinnedStrip", "place") : null
    property var keptShown: backend ? backend.keptSettings("PinnedStrip", "shown") : null
    signal openRequested()

    readonly property var room: Format.room
    readonly property var tones: Format.darkTones
    // This computer's servers that are up, then the connected machines'.
    readonly property var up: !backend ? [] : backend.online.filter(Format.serving)
        .concat(backend.remoteCards.filter(function (c) { return Format.serving(c.server) }).map(function (c) { return c.server }))
    readonly property real speed: up.reduce(function (sum, s) { return sum + (s.generationTPS || 0) }, 0)
    readonly property int waiting: up.reduce(function (sum, s) { return sum + (s.deferredRequests || 0) }, 0)
    readonly property int working: up.reduce(function (sum, s) { return sum + (s.activeRequests || 0) }, 0)
    readonly property var system: backend ? backend.system : ({})
    // What each cell says, for the screen reader and the drills: "218.1 tok/s", "1 waiting", "GPU 74%", "312 W".
    readonly property var cells: [
        { id: "speed", label: "Speed", value: !backend || !backend.connected ? "—" : up.length === 0 ? "idle" : speed.toFixed(1), unit: up.length === 0 ? "" : "tok/s",
          tone: speed > 0 ? tones.green : room.muted },
        { id: "queue", label: "Queue", value: up.length === 0 ? "—" : String(waiting), unit: up.length === 0 ? "" : "waiting",
          tone: waiting >= 3 ? tones.amber : waiting > 0 ? tones.blue : room.muted, detail: working > 0 ? working + " running" : "" },
        { id: "gpu", label: "GPU", value: system.gpuPercent === undefined || system.gpuPercent === null ? "—" : Math.round(system.gpuPercent) + "%", unit: "",
          tone: (system.gpuPercent || 0) >= 90 ? tones.amber : tones.violet },
        { id: "power", label: "Power", value: system.powerWatts === undefined || system.powerWatts === null ? "—" : Math.round(system.powerWatts), unit: system.powerWatts === undefined || system.powerWatts === null ? "" : "W",
          tone: tones.amber }
    ]

    title: "Tokenmeter Strip"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    color: "transparent"
    width: row.implicitWidth + 20
    height: 44

    // Whether it stands where the person left it; until then it keeps to the top right corner as its figures widen it.
    property bool placed: false
    function corner() { x = Screen.virtualX + Screen.width - width - 24; y = Screen.virtualY + 48 }
    onWidthChanged: if (visible && !placed) corner()
    function show_() {
        var at = kept && kept.place ? String(kept.place).split(",") : []
        placed = at.length === 2 && !isNaN(parseInt(at[0])) && !isNaN(parseInt(at[1]))
        if (placed) { x = parseInt(at[0]); y = parseInt(at[1]) } else corner()
        visible = true
        raise()
    }
    function toggle() { if (visible) visible = false; else show_() }
    // Back where it was left, when it was showing as Tokenmeter was last closed.
    function restore() { if (keptShown && keptShown.shown === "yes") show_() }
    onVisibleChanged: if (keptShown) keptShown.shown = visible ? "yes" : "no"
    function remember() { if (kept && visible && placed) kept.place = x + "," + y }
    onXChanged: remember()
    onYChanged: remember()

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: strip.room.surface
        border.color: strip.room.line; border.width: 1

        // Dragging anywhere moves it; a click that didn't move opens the main window.
        MouseArea {
            anchors.fill: parent
            property point pressed
            property bool moved: false
            cursorShape: Qt.OpenHandCursor
            onPressed: function (mouse) { pressed = Qt.point(mouse.x, mouse.y); moved = false }
            onPositionChanged: function (mouse) {
                if (!moved && Math.abs(mouse.x - pressed.x) + Math.abs(mouse.y - pressed.y) > 6) { moved = true; strip.placed = true; strip.startSystemMove() }
            }
            onClicked: if (!moved) strip.openRequested()
        }

        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: 14
            Repeater {
                model: strip.cells
                RowLayout {
                    objectName: "strip_" + modelData.id
                    spacing: 5
                    Accessible.role: Accessible.StaticText
                    Accessible.name: modelData.label + ": " + modelData.value + (modelData.unit ? " " + modelData.unit : "")
                    Rectangle { width: 6; height: 6; radius: 3; color: modelData.tone }
                    Label { text: modelData.label; font.pixelSize: Look.px(10); color: strip.room.muted }
                    Label { text: modelData.value; font.pixelSize: Look.px(14); font.weight: Font.DemiBold; color: strip.room.ink }
                    Label { visible: modelData.unit !== ""; text: modelData.unit; font.pixelSize: Look.px(10); color: strip.room.muted }
                }
            }
            ToolButton {
                objectName: "stripClose"
                text: "×"
                flat: true
                implicitWidth: 22; implicitHeight: 22
                Accessible.name: "Put the strip away"
                ToolTip.visible: hovered; ToolTip.delay: 600; ToolTip.text: "Put the strip away. The command palette (Ctrl K) brings it back."
                onClicked: strip.visible = false
            }
        }
    }
}
