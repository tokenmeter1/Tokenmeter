import QtQuick
import "GizmoFigure.js" as Figure

// Gizmo: the android from the Machine Room, with a gauge for a visor, drawn as the Mac app draws it (see
// GizmoFigure.js). Each evolution (`stage`, 0 to 3) bolts on machinery; accessories are drawn in layers. It bobs
// gently, blinks now and then, and hops when it says something new. It moves for a few seconds after it comes into
// view, after it says something and while the pointer is on it, then stands still: nothing is drawn at rest.
Item {
    id: avatar
    property int stage: 0
    // "bored", "content", "busy", "concerned" or "overwhelmed": where the gauge's needle points.
    property string mood: "bored"
    // The names of what it wears, such as "Tiny Hard Hat".
    property var accessories: []
    // Changes when Gizmo says something new.
    property real reaction: 0
    property bool animated: true

    implicitWidth: 120; implicitHeight: 120

    property real clock: 0
    property real hop: 0
    // Awake for a few seconds at a time; `moving` is what the timer and the drawing go by.
    property bool awake: false
    readonly property bool moving: animated && visible && awake
    function wake() { if (animated && visible) { awake = true; rest.restart() } }
    onAnimatedChanged: wake()
    onVisibleChanged: wake()
    Component.onCompleted: wake()
    onMovingChanged: canvas.requestPaint()
    Timer { id: rest; interval: 5000; onTriggered: avatar.awake = over.hovered }
    HoverHandler { id: over; onHoveredChanged: if (hovered) avatar.wake(); else if (avatar.awake) rest.restart() }
    onReactionChanged: if (reaction > 0) { hopping.restart(); wake() }
    onStageChanged: canvas.requestPaint()
    onMoodChanged: canvas.requestPaint()
    onAccessoriesChanged: canvas.requestPaint()
    onHopChanged: canvas.requestPaint()

    Timer {
        interval: 50; repeat: true
        running: avatar.moving
        onTriggered: { avatar.clock += 0.05; canvas.requestPaint() }
    }
    SequentialAnimation {
        id: hopping
        NumberAnimation { target: avatar; property: "hop"; to: -8; duration: 110; easing.type: Easing.OutQuad }
        NumberAnimation { target: avatar; property: "hop"; to: 0; duration: 320; easing.type: Easing.OutBounce }
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            // Feet near the bottom, with room above for the antenna, hats and halos.
            var size = Math.min(width, height), s = size * 0.6
            Figure.draw(ctx, width / 2, height / 2 + size * 0.43 + avatar.hop * size / 136, s,
                        { stage: avatar.stage, mood: avatar.mood, wear: avatar.accessories, clock: avatar.clock, still: !avatar.moving })
        }
    }
}
