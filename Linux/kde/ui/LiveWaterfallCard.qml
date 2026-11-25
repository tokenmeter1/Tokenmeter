import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "LiveWaterfall.js" as Live
import "Look"

// Watch live: a lane per request streaming through an Engine Proxy, its wait to start, a tick per piece (thinking,
// answer, tool call), its freezes, and on this machine the latest text. Asks GET /live/streams only while the page
// is shown; the service switches Watch live off 90 s after nobody asks, so closing the window switches it off.
// The same as the Mac app's card (App/LiveWaterfallView.swift).
Card {
    id: card
    property Backend backend
    property bool active: false
    property var live: Live.empty()
    property real now: Date.now()
    property string problem: ""
    readonly property var tones: Format.tones(palette.window)
    readonly property var lanes: Live.lanes(card.live, card.now)
    property var request: null

    function watch(on, text) {
        var body = { on: on }
        if (text !== undefined) body.text = text
        backend.send("POST", "/live/watch", body, function (error, answer) {
            card.problem = error
            if (answer) card.live = Live.merge(Live.empty(), answer)
            card.ask()
        })
    }

    // One long ask at a time: it comes back when there is a new piece, or after 20 s.
    function ask() {
        if (request) { request.onreadystatechange = null; request.abort(); request = null }
        if (!active || backend.mock) return
        var path = "/live/streams?wait=" + (live.on ? 20 : 0) + (live.seq !== null ? "&since=" + live.seq : "")
        var asked = new XMLHttpRequest()
        asked.onreadystatechange = function () {
            if (asked.readyState !== XMLHttpRequest.DONE || card.request !== asked) return
            card.request = null
            if (asked.status === 200) {
                try { card.live = Live.merge(card.live, JSON.parse(asked.responseText)); card.problem = "" } catch (e) {}
                if (card.live.on) Qt.callLater(card.ask); else later.restart()
            } else {
                card.problem = "Tokenmeter's background service didn't answer."
                later.restart()
            }
        }
        request = asked
        asked.open("GET", backend.base + path)
        asked.send()
    }
    Timer { id: later; interval: 3000; onTriggered: card.ask() }
    Timer { interval: 250; running: card.active && card.live.on; repeat: true; onTriggered: card.now = Date.now() }
    onActiveChanged: { if (active) ask(); else if (request) { request.abort(); request = null } }
    Component.onCompleted: ask()

    ColumnLayout {
        width: parent.width
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Label { text: "Watch Live"; font.bold: true; font.pixelSize: Look.px(15) }
            Switch { checked: card.live.on; onToggled: card.watch(checked, checked ? card.live.text : undefined) }
            Label {
                text: (card.live.on ? "On · " : "") + Live.switchLine(card.live, card.now)
                opacity: Look.dim(0.6); font.pixelSize: Look.px(11)
            }
            Item { Layout.fillWidth: true }
            Switch {
                visible: card.live.on
                text: "Show text"
                checked: card.live.text
                onToggled: card.watch(true, checked)
            }
            Label { visible: card.live.on; text: "this machine only"; opacity: Look.dim(0.6); font.pixelSize: Look.px(11) }
        }
        Label { visible: card.problem !== ""; text: card.problem; color: card.tones.red; font.pixelSize: Look.px(11) }

        Flow {
            Layout.fillWidth: true
            visible: card.live.on
            spacing: 12
            Repeater {
                model: [{ c: "slate", t: "waiting to start" }, { c: "violet", t: "thinking" }, { c: "teal", t: "answer" },
                        { c: "sky", t: "tool call" }, { c: "amber", t: "frozen" }]
                Row {
                    spacing: 4
                    Rectangle { width: 9; height: 9; radius: 2; color: card.tones[modelData.c]; anchors.verticalCenter: parent.verticalCenter }
                    Label { text: modelData.t; font.pixelSize: Look.px(11) }
                }
            }
            Label { text: "one tick per streamed piece; a piece is not a token"; opacity: Look.dim(0.6); font.pixelSize: Look.px(11) }
        }

        Label {
            visible: card.live.on && card.lanes.length === 0
            Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
            topPadding: 6; bottomPadding: 6
            text: "Nothing is streaming through an Engine Proxy right now. Requests show here as they start."
        }

        Repeater {
            model: card.live.on ? card.lanes : []
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3
                opacity: modelData.endedMs !== undefined && modelData.endedMs !== null ? 0.65 : 1
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    ColumnLayout {
                        Layout.preferredWidth: 190; Layout.maximumWidth: 190
                        spacing: 1
                        Label { text: modelData.title; font.bold: true; elide: Text.ElideRight; Layout.fillWidth: true }
                        Label { text: modelData.detail; opacity: Look.dim(0.6); font.pixelSize: Look.px(11); elide: Text.ElideRight; Layout.fillWidth: true }
                    }
                    Canvas {
                        id: laneCanvas
                        Layout.fillWidth: true
                        Layout.preferredHeight: 26
                        property var lane: modelData
                        property real now: card.now
                        onNowChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var ctx = getContext("2d")
                            ctx.reset()
                            var w = width, h = height, l = lane, t = card.tones
                            function x(ms) { return Live.x(l, ms, now, w) }
                            var endMs = l.endedMs !== undefined && l.endedMs !== null ? l.endedMs : now - l.started
                            var first = l.firstMs !== undefined && l.firstMs !== null ? l.firstMs : endMs
                            var left = Math.max(0, x(0))
                            ctx.fillStyle = Qt.rgba(0.58, 0.63, 0.73, 0.6)
                            ctx.fillRect(left, h / 2 - 3, Math.max(0, x(first) - left), 6)
                            ctx.fillStyle = t.amber
                            l.freezes.forEach(function (f) {
                                var a = Math.max(0, x(f.ms))
                                ctx.fillRect(a, h - 4, Math.max(0, x(f.ms + f.length) - a), 3)
                            })
                            l.ticks.forEach(function (tick) {
                                var at = x(tick.ms)
                                if (at < 0 || at > w) return
                                ctx.fillStyle = t[Live.colorKey(tick.kind)]
                                ctx.fillRect(at, 2, 2, h - 8)
                            })
                        }
                    }
                    ColumnLayout {
                        Layout.preferredWidth: 180; Layout.maximumWidth: 180
                        spacing: 1
                        Label {
                            Layout.alignment: Qt.AlignRight; text: modelData.status; font.pixelSize: Look.px(11)
                            color: modelData.tone ? card.tones[modelData.tone] : palette.text
                            opacity: modelData.tone ? 1 : Look.dim(0.7)
                        }
                        Label { Layout.alignment: Qt.AlignRight; text: modelData.when; opacity: Look.dim(0.6); font.pixelSize: Look.px(11) }
                    }
                }
                Label {
                    visible: card.live.textShown && modelData.tail !== ""
                    Layout.fillWidth: true; Layout.leftMargin: 200
                    text: modelData.tail; font.family: "monospace"; font.pixelSize: Look.px(11); elide: Text.ElideLeft
                }
            }
        }

        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; opacity: Look.dim(0.6); font.pixelSize: Look.px(11)
            text: card.live.on ? "Only requests through an Engine Proxy are shown. Pieces and text live in memory for 60 s after a request ends, then they are gone."
                                : "Switch on to see each answer streaming through an Engine Proxy, piece by piece. It is kept in memory only, never saved, and turns itself off after 30 minutes or when you close the window."
        }
    }
}
