import QtQuick
import "Format.js" as Format

// Gizmo: a small gadget with a gauge for a face, drawn as the Mac app draws it. Each evolution (`stage`, 0 to
// 3) adds machinery; accessories are drawn in layers. It bobs gently, blinks now and then, and hops when it
// says something new.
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
    onReactionChanged: if (reaction > 0) hopping.restart()
    onStageChanged: canvas.requestPaint()
    onMoodChanged: canvas.requestPaint()
    onAccessoriesChanged: canvas.requestPaint()
    onHopChanged: canvas.requestPaint()

    Timer {
        interval: 50; repeat: true
        running: avatar.animated && avatar.visible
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

        // The figure is drawn on a 132 by 132 board, with room above for a halo and a hop.
        readonly property real board: 150

        function wears(name) { return avatar.accessories.indexOf(name) >= 0 }
        function rounded(ctx, cx, cy, w, h, r) {
            var x = cx - w / 2, y = cy - h / 2
            r = Math.min(r, w / 2, h / 2)
            ctx.beginPath()
            ctx.moveTo(x + r, y)
            ctx.lineTo(x + w - r, y); ctx.arc(x + w - r, y + r, r, -Math.PI / 2, 0)
            ctx.lineTo(x + w, y + h - r); ctx.arc(x + w - r, y + h - r, r, 0, Math.PI / 2)
            ctx.lineTo(x + r, y + h); ctx.arc(x + r, y + h - r, r, Math.PI / 2, Math.PI)
            ctx.lineTo(x, y + r); ctx.arc(x + r, y + r, r, Math.PI, Math.PI * 1.5)
            ctx.closePath()
        }
        function disc(ctx, cx, cy, diameter) { ctx.beginPath(); ctx.arc(cx, cy, diameter / 2, 0, Math.PI * 2); ctx.closePath() }
        function oval(ctx, cx, cy, w, h) {
            ctx.save(); ctx.translate(cx, cy); ctx.scale(w / 2, h / 2)
            ctx.beginPath(); ctx.arc(0, 0, 1, 0, Math.PI * 2); ctx.restore()
        }
        function shape(ctx, points, close) {
            ctx.beginPath()
            ctx.moveTo(points[0][0], points[0][1])
            for (var i = 1; i < points.length; i++) ctx.lineTo(points[i][0], points[i][1])
            if (close) ctx.closePath()
        }

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            var scale = Math.min(width, height) / board
            ctx.scale(scale, scale)
            var bob = avatar.animated ? Math.sin(avatar.clock * 1.6) * 2 : 0
            ctx.translate((board - 132) / 2, 14 + bob + avatar.hop)
            // A quick blink every few seconds.
            var blinking = avatar.animated && avatar.clock % 4.3 < 0.14

            var stage = Math.max(0, Math.min(3, avatar.stage))
            var ink = "#12121f"
            var body = ["#2b2e47", "#26384d", "#33294d", "#1f1f38"][stage]
            var colors = Format.gizmo
            var trim = [colors.purple, colors.blue, colors.gold, colors.gold][stage]
            var red = "#db333d"
            ctx.lineCap = "round"; ctx.lineJoin = "round"

            // Prime glows.
            if (stage >= 3) {
                disc(ctx, 66, 66, 128)
                ctx.globalAlpha = 0.35; ctx.strokeStyle = colors.gold; ctx.lineWidth = 6; ctx.stroke(); ctx.globalAlpha = 1
            }
            if (wears("Cape")) {
                shape(ctx, [[34, 40], [98, 40], [114, 122], [18, 122]], true)
                ctx.fillStyle = "#bf2638"; ctx.fill()
            }
            if (wears("Jetpack")) {
                [30, 102].forEach(function (x) {
                    rounded(ctx, x, 70, 14, 40, 5); ctx.fillStyle = "#8c8c8c"; ctx.fill()
                    shape(ctx, [[x - 6, 90], [x, 108], [x + 6, 90]], true); ctx.fillStyle = colors.orange; ctx.fill()
                })
            }
            // Antennas: one more with each of the later stages.
            var count = stage >= 3 ? 3 : stage >= 2 ? 2 : 1
            for (var i = 0; i < count; i++) {
                var ax = 66 + (i - (count - 1) / 2) * 18
                shape(ctx, [[ax, 26], [ax, 10]], false); ctx.strokeStyle = trim; ctx.lineWidth = 3; ctx.stroke()
                disc(ctx, ax, 8, 10); ctx.fillStyle = colors.gold; ctx.fill()
            }
            if (wears("Spare Antenna")) {
                shape(ctx, [[40, 30], [30, 14]], false); ctx.strokeStyle = colors.blue; ctx.lineWidth = 3; ctx.stroke()
                disc(ctx, 29, 12, 9); ctx.fillStyle = colors.blue; ctx.fill()
            }
            // Body.
            rounded(ctx, 66, 66, 88, 80, 22)
            ctx.fillStyle = body; ctx.fill(); ctx.strokeStyle = trim; ctx.lineWidth = 3; ctx.stroke()
            if (stage >= 1) {
                // Mk II and up: side vents.
                ctx.globalAlpha = 0.7; ctx.fillStyle = trim
                var vents = [28, 104], rungs = [79, 84, 89]
                vents.forEach(function (x) {
                    rungs.forEach(function (y) { rounded(ctx, x, y, 6, 2, 1); ctx.fill() })
                })
                ctx.globalAlpha = 1
            }
            if (stage >= 2) {
                // Turbo and up: a lightning stripe.
                shape(ctx, [[92, 92], [84, 100], [90, 100], [82, 110]], false)
                ctx.strokeStyle = colors.gold; ctx.lineWidth = 2; ctx.stroke()
            }
            // The face: a gauge with two eyes.
            disc(ctx, 66, 62, 56)
            ctx.fillStyle = ink; ctx.fill(); ctx.strokeStyle = "#3d4266"; ctx.lineWidth = 2; ctx.stroke()
            ctx.globalAlpha = 0.9; ctx.fillStyle = "#ffffff"
            var eyeY = avatar.mood === "bored" ? 58 : 56
            var eyeH = blinking ? 1.5 : 8
            rounded(ctx, 56, eyeY, 8, eyeH, 4); ctx.fill()
            rounded(ctx, 76, eyeY, 8, eyeH, 4); ctx.fill()
            ctx.globalAlpha = 1
            if (wears("Monocle")) {
                disc(ctx, 76, 56, 16); ctx.strokeStyle = colors.gold; ctx.lineWidth = 2; ctx.stroke()
                ctx.beginPath(); ctx.moveTo(83, 61); ctx.quadraticCurveTo(94, 70, 90, 84); ctx.lineWidth = 1; ctx.stroke()
            }
            // The needle points further right the busier the day.
            var angle = Math.PI * ({ bored: 0.95, content: 0.7, busy: 0.5, concerned: 0.3, overwhelmed: 0.08 }[avatar.mood] || 0.95)
            shape(ctx, [[66, 74], [66 + 16 * Math.cos(angle), 74 - 16 * Math.sin(angle)]], false)
            ctx.strokeStyle = colors.orange; ctx.lineWidth = 3; ctx.stroke()
            disc(ctx, 66, 74, 7); ctx.fillStyle = colors.orange; ctx.fill()
            if (stage >= 3) {
                shape(ctx, [[66, 27], [70, 32], [66, 37], [62, 32]], true); ctx.fillStyle = colors.blue; ctx.fill()
            }
            // Feet: square at first, wheels from Mk II.
            [47, 85].forEach(function (x) {
                if (stage >= 1) disc(ctx, x, 114, 16); else rounded(ctx, x, 113, 14, 14, 4)
                ctx.fillStyle = body; ctx.fill(); ctx.strokeStyle = trim; ctx.lineWidth = 2; ctx.stroke()
            })
            if (wears("Racing Scarf")) {
                ctx.fillStyle = red
                rounded(ctx, 66, 101, 84, 9, 4.5); ctx.fill()
                ctx.save(); ctx.translate(92, 111); ctx.rotate(-18 * Math.PI / 180)
                rounded(ctx, 0, 0, 9, 20, 3); ctx.fill(); ctx.restore()
            }
            if (wears("Studio Headphones")) {
                ctx.beginPath(); ctx.arc(66, 64, 50, 195 * Math.PI / 180, 345 * Math.PI / 180, false)
                ctx.strokeStyle = colors.purple; ctx.lineWidth = 4; ctx.stroke()
                ctx.fillStyle = colors.purple
                rounded(ctx, 15, 66, 14, 24, 6); ctx.fill()
                rounded(ctx, 117, 66, 14, 24, 6); ctx.fill()
            }
            if (wears("Tiny Hard Hat")) {
                ctx.beginPath(); ctx.arc(66, 32, 22, Math.PI, Math.PI * 2, false); ctx.closePath()
                ctx.fillStyle = colors.gold; ctx.fill()
                rounded(ctx, 66, 32, 60, 6, 3); ctx.fill()
            }
            if (wears("Wizard Hat")) {
                shape(ctx, [[46, 32], [66, 0], [86, 32]], true); ctx.fillStyle = colors.purple; ctx.fill()
                rounded(ctx, 66, 32, 56, 6, 3); ctx.fill()
                disc(ctx, 66, 20, 5); ctx.fillStyle = colors.gold; ctx.fill()
            }
            if (wears("Leaf Sprout")) {
                shape(ctx, [[92, 30], [98, 16]], false); ctx.strokeStyle = "#3fb950"; ctx.lineWidth = 3; ctx.stroke()
                oval(ctx, 104, 13, 14, 8); ctx.fillStyle = "#3fb950"; ctx.fill()
                oval(ctx, 93, 12, 10, 6); ctx.fill()
            }
            if (wears("Slayer's Sword")) {
                shape(ctx, [[104, 44], [122, 14]], false); ctx.strokeStyle = "#c9ced6"; ctx.lineWidth = 4; ctx.stroke()
                shape(ctx, [[98, 38], [110, 46]], false); ctx.strokeStyle = colors.gold; ctx.lineWidth = 3; ctx.stroke()
            }
            if (wears("Night Lantern")) {
                shape(ctx, [[118, 82], [118, 90]], false); ctx.strokeStyle = "#8c8c8c"; ctx.lineWidth = 2; ctx.stroke()
                rounded(ctx, 118, 98, 12, 16, 3); ctx.fillStyle = colors.gold; ctx.fill()
                ctx.strokeStyle = "#8c8c8c"; ctx.lineWidth = 2; ctx.stroke()
            }
            if (wears("Trusty Wrench")) {
                shape(ctx, [[114, 108], [120, 84]], false); ctx.strokeStyle = "#c9ced6"; ctx.lineWidth = 4; ctx.stroke()
                ctx.beginPath(); ctx.arc(121, 80, 5, 0.2 * Math.PI, 1.4 * Math.PI, false); ctx.lineWidth = 3; ctx.stroke()
            }
            if (wears("Tiny Crown")) {
                shape(ctx, [[50, 30], [50, 16], [58, 24], [66, 12], [74, 24], [82, 16], [82, 30]], true)
                ctx.fillStyle = colors.gold; ctx.fill()
            }
            if (wears("Halo") || wears("Second Halo")) {
                oval(ctx, 66, 6, 46, 10); ctx.strokeStyle = colors.gold; ctx.lineWidth = 3; ctx.stroke()
                if (wears("Second Halo")) {
                    ctx.globalAlpha = 0.7
                    oval(ctx, 66, 1, 60, 12); ctx.lineWidth = 2; ctx.stroke()
                    ctx.globalAlpha = 1
                }
            }
        }
    }
}
