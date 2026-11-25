import QtQuick

// For Linux/tests/drill-screens.sh only (`--drill <id> --drill-check`): walks the drill's pages the way a player
// would (every drawer of the Machine Room opened in turn, then Sessions) and prints every figure the window offers
// to pin, one line "DRILL-ANCHORS [...]", then quits. The test compares them with the figures the drill rests on
// (GET /drill/check), so a change to the pages that hides one fails: the mystery has to stay solvable on screen.
Item {
    id: check
    property var app
    property var backend
    property var room       // RoomPage
    property var sessions   // function () returning SessionsPage, built on first use
    property var found: ({})
    property int step: -1
    property var drawers: []

    function walk(item) {
        if (!item || !item.visible) return
        var name = item.objectName || ""
        if (name.indexOf("anchor:") === 0) found[name.slice(7)] = true
        if (name.indexOf("waitPart_") === 0) found["waitPart." + name.slice(9)] = true
        var children = item.children || []
        for (var i = 0; i < children.length; i++) walk(children[i])
        if (item.contentItem && item.contentItem !== item) walk(item.contentItem)
    }

    Timer {
        id: tick
        interval: 700; repeat: true
        running: check.backend !== null && check.backend !== undefined && check.backend.drill !== null
        onTriggered: {
            if (check.step === -1) {
                if (!check.room || check.room.drawers.length === 0) return
                check.drawers = check.room.drawers.map(function (d) { return d.id })
                check.step = 0
                check.room.opened = check.drawers[0]
                return
            }
            if (check.step < check.drawers.length) {
                check.walk(check.app.contentItem)
                check.step += 1
                if (check.step < check.drawers.length) check.room.opened = check.drawers[check.step]
                else { check.room.opened = ""; check.app.current = "sessions" }
                return
            }
            var page = check.sessions()
            if (!page || !page.story) return
            check.walk(check.app.contentItem)
            if (page.story.calls.some(function (c) { return c.firstToken !== undefined && c.firstToken !== null })) check.found["call.firstToken"] = true
            if (page.story.calls.length > 0) check.found["call.seconds"] = true
            console.log("DRILL-ANCHORS " + JSON.stringify(Object.keys(check.found).sort()))
            running = false
            Qt.quit()
        }
    }
}
