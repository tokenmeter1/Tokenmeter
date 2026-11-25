import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "CampusPainter.js" as Painter
import "Look"

// The Machine Room's replay scrubber: the last day along a track, with a mark where a queue formed, a machine
// slowed down or something stopped answering. Dragging the handle back shows the room as it was recorded at
// that moment; the right end is now. The service works the track out (RoomReplay.Timeline in
// App/RoomReplay.swift); this draws it and says which moment was asked for.
Rectangle {
    id: bar
    // { from, to, recordedShare, markers: [{ at, share, tone, text }] }, in seconds since 1970.
    property var timeline: null
    // The moment being replayed, in seconds since 1970; 0 while the room is live.
    property real at: 0
    // The line beside the track while a moment is replayed.
    property string note: ""
    // Asks for a moment; 0 asks for the live room.
    signal moved(real at)
    // In a drill the track is the drill's recording: no live room at its end, and its clock says drill.
    property bool drill: false
    // A stretch picked along the track (seconds since 1970, 0 for none), and whether a drag picks one rather than
    // moving the handle. `picked(0, 0)` clears it.
    property real pickFrom: 0
    property real pickTo: 0
    property bool picking: false
    signal picked(real from, real to)

    readonly property var colors: Painter.C
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }
    readonly property bool replaying: at > 0 || track.dragging
    readonly property bool known: timeline !== null && timeline.to > timeline.from
    // Where the handle is, 0 to 1: under the pointer while it is dragged, else at the replayed moment, else now.
    readonly property real share: track.dragging ? track.dragged
        : at > 0 && known ? Math.max(0, Math.min(1, (at - timeline.from) / (timeline.to - timeline.from))) : 1
    readonly property real moment: known ? timeline.from + (timeline.to - timeline.from) * share : 0
    // "14:02", or "yesterday 21:10" for a moment of the day before.
    function clock(seconds) {
        var then = new Date(seconds * 1000), today = known ? new Date(timeline.to * 1000) : new Date()
        var text = Qt.formatTime(then, "HH:mm")
        return then.getDate() === today.getDate() ? text : "yesterday " + text
    }

    implicitHeight: Math.max(44, row.implicitHeight + 16)
    radius: 12
    color: colors.surface
    border.color: alpha(colors.ink, 0.08)

    // The label and the track on one line, and the words and the button on the line under it, so the track keeps
    // one length across the page whatever the words say.
    ColumnLayout {
        id: row
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 14 }
        spacing: 2

        RowLayout {
        Layout.fillWidth: true
        spacing: 14

        Row {
            spacing: 7
            // As wide as the longest label ("Replaying yesterday 23:59"), so the track never starts elsewhere.
            Layout.preferredWidth: 200
            Layout.alignment: Qt.AlignVCenter
            Rectangle {
                width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter
                color: bar.replaying ? bar.colors.amber : bar.colors.green
            }
            Label {
                text: bar.drill ? "Drill " + bar.clock(bar.moment) : bar.replaying ? "Replaying " + bar.clock(bar.moment) : "Live"
                color: bar.colors.ink; font.pixelSize: Look.px(13); font.weight: Font.Bold
            }
        }

        Item {
            id: track
            Layout.fillWidth: true
            Layout.minimumWidth: 160
            implicitHeight: 26
            property bool dragging: false
            property real dragged: 1
            // The mark under the pointer, if any, for its words and for a click that goes to its moment.
            property var near: null
            function shareAt(x) { return Math.max(0, Math.min(1, (x - 7) / Math.max(1, width - 14))) }
            function place(share) { return 7 + share * (width - 14) }
            function markAt(x, y) {
                if (!bar.known || y > 12) return null
                var marks = bar.timeline.markers, best = null, reach = 6
                for (var i = 0; i < marks.length; i++) {
                    var away = Math.abs(place(marks[i].share) - x)
                    if (away <= reach) { reach = away; best = marks[i] }
                }
                return best
            }
            // The end of the track is now: letting go there goes back to the live room.
            // A stretch being picked: where the drag started, 0 to 1.
            property real pickStart: -1
            function moment(share) { return bar.timeline.from + (bar.timeline.to - bar.timeline.from) * Math.min(1, Math.max(0, share)) }
            function ask(share) {
                if (bar.drill) { if (bar.known) bar.moved(bar.timeline.from + (bar.timeline.to - bar.timeline.from) * Math.min(1, Math.max(0, share))); return }
                bar.moved(share >= 0.997 || !bar.known ? 0 : bar.timeline.from + (bar.timeline.to - bar.timeline.from) * share)
            }

            // The rail: dim where nothing was recorded, violet from where the recording starts to the handle.
            Rectangle {
                x: 7; y: 15; width: parent.width - 14; height: 5; radius: 2.5
                color: bar.alpha(bar.colors.ink, 0.1)
            }
            Rectangle {
                readonly property real start: bar.known ? Math.min(bar.share, bar.timeline.recordedShare) : 1
                x: track.place(start); y: 15; height: 5; radius: 2.5
                width: Math.max(0, track.place(bar.share) - x)
                color: bar.colors.violet
            }
            // What happened along the way.
            Repeater {
                model: bar.known ? bar.timeline.markers : []
                Rectangle {
                    x: track.place(modelData.share) - 1.5; y: 2; width: 3; height: 8; radius: 1.5
                    color: Painter.tone(modelData.tone)
                    opacity: track.near === null || track.near.at === modelData.at ? 1 : 0.55
                }
            }
            // The stretch picked, amber over the rail, a little taller so it reads on the violet.
            Rectangle {
                objectName: "stretchBand"
                visible: bar.known && bar.pickTo > bar.pickFrom
                readonly property real a: bar.known ? Math.max(0, Math.min(1, (bar.pickFrom - bar.timeline.from) / (bar.timeline.to - bar.timeline.from))) : 0
                readonly property real b: bar.known ? Math.max(0, Math.min(1, (bar.pickTo - bar.timeline.from) / (bar.timeline.to - bar.timeline.from))) : 0
                x: track.place(a); y: 12; height: 11; radius: 3
                width: Math.max(2, track.place(b) - x)
                color: bar.alpha(bar.colors.amber, 0.45)
                border.color: bar.colors.amber; border.width: 1
            }
            Rectangle {
                visible: !bar.picking
                x: track.place(bar.share) - 7; y: 10.5; width: 14; height: 14; radius: 7
                color: bar.colors.violet
                border.color: bar.alpha(bar.colors.ink, track.dragging || area.containsMouse ? 0.7 : 0); border.width: 1.5
            }

            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: bar.picking ? Qt.IBeamCursor : Qt.PointingHandCursor
                onPressed: function (mouse) {
                    // Picking: the drag is the stretch, from where it started to where it is let go.
                    if (bar.picking) {
                        if (!bar.known) return
                        track.pickStart = track.shareAt(mouse.x)
                        bar.pickFrom = track.moment(track.pickStart); bar.pickTo = bar.pickFrom
                        return
                    }
                    var mark = track.markAt(mouse.x, mouse.y)
                    // A click on a mark goes to its moment; anywhere else takes the handle with it.
                    if (mark !== null) { bar.moved(mark.at); return }
                    track.dragged = track.shareAt(mouse.x)
                    track.dragging = true
                    follow.restart()
                }
                onPositionChanged: function (mouse) {
                    if (bar.picking && track.pickStart >= 0) {
                        var here = track.shareAt(mouse.x)
                        bar.pickFrom = track.moment(Math.min(here, track.pickStart)); bar.pickTo = track.moment(Math.max(here, track.pickStart))
                        return
                    }
                    if (track.dragging) { track.dragged = track.shareAt(mouse.x); return }
                    track.near = track.markAt(mouse.x, mouse.y)
                }
                onReleased: {
                    if (bar.picking && track.pickStart >= 0) {
                        track.pickStart = -1
                        // A click without a drag picks nothing; a stretch is at least a minute.
                        if (bar.pickTo - bar.pickFrom < 60) { bar.pickFrom = 0; bar.pickTo = 0; bar.picked(0, 0); return }
                        bar.picking = false
                        bar.picked(bar.pickFrom, bar.pickTo)
                        return
                    }
                    if (!track.dragging) return
                    follow.stop()
                    track.ask(track.dragged)
                    track.dragging = false
                }
                onExited: track.near = null
                ToolTip.visible: track.near !== null && !track.dragging
                ToolTip.text: track.near !== null ? track.near.text : ""
            }
            // While the handle is dragged the room follows it, a few times a second rather than at every move.
            Timer {
                id: follow
                interval: 180; repeat: true
                property real asked: -1
                onTriggered: if (track.dragging && asked !== track.dragged) { asked = track.dragged; track.ask(track.dragged) }
            }
        }

        }

        RowLayout {
        Layout.fillWidth: true
        spacing: 14
        Label {
            Layout.fillWidth: true
            // Under the track, from where it starts.
            Layout.leftMargin: 214 + 7
            Layout.alignment: Qt.AlignVCenter
            // One line, so the bar keeps one height and the track never moves up or down either.
            elide: Text.ElideRight; maximumLineCount: 1
            color: bar.colors.muted; font.pixelSize: Look.px(12)
            text: !bar.known || bar.timeline.recordedShare >= 1 ? "Nothing is recorded yet. The room is recorded while Tokenmeter runs."
                : bar.picking ? "Drag along the track over the stretch to look into: a slow afternoon, a nightly batch."
                : bar.replaying ? (bar.note !== "" ? bar.note : "The room as it was recorded.")
                : "Drag back to replay the last 24 hours. A mark is a queue forming, a machine slowing down or something going away."
        }

        // Picks a stretch of the track to look into, or clears the one picked.
        Rectangle {
            objectName: "pickStretchButton"
            visible: !bar.drill && bar.known && bar.timeline.recordedShare < 1
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: pickLabel.implicitWidth + 24; implicitHeight: 28; radius: 8
            color: bar.picking ? bar.colors.amber : pickArea.containsMouse ? bar.alpha(bar.colors.ink, 0.16) : bar.alpha(bar.colors.ink, 0.1)
            Label {
                id: pickLabel; anchors.centerIn: parent
                text: bar.picking ? "Cancel" : bar.pickTo > bar.pickFrom ? "Clear Stretch" : "Pick a Stretch"
                color: bar.picking ? "#0B111E" : bar.colors.ink; font.pixelSize: Look.px(12); font.weight: Font.DemiBold
            }
            MouseArea {
                id: pickArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (bar.picking) { bar.picking = false; return }
                    if (bar.pickTo > bar.pickFrom) { bar.pickFrom = 0; bar.pickTo = 0; bar.picked(0, 0); return }
                    bar.picking = true
                }
            }
            ToolTip.visible: pickArea.containsMouse && !bar.picking
            ToolTip.text: "Drag over a stretch of the last day to see where its requests and tasks spent their time"
        }
        // Keeps its place while the room is live, so the line is as tall live as replaying.
        Rectangle {
            opacity: bar.at > 0 && !bar.drill ? 1 : 0
            enabled: bar.at > 0 && !bar.drill
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: liveLabel.implicitWidth + 24; implicitHeight: 28; radius: 8
            color: liveArea.containsMouse ? Qt.lighter(bar.colors.blue, 1.12) : bar.colors.blue
            Label { id: liveLabel; anchors.centerIn: parent; text: "Back to live"; color: "#0B111E"; font.pixelSize: Look.px(12); font.weight: Font.DemiBold }
            MouseArea { id: liveArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: bar.moved(0) }
        }
        }
    }
}
