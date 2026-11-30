import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Gizmo in the corner of a page: the Machine Room android in the outfit picked on his page, drawn once and again
// only when something changes (his mood, his outfit, what he says), never on a timer. When a page opens he may
// speak up with the one thing worth knowing there (the service decides, see App/GizmoGuide.swift): as one line
// above the page (GizmoLine, which main.qml puts over the pages), so what he says by himself never covers a figure.
// "Show Me" scrolls to the figure it is about and points at it with a laser. Clicking him, or More on the line,
// opens his bubble with the rest; clicking him reads his notes without waiting for a page to open; in Quiet the
// count on him says how many there are.
//
// Figures are found by an objectName of "figure:<id>" anywhere under `area` (the ids of App/GizmoGlossary.swift).
//
// A first visit offers the page's tour: three figures pointed at and explained in turn ("Take the Tour"), taken
// once a page; the service counts its stops as explained, toward the Tour Guide title.
//
// Ask Gizmo (off until switched on in Settings): a question in your own words about the page, answered by a model
// on this machine's servers from what he knows about the page (App/GizmoAsk.swift); read again every second and a
// half only while the answer is being written.
//
// On an empty page (EmptyState's own Gizmo says what would fill it) he stays out of the corner.
//
// Explain mode (the ? key, Explain This Page in the palette, or a click on him with nothing to say): he stays in
// his corner and says what the figure under the pointer is, from the glossary read once, with what his notes say
// about it now, and the laser stays on it. Nothing runs while the pointer is still; a move is looked at once per
// tenth of a second at most, against the page's figures gathered when the mode starts. Esc ends it.
Item {
    id: dock
    property Backend backend
    // The page showing, as main.qml names it, and the item holding the pages.
    property string page
    property Item area
    property bool windowShown: true
    readonly property var room: Format.room
    readonly property var tones: Format.darkTones
    // Pages Gizmo stands on (App/GizmoGuide.swift `pages`).
    readonly property var pages: ["monitor", "insights", "usage", "performance", "sessions", "lab", "agents", "mesh", "settings", "engines"]
    readonly property bool standsHere: pages.indexOf(page) >= 0 && backend !== null && backend.drill === null

    property var answer: null
    // The bubble: the note shown and its place in the page's notes, or a line of his own.
    property var note: null
    property int index: 0
    property string line: ""
    // The note came by itself when the page opened: it shows as the line above the page until asked for more.
    property bool brief: false
    readonly property bool lineShown: visible && brief && note !== null && !explaining && !touring && !asking && reply === null
    // The pages move by the line's height when it comes or goes: a ring showing follows its figure.
    onLineShownChanged: if (laser.visible && laser.target) Qt.callLater(function () { if (laser.target) laser.show(laser.target, true) })
    readonly property bool talking: note !== null || line !== "" || explaining || touring || asking || reply !== null

    // Ask Gizmo: the question field showing, and the answer being written or written.
    property bool asking: false
    property var reply: null
    // The page shows its empty card, which has a Gizmo of its own.
    property bool emptyPage: false

    // The page's tour, and the stop showing.
    property bool touring: false
    property int stop: 0
    readonly property var tour: answer && answer.tour ? answer.tour : []

    // Explain mode, the figure under the pointer and what it is.
    property bool explaining: false
    property var glossary: null
    property var explained: null
    property var spotted: null
    property var told: ({})

    // Off keeps him off the pages, but ? still brings him to explain.
    visible: standsHere && answer !== null && (answer.shown || explaining) && !emptyPage
    width: 60; height: 74

    function notesPath() { return backend.mock ? "/gizmo/notes/" + page : "/gizmo/notes?page=" + page }

    // A page opened: the service says whether he pops up, and remembers that he did.
    function opened() {
        explain(false)
        touring = false
        close()
        makeRoom()
        emptyPage = false
        emptyCheck.restart()
        if (!standsHere || !windowShown) return
        if (backend.mock) {
            backend.get(notesPath(), function (got) {
                answer = got
                if (got && got.pop) say(got.pop, true)
                // `--gizmo-tour` (tests) takes the tour at once, a stop every second and a half.
                if (got && Qt.application.arguments.indexOf("--gizmo-tour") >= 0) Qt.callLater(dock.startTour)
            })
            return
        }
        backend.send("POST", "/gizmo/guide", { page: page }, function (error, got) {
            if (!got) return
            answer = got
            if (got.pop) say(got.pop, true)
        })
    }
    onPageChanged: opened()
    onWindowShownChanged: if (windowShown && answer === null) opened()
    Component.onCompleted: opened()
    // The count in Quiet and his mood follow the page while it stays open: one small read a minute.
    Timer {
        interval: 60000; repeat: true; running: dock.visible && dock.windowShown && !dock.talking
        onTriggered: { dock.lookEmpty(); dock.backend.get(dock.notesPath(), function (got) { if (got) dock.answer = got }) }
    }

    // `popped`: he spoke up by himself, so it is the line above the page and not the bubble.
    function say(found, popped) {
        brief = popped === true
        var notes = answer ? answer.notes : []
        var at = -1
        for (var i = 0; i < notes.length; i++) if (notes[i].key === found.key) at = i
        index = Math.max(0, at)
        note = found
        line = ""
        avatar.reaction = Date.now()
        // `--gizmo-point` (screenshots, tests) shows the laser at once.
        if (Qt.application.arguments.indexOf("--gizmo-point") >= 0 && found.figure) pointSoon.restart()
    }
    Timer { id: pointSoon; interval: 2500; onTriggered: if (dock.note && dock.note.figure) dock.pointAt(dock.note.figure) }
    function close() { note = null; line = ""; brief = false; asking = false; reply = null; laser.clear() }
    // The × of the line or the bubble. Waving a note away counts: three of a kind and that kind stays quiet for a week.
    function dismiss() {
        if (note && note.kind !== "smallTalk" && note.kind !== "firstVisit") tell("dismiss", note.kind)
        close()
    }

    // MARK: Ask Gizmo

    function ask(question) {
        question = (question || "").trim()
        if (question === "") return
        asking = false
        reply = { status: "working", question: question, text: "", model: "" }
        backend.send("POST", "/gizmo/ask", { page: page, question: question }, function (error, got) {
            if (error) { reply = { status: "failed", question: question, text: error, model: "" }; return }
            reply = got
            if (got && got.status === "working") readReply.restart()
        })
    }
    Timer {
        id: readReply
        interval: 1500
        onTriggered: dock.backend.get("/gizmo/ask", function (got) {
            if (!got || dock.reply === null) return
            dock.reply = got
            if (got.status === "working") readReply.restart()
        })
    }

    // An empty page's card (EmptyState with `big`) has its own Gizmo.
    function lookEmpty() {
        if (!area || area.currentIndex === undefined) { emptyPage = false; return }
        function walk(item, depth) {
            if (!item || !item.visible || depth > 14) return false
            if (item.gizmoStands === true) return true
            var kids = item.children || []
            for (var i = 0; i < kids.length; i++) if (walk(kids[i], depth + 1)) return true
            return false
        }
        emptyPage = walk(area.children[area.currentIndex], 0)
    }
    Timer { id: emptyCheck; interval: 1200; onTriggered: dock.lookEmpty() }
    // A click on him: his notes from the first, or Explain mode when there are none.
    function clicked() {
        if (explaining) { explain(false); return }
        // The line is showing: a click on him opens the bubble with the rest.
        if (lineShown) { brief = false; return }
        if (talking) { close(); return }
        var notes = answer ? answer.notes : []
        if (notes.length > 0) say(notes[0])
        // With Ask Gizmo on, the choices: ask, explain, or the tour.
        else if (answer && answer.ask) line = "Nothing new on this page. Ask me about it, or press ? and point at anything."
        else explain(true)
    }

    // MARK: Tour

    function startTour() {
        if (tour.length === 0) return
        explain(false)
        close()
        touring = true
        showStop(0)
    }
    function showStop(at) {
        stop = at
        note = null; line = ""
        pointAt(tour[at].figure)
        // pointAt says so when the figure isn't on the page; the tour goes on regardless.
        line = ""
        avatar.reaction = Date.now()
        if (Qt.application.arguments.indexOf("--gizmo-tour") >= 0) {
            console.log("GIZMO-TOUR " + page + " " + tour[at].figure + " " + (find(area, tour[at].figure) ? "found" : "missing"))
            tourStep.restart()
        }
    }
    Timer { id: tourStep; interval: 1500; onTriggered: if (dock.touring) dock.nextStop() }
    function nextStop() {
        if (stop + 1 < tour.length) { showStop(stop + 1); return }
        endTour(true)
    }
    // Taken to the end, or turned down: either way it isn't offered again on this page.
    function endTour(taken) {
        touring = false
        tell(taken ? "tour" : "tourSkip", page)
        close()
        if (taken) line = "That's the tour. Press ? any time and point at anything else."
    }

    // MARK: Explain mode

    function explain(on) {
        if (on === explaining) return
        if (on && !standsHere) return
        if (on) touring = false
        explaining = on
        if (Qt.application.arguments.indexOf("--gizmo-point") >= 0) console.log("GIZMO-EXPLAIN " + (on ? "on" : "off"))
        explained = null
        spotted = null
        figures = []
        laser.clear()
        if (!on) { follow([]); return }
        note = null; line = ""
        avatar.reaction = Date.now()
        if (glossary === null) backend.get("/gizmo/glossary", function (got) { if (got) glossary = got })
        gather()
    }
    // The page's figures, gathered when Explain mode starts and again after the page scrolls (a list makes its rows
    // as they come into view): a move then only checks these.
    property var figures: []
    function gather() {
        var found = [], scrollers = []
        function walk(item) {
            if (!item || !item.visible) return
            if ((item.objectName || "").indexOf("figure:") === 0 && item.width > 0) found.push(item)
            if (scrolls(item)) scrollers.push(item)
            var kids = item.children || []
            for (var i = 0; i < kids.length; i++) walk(kids[i])
        }
        if (area && area.currentIndex !== undefined) walk(area.children[area.currentIndex])
        figures = found
        follow(scrollers)
    }
    // A Flickable (a ListView or a ScrollView's inside too): what moves the figures under a still pointer.
    function scrolls(item) {
        return item.contentY !== undefined && item.contentX !== undefined && item.contentItem !== undefined && item.flicking !== undefined
    }

    // The page scrolled (wheel, drag or keys): the figures moved under the pointer though it didn't move, so he looks
    // again where it is and the ring follows its figure. Checked once a tenth of a second at most while scrolling.
    property var followed: []
    function follow(list) {
        for (var i = 0; i < followed.length; i++) {
            var old = followed[i]
            if (!old) continue
            try { old.contentYChanged.disconnect(dock.scrolled); old.contentXChanged.disconnect(dock.scrolled) } catch (e) {}
        }
        for (var j = 0; j < list.length; j++) {
            list[j].contentYChanged.connect(dock.scrolled)
            list[j].contentXChanged.connect(dock.scrolled)
        }
        followed = list
    }
    // The flickables above a figure the laser is on, so it follows them while it shows outside Explain mode.
    function followAbove(target) {
        var list = []
        for (var p = target ? target.parent : null; p; p = p.parent) if (scrolls(p)) list.push(p)
        follow(list)
    }
    function scrolled() { if (!rescan.running) rescan.start() }
    Timer {
        id: rescan
        interval: 100
        onTriggered: {
            if (dock.explaining) {
                dock.gather()
                // Another figure may be under the pointer now, or the same one somewhere else.
                if (pointer.hovered) dock.look(pointer.point.position.x, pointer.point.position.y, true)
                else { dock.spotted = null; dock.explained = null; laser.clear() }
            } else if (laser.visible && laser.target) {
                laser.show(laser.target, true)
            }
        }
    }

    // Whether a point of the page area (watcher's coordinates) falls inside `item`.
    function holds(item, x, y) {
        var at = item.mapFromItem(watcher, x, y)
        return at.x >= 0 && at.y >= 0 && at.x <= item.width && at.y <= item.height
    }
    // Whether a point is where `item` can be seen: inside every flickable or clipping item above it, so a figure
    // scrolled out of view (under a header, past the list's edge) isn't found where it no longer shows.
    function seenAt(item, x, y) {
        for (var p = item.parent; p && p !== area; p = p.parent) {
            if ((p.clip || scrolls(p)) && !holds(p, x, y)) return false
        }
        return true
    }
    // The smallest figure under a point of the page area, so a tile wins over the card it sits in.
    function figureAt(x, y) {
        var best = null, bestSize = 0
        for (var i = 0; i < figures.length; i++) {
            var item = figures[i]
            if (!item || !item.visible || !item.parent) continue
            if (!holds(item, x, y) || !seenAt(item, x, y)) continue
            var size = item.width * item.height
            if (best === null || size < bestSize) { best = item; bestSize = size }
        }
        return best
    }
    function entry(id) {
        var base = id.split(":")[0]
        var list = glossary || []
        for (var i = 0; i < list.length; i++) if (list[i].id === base) return list[i]
        return null
    }
    // What his notes on this page say about the figure now.
    function nowAbout(id) {
        var base = id.split(":")[0], said = []
        var notes = answer ? answer.notes : []
        for (var i = 0; i < notes.length; i++) if (notes[i].figure && notes[i].figure.split(":")[0] === base) said.push(notes[i].text)
        return said
    }
    // `moved`: the page scrolled, so the ring goes where the figure is now.
    function look(x, y, moved) {
        if (!explaining) return
        var item = figureAt(x, y)
        if (item === spotted) { if (moved && item) laser.show(item, true); return }
        spotted = item
        if (!item) { explained = null; laser.clear(); return }
        var id = item.objectName.slice("figure:".length)
        var what = entry(id)
        explained = what ? { id: id, title: what.title, what: what.what, now: nowAbout(id) } : null
        if (Qt.application.arguments.indexOf("--gizmo-point") >= 0) console.log("GIZMO-EXPLAIN " + id + " " + (what ? what.title : "unknown"))
        laser.show(item)
        // Remembered for his Tour Guide title (once a figure per run of the window).
        var base = id.split(":")[0]
        if (what && !told[base]) { told[base] = true; tell("explained", base) }
    }
    // A figure the palette found: its page, scrolled to, pointed at and explained.
    property string wanted: ""
    property int tries: 0
    function showFigure(id) { wanted = id; tries = 0; seek.restart() }
    Timer {
        id: seek
        interval: 400
        onTriggered: {
            if (!dock.wanted) return
            if (dock.glossary === null) dock.backend.get("/gizmo/glossary", function (got) { if (got) dock.glossary = got })
            var target = dock.find(dock.area, dock.wanted)
            if (!target || dock.glossary === null) {
                if (++dock.tries < 8) { restart(); return }
            }
            var id = dock.wanted
            dock.wanted = ""
            dock.close()
            dock.pointAt(id)
            var what = dock.entry(id)
            if (target && what) { dock.note = null; dock.line = what.title + ": " + what.what }
        }
    }
    function next() {
        var notes = answer ? answer.notes : []
        if (notes.length === 0) return
        say(notes[(index + 1) % notes.length])
    }
    function tell(action, value, after) {
        if (backend.mock) { if (after) after(); return }
        backend.send("POST", "/gizmo", { action: action, value: value }, function () { if (after) after() })
    }

    // The page scrolls a little further at the bottom, so nothing ends up stuck under him.
    function makeRoom() {
        if (!standsHere || !area || area.currentIndex === undefined) return
        var slot = area.children[area.currentIndex]
        var item = slot ? slot.item || slot : null
        for (var depth = 0; item && depth < 3; depth++) {
            if (item.contentY !== undefined && item.bottomMargin !== undefined) {
                if (item.bottomMargin < dock.height + 16) item.bottomMargin = dock.height + 16
                return
            }
            item = item.children && item.children.length > 0 ? item.children[0] : null
        }
    }
    Connections {
        target: dock.area
        function onCurrentIndexChanged() { Qt.callLater(dock.makeRoom) }
    }

    // MARK: Pointing

    // The figure with `id` under `item`, visible: an objectName of "figure:<id>", or of "figure:<id>:<subject>" for
    // one of several (a server card by its model). An id with a subject finds that one, else the first of its kind.
    function find(item, id) {
        return id.indexOf(":") > 0 ? (lookFor(item, id, true) || lookFor(item, id.split(":")[0], false)) : lookFor(item, id, false)
    }
    function lookFor(item, id, exact) {
        if (!item) return null
        var name = item.objectName || ""
        if ((name === "figure:" + id || (!exact && name.indexOf("figure:" + id + ":") === 0)) && item.visible && item.width > 0) return item
        var kids = item.children || []
        for (var i = 0; i < kids.length; i++) {
            if (!kids[i].visible) continue
            var found = lookFor(kids[i], id, exact)
            if (found) return found
        }
        return null
    }
    // Scrolls the page so the figure shows, then points at it.
    function pointAt(id) {
        var target = find(area, id)
        if (Qt.application.arguments.indexOf("--gizmo-point") >= 0) console.log("GIZMO-POINT " + page + " " + id + " " + (target ? "found" : "missing"))
        if (!target) { line = "That figure isn't on the page right now."; note = null; return }
        for (var p = target.parent; p; p = p.parent) {
            if (p.contentY !== undefined && p.contentHeight !== undefined && p.height !== undefined && p.contentHeight > p.height) {
                var inside = target.mapToItem(p.contentItem, 0, 0)
                if (inside.y < p.contentY || inside.y + target.height > p.contentY + p.height) {
                    p.contentY = Math.max(0, Math.min(p.contentHeight - p.height, inside.y - 40))
                }
                break
            }
        }
        Qt.callLater(function () { laser.show(target) })
    }

    // Where the pointer is over the pages, only while explaining. It takes no clicks: the page works as usual.
    Item {
        id: watcher
        parent: dock.parent
        anchors.fill: parent
        z: 3
        HoverHandler {
            id: pointer
            enabled: dock.explaining
            onPointChanged: if (!throttle.running) throttle.start()
        }
        Timer {
            id: throttle
            interval: 100
            onTriggered: dock.look(pointer.point.position.x, pointer.point.position.y)
        }
    }
    Connections {
        target: dock.area
        enabled: dock.explaining
        function onCurrentIndexChanged() { dock.explain(false) }
    }

    // The laser and the ring: drawn once on the page area, not animated, gone after a few seconds.
    Item {
        id: laser
        parent: dock.parent
        anchors.fill: parent
        z: 4
        enabled: false
        visible: false
        property rect spot: Qt.rect(0, 0, 0, 0)
        property point hand: Qt.point(0, 0)
        // The figure the ring is on, to follow it when the page scrolls.
        property var target: null
        // `again`: the page scrolled under it; the fade keeps its time.
        function show(target, again) {
            if (!target || !target.parent) { clear(); return }
            laser.target = target
            if (!dock.explaining) dock.followAbove(target)
            var corner = target.mapToItem(laser, 0, 0)
            spot = Qt.rect(corner.x - 4, corner.y - 4, target.width + 8, target.height + 8)
            if (Qt.application.arguments.indexOf("--gizmo-point") >= 0) console.log("GIZMO-RING " + target.objectName + " " + Math.round(corner.y))
            var h = dock.mapToItem(laser, dock.width * 0.22, dock.height * 0.5)
            hand = Qt.point(h.x, h.y)
            visible = true
            beam.requestPaint()
            if (dock.explaining || dock.touring) fade.stop(); else if (!again) fade.restart()
        }
        function clear() { visible = false; target = null; fade.stop() }
        Timer { id: fade; interval: 6000; onTriggered: laser.visible = false }
        Rectangle {
            x: laser.spot.x; y: laser.spot.y; width: laser.spot.width; height: laser.spot.height
            radius: 12; color: "transparent"
            border.color: dock.tones.violet; border.width: 3
        }
        Canvas {
            id: beam
            anchors.fill: parent
            onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                var s = laser.spot, h = laser.hand
                // To the nearest point of the ring's edge.
                var tx = Math.max(s.x, Math.min(s.x + s.width, h.x)), ty = Math.max(s.y, Math.min(s.y + s.height, h.y))
                ctx.strokeStyle = dock.tones.violet
                ctx.lineWidth = 2.5
                ctx.setLineDash([6, 5])
                ctx.beginPath(); ctx.moveTo(h.x, h.y); ctx.lineTo(tx, ty); ctx.stroke()
                ctx.setLineDash([])
                ctx.fillStyle = dock.tones.violet
                ctx.beginPath(); ctx.arc(tx, ty, 5, 0, Math.PI * 2); ctx.fill()
            }
        }
    }

    // MARK: Gizmo

    GizmoAvatar {
        id: avatar
        objectName: "gizmoDock"
        anchors.fill: parent
        animated: false
        stage: dock.answer ? dock.answer.stage : 0
        mood: dock.answer ? dock.answer.mood : "content"
        accessories: dock.answer ? dock.answer.wearing : []
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: dock.clicked()
        }
        ToolTip.visible: hover.hovered && !dock.talking
        ToolTip.text: "Gizmo: click for what's worth knowing here. Press ? to have him explain any figure."
        HoverHandler { id: hover }
    }
    // Quiet's count: there is something to hear.
    Rectangle {
        objectName: "gizmoBadge"
        visible: dock.answer !== null && dock.answer.presence === "quiet" && dock.answer.badge > 0 && !dock.talking
        anchors { right: parent.right; top: parent.top; rightMargin: 4 }
        width: Math.max(18, count.implicitWidth + 10); height: 18; radius: 9
        color: dock.tones.amber
        Label { id: count; anchors.centerIn: parent; text: dock.answer ? String(dock.answer.badge) : ""; color: "#111111"; font.pixelSize: Look.px(10); font.weight: Font.Bold }
    }

    // The bubble, up and to the left of him.
    Rectangle {
        id: bubble
        objectName: "gizmoBubble"
        visible: dock.talking && !dock.lineShown
        width: 320
        height: words.implicitHeight + 22
        x: dock.width - width + 10
        y: -height - 8
        radius: 12
        color: "#F2F4FB"
        border.color: "#C5CCE0"
        readonly property color ink: "#121829"

        ColumnLayout {
            id: words
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 6
            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    text: "GIZMO" + (dock.explaining ? " · EXPLAINING" : dock.touring ? " · TOUR · " + (dock.stop + 1) + " OF " + dock.tour.length
                                     : dock.note && dock.answer ? " · " + (dock.answer.page || "").toUpperCase() : "")
                    color: "#6A55D8"; font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 1
                }
                Label {
                    visible: !dock.explaining && !dock.touring && dock.note !== null && dock.answer !== null && dock.answer.notes.length > 1
                    text: dock.answer ? (dock.index + 1) + " of " + dock.answer.notes.length : ""
                    color: "#6A55D8"; font.pixelSize: Look.px(10); font.weight: Font.Bold
                }
            }
            Label {
                objectName: "gizmoSays"
                Layout.fillWidth: true; wrapMode: Text.Wrap
                textFormat: Text.StyledText
                color: bubble.ink; font.pixelSize: Look.px(13)
                visible: !dock.asking
                text: dock.reply !== null
                      ? "<b>" + Format.escape(dock.reply.question) + "</b><br>"
                        + (dock.reply.status === "working" ? "<i>Thinking it over" + (dock.reply.model ? " with " + Format.escape(dock.reply.model) : "") + "…</i>"
                           : Format.escape(dock.reply.text) + (dock.reply.status === "done" && dock.reply.model ? "<br><i>" + Format.escape(dock.reply.model) + "'s words, from what I know about this page.</i>" : ""))
                      : dock.touring && dock.stop < dock.tour.length
                      ? "<b>" + Format.escape(dock.tour[dock.stop].title) + "</b><br>" + Format.escape(dock.tour[dock.stop].text)
                      : dock.explaining
                      ? (dock.explained
                         ? "<b>" + Format.escape(dock.explained.title) + "</b><br>" + Format.escape(dock.explained.what)
                           + dock.explained.now.map(function (said) { return "<br><br><b>Right now:</b> " + Format.escape(said) }).join("")
                         : "Point at any figure on the page and I'll tell you what it is. Esc when you're done.")
                      : dock.note ? "<b>" + Format.escape(dock.note.text) + "</b>" + (dock.note.flourish ? " <i>" + Format.escape(dock.note.flourish) + "</i>" : "")
                      : Format.escape(dock.line)
            }
            TextField {
                id: question
                objectName: "gizmoQuestion"
                Layout.fillWidth: true
                visible: dock.asking
                placeholderText: "Ask about this page…"
                maximumLength: 300
                font.pixelSize: Look.px(12)
                color: bubble.ink
                background: Rectangle { radius: 6; color: "#ffffff"; border.color: "#C5CCE0" }
                onAccepted: dock.ask(text)
                onVisibleChanged: if (visible) { text = ""; forceActiveFocus() }
                Keys.onEscapePressed: dock.asking = false
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                component Act: Button {
                    property bool primary: false
                    font.pixelSize: Look.px(11)
                    topPadding: 3; bottomPadding: 3; leftPadding: 8; rightPadding: 8
                    contentItem: Label { text: parent.text; font: parent.font; color: parent.primary ? "#ffffff" : "#263049" }
                    background: Rectangle { radius: 6; color: parent.primary ? "#6A55D8" : "#ffffff"; border.color: parent.primary ? "#6A55D8" : "#C5CCE0" }
                }
                Act {
                    objectName: "gizmoShowMe"
                    text: "Show Me"; primary: true
                    visible: dock.note !== null && !!dock.note.figure
                    onClicked: dock.pointAt(dock.note.figure)
                }
                Act {
                    text: "Next"
                    visible: dock.note !== null && dock.answer !== null && dock.answer.notes.length > 1
                    onClicked: dock.next()
                }
                Act {
                    text: "Ask"
                    primary: true
                    visible: dock.asking
                    onClicked: dock.ask(question.text)
                }
                Act {
                    objectName: "gizmoAsk"
                    text: dock.reply !== null ? "Ask Again" : "Ask…"
                    visible: !dock.asking && !dock.touring && !dock.explaining && dock.answer !== null && dock.answer.ask === true
                             && (dock.reply === null || dock.reply.status !== "working")
                    onClicked: { dock.note = null; dock.line = ""; dock.reply = null; dock.asking = true }
                }
                Act {
                    objectName: "gizmoTourNext"
                    text: dock.stop + 1 < dock.tour.length ? "Next" : "Done"
                    primary: true
                    visible: dock.touring
                    onClicked: dock.nextStop()
                }
                Act {
                    text: "Skip Tour"
                    visible: dock.touring
                    onClicked: dock.endTour(false)
                }
                Act {
                    objectName: "gizmoTour"
                    text: "Take the Tour"
                    primary: true
                    visible: !dock.touring && !dock.explaining && !dock.asking && dock.reply === null && dock.tour.length > 0 && dock.answer !== null && !dock.answer.toured
                             && (dock.note === null || dock.note.kind === "firstVisit")
                    onClicked: dock.startTour()
                }
                Act {
                    objectName: "gizmoExplain"
                    text: dock.explaining ? "Stop Explaining" : "Explain This Page"
                    primary: dock.explaining
                    visible: !dock.touring && !dock.asking && dock.reply === null && (dock.explaining || dock.note === null)
                    onClicked: dock.explain(!dock.explaining)
                }
                Act {
                    text: "Not on This Page"
                    visible: dock.note !== null
                    onClicked: { var page = dock.page; dock.close(); dock.tell("mutePage", page, function () { dock.opened() }) }
                }
                Act {
                    text: "Quiet Until Tomorrow"
                    visible: dock.note !== null
                    onClicked: { dock.close(); dock.tell("snooze", "") }
                }
                Act {
                    objectName: "gizmoClose"
                    text: "×"
                    visible: !dock.explaining && !dock.touring
                    onClicked: dock.dismiss()
                }
            }
        }
    }
}
