import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Gizmo: today's stars, the level, missions, the streak and achievements, with Gizmo's commentary. The rewards
// and what Gizmo says are worked out by the service (`GET /gizmo`), with the same code as the Mac app; this
// page draws Gizmo and lays the cards out.
Flickable {
    id: page
    property Backend backend
    // Whether this page is the one showing. Gizmo says something new each time it opens.
    property bool active: false
    // The service's answer; null until it comes.
    property var gizmo: null

    function tell(action, value) {
        backend.send("POST", "/gizmo", { action: action, value: value === undefined ? "" : value }, function (error, answer) {
            if (answer) page.gizmo = answer
        })
    }
    function load() { backend.get("/gizmo", function (answer) { page.gizmo = answer }) }
    // Whether the service has been told the page is open, so it is told once each time.
    property bool told: false
    function follow() {
        if (active === told) return
        told = active
        if (backend.mock) { if (active) load() }
        else tell(active ? "open" : "close")
    }
    onActiveChanged: { follow(); if (active && backend.drills.length === 0) backend.loadDrills() }
    Component.onCompleted: { follow(); if (!backend.mock) backend.loadDrills() }
    Timer { interval: 5000; running: page.active; repeat: true; onTriggered: page.load() }

    readonly property var colors: Format.gizmo
    readonly property color purple: Format.gizmo.purple
    function kindColor(kind) {
        return kind === "trophy" ? colors.gold : kind === "streak" ? colors.orange : kind === "level" ? colors.purple : colors.blue
    }
    function kindGlyph(kind) { return kind === "trophy" ? "★" : kind === "streak" ? "▲" : kind === "level" ? "◆" : "✦" }
    function faint(alpha) { return Qt.rgba(palette.text.r, palette.text.g, palette.text.b, alpha) }

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1100, width - 48)

    // A word in a tinted capsule.
    component Chip: Rectangle {
        property string text
        property color tint: page.colors.purple
        // On a light window the star colours are too pale to read as text, so the word is darkened.
        property bool onDark: palette.window.hslLightness < 0.5
        implicitWidth: chipLabel.implicitWidth + 24; implicitHeight: chipLabel.implicitHeight + 8
        radius: height / 2
        color: Qt.rgba(tint.r, tint.g, tint.b, 0.18)
        Label { id: chipLabel; anchors.centerIn: parent; text: parent.text; color: parent.onDark ? parent.tint : Qt.darker(parent.tint, 1.7); font.weight: Font.DemiBold; font.pixelSize: Look.px(12) }
    }

    component Bar: Rectangle {
        id: bar
        property real fraction: 0
        property color tint: page.colors.purple
        // As in Meter: the share glides, not the width, and only once the bar has its first value.
        property real shown: Math.max(0, Math.min(1, fraction))
        property bool ready: false
        Behavior on shown { enabled: bar.ready; NumberAnimation { duration: 250 } }
        Component.onCompleted: ready = true
        height: 6; radius: 3
        color: page.faint(0.12)
        Rectangle {
            width: bar.shown * parent.width; height: parent.height; radius: 3; color: parent.tint
        }
    }

    // An award, or something still locked: a glyph, a title over a line of detail, and a badge.
    component AwardRow: RowLayout {
        property string glyph
        property color tint
        property string title
        property string detail
        property string badge
        property color badgeTint
        property bool locked: false
        spacing: 10
        Label { text: glyph; color: locked ? page.faint(0.5) : tint; font.pixelSize: Look.px(16); Layout.preferredWidth: 22; horizontalAlignment: Text.AlignHCenter }
        Column {
            Layout.fillWidth: true
            spacing: 2
            Label { text: title; width: parent.width; elide: Text.ElideRight; opacity: locked ? 0.6 : 1 }
            Label { text: detail; width: parent.width; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight; font.pixelSize: Look.px(11); opacity: locked ? 0.4 : 0.6 }
        }
        Chip { text: badge; tint: locked ? page.faint(0.6) : badgeTint }
    }

    ColumnLayout {
        id: column
        x: (page.width - width) / 2; y: 24
        width: page.columnWidth
        spacing: 18

        Card {
            Layout.fillWidth: true
            visible: page.gizmo === null
            Label {
                width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                topPadding: 18; bottomPadding: 18
                text: backend.connected ? "Waking Gizmo…" : "The Tokenmeter service isn't running, and Gizmo lives there."
            }
        }

        // The hero card: Gizmo, what it says, and how it feels about today.
        Rectangle {
            Layout.fillWidth: true
            visible: page.gizmo !== null
            implicitHeight: Math.max(avatar.height, heroText.implicitHeight) + 48
            radius: 16
            color: page.colors.night
            GizmoAvatar {
                id: avatar
                x: 28; anchors.verticalCenter: parent.verticalCenter
                width: 136; height: 136
                stage: page.gizmo ? page.gizmo.stage : 0
                mood: page.gizmo ? page.gizmo.mood : "bored"
                accessories: page.gizmo ? page.gizmo.wearing : []
                reaction: page.gizmo ? page.gizmo.spokeAt : 0
                animated: page.active
            }
            Column {
                id: heroText
                anchors { left: avatar.right; leftMargin: 20; right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter }
                spacing: 10
                Flow {
                    width: parent.width; spacing: 12
                    Label { id: name; text: "GIZMO"; color: "white"; font.pixelSize: Look.px(28); font.weight: Font.Black; font.letterSpacing: 1 }
                    Label { text: page.gizmo ? page.gizmo.heroDetail : ""; color: Qt.rgba(1, 1, 1, 0.7); height: name.height; verticalAlignment: Text.AlignBottom; bottomPadding: 5 }
                    // A picture of Gizmo's day (input and output today, lifetime), to post.
                    ShareButton { visible: page.gizmo !== null && page.backend.drill === null; y: (name.height - height) / 2; onClicked: page.backend.share("gizmo", {}) }
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap
                    text: page.gizmo ? "“" + page.gizmo.speech + "”" : ""
                    color: Qt.rgba(1, 1, 1, 0.92); font.pixelSize: Look.px(18)
                }
                Flow {
                    width: parent.width; spacing: 8
                    Chip { onDark: true; text: page.gizmo ? page.gizmo.humorTitle : ""; tint: page.colors.purple }
                    Chip {
                        onDark: true
                        text: page.gizmo ? page.gizmo.moodTitle : ""
                        tint: !page.gizmo || page.gizmo.mood === "bored" ? Qt.rgba(1, 1, 1, 0.7) : page.gizmo.mood === "content" ? Format.darkTones.green
                            : page.gizmo.mood === "busy" ? Format.darkTones.violet : page.gizmo.mood === "concerned" ? Format.darkTones.amber : Format.darkTones.red
                    }
                    Chip { onDark: true; text: page.gizmo ? page.gizmo.stars : ""; tint: page.colors.gold }
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.gizmo !== null && page.gizmo.newAwards.length > 0
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    Label { text: page.gizmo ? page.gizmo.newAwardsTitle : ""; font.bold: true; Layout.fillWidth: true }
                    Button { text: "Nice"; onClicked: page.tell("seen") }
                }
                Repeater {
                    model: page.gizmo ? page.gizmo.newAwards : []
                    AwardRow {
                        width: parent.width
                        glyph: page.kindGlyph(modelData.kind); tint: page.kindColor(modelData.kind)
                        title: modelData.title; detail: modelData.detail
                        badge: "New"; badgeTint: page.colors.gold
                    }
                }
                Label { text: page.gizmo ? "And " + page.gizmo.moreNewAwards + " more." : ""; visible: page.gizmo !== null && page.gizmo.moreNewAwards > 0; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
            }
        }

        // Gizmo's incident drills (App/Drills.swift): a slow agent task recorded on made-up machines and a minute to
        // say where its time went. They need no hardware, and nothing of them reaches your own figures.
        Card {
            objectName: "drillsCard"
            Layout.fillWidth: true
            visible: page.backend.drills.length > 0
            accent: Format.darkTones.violet
            Column {
                width: parent.width; spacing: 10
                Row {
                    spacing: 8
                    Label { text: "Incident Drills"; font.bold: true }
                    Label {
                        visible: page.backend.investigator
                        text: "Investigator · Magnifying Glass unlocked"
                        color: Format.darkTones.violet; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                    }
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    text: "A slow agent task, recorded on made-up machines. Find out in about a minute whether the time went to the model, a tool, or somewhere Tokenmeter couldn't see, and pin the figure that proves it. No hardware needed; nothing here touches your own figures."
                }
                Repeater {
                    model: page.backend.drills
                    RowLayout {
                        width: parent.width; spacing: 10
                        Column {
                            Layout.fillWidth: true; spacing: 2
                            Label { text: "Drill " + modelData.number + ": " + modelData.title; font.weight: Font.DemiBold; width: parent.width; elide: Text.ElideRight }
                            Label { text: modelData.summary; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                            Label {
                                visible: text !== ""
                                text: page.backend.drillCases[modelData.id] || ""
                                font.pixelSize: Look.px(11); color: Format.darkTones.green; width: parent.width; wrapMode: Text.Wrap
                            }
                        }
                        Button { objectName: "startDrill_" + modelData.id; text: "Start"; onClicked: page.backend.startDrill(modelData.id) }
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.gizmo !== null
            columns: page.columnWidth > 760 ? 4 : 2
            columnSpacing: 12; rowSpacing: 12
            Repeater {
                model: page.gizmo ? page.gizmo.tiles : []
                Card {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                    padding: 16
                    Column {
                        width: parent.width; spacing: 6
                        Label { text: modelData.title; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; font.letterSpacing: 0.6; opacity: Look.dim(0.6) }
                        Label { text: modelData.value; font.pixelSize: Look.px(26); font.weight: Font.Black; width: parent.width; elide: Text.ElideRight }
                        Row {
                            width: parent.width; spacing: 5
                            Label { id: star; text: "★"; visible: modelData.star !== ""; color: page.colors[modelData.star] || palette.text; font.pixelSize: Look.px(12) }
                            Label { text: modelData.detail; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); wrapMode: Text.Wrap; width: parent.width - (star.visible ? star.width + 5 : 0) }
                        }
                    }
                }
            }
        }

        Column {
            Layout.fillWidth: true
            visible: page.gizmo !== null
            spacing: 8
            RowLayout {
                width: parent.width
                Label { text: page.gizmo ? page.gizmo.levelTitle : ""; font.bold: true; font.pixelSize: Look.px(15); Layout.fillWidth: true }
                Label { text: page.gizmo ? page.gizmo.levelDetail : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
            }
            RowLayout {
                width: parent.width
                Label { text: "Level progress"; opacity: Look.dim(0.6); Layout.fillWidth: true }
                Label { text: page.gizmo ? Math.floor(page.gizmo.levelProgress * 100) + "%" : ""; font.family: "monospace" }
            }
            Bar { width: parent.width; fraction: page.gizmo ? page.gizmo.levelProgress : 0 }
        }

        Card {
            id: missions
            Layout.fillWidth: true
            readonly property var board: page.gizmo ? page.gizmo.board : null
            visible: Format.has(board)
            Column {
                width: parent.width; spacing: 16
                RowLayout {
                    width: parent.width
                    Label { text: "Today’s missions"; font.bold: true; Layout.fillWidth: true }
                    Label { text: missions.board ? missions.board.detail : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                }
                Repeater {
                    model: missions.board ? missions.board.missions : []
                    Column {
                        width: parent.width; spacing: 6
                        RowLayout {
                            width: parent.width
                            Column {
                                Layout.fillWidth: true
                                spacing: 2
                                Row {
                                    spacing: 6
                                    Label { text: modelData.title; font.weight: Font.DemiBold }
                                    Label { text: "STRETCH"; visible: modelData.stretch; color: page.colors.orange; font.pixelSize: Look.px(10); font.bold: true; anchors.verticalCenter: parent.verticalCenter }
                                }
                                Label { text: modelData.detail; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; elide: Text.ElideRight }
                            }
                            Chip { text: modelData.badge; tint: modelData.done ? page.colors.green : page.faint(0.7) }
                        }
                        Bar { width: parent.width; fraction: modelData.fraction; tint: modelData.done ? page.colors.green : page.colors.purple }
                    }
                }
                Rectangle { width: parent.width; height: 1; color: page.faint(0.1) }
                RowLayout {
                    width: parent.width
                    Label { text: "Clear the board"; opacity: Look.dim(0.6); Layout.fillWidth: true }
                    Label { text: missions.board ? missions.board.clear : ""; color: palette.window.hslLightness < 0.5 ? page.colors.gold : Qt.darker(page.colors.gold, 1.7); font.weight: Font.DemiBold }
                }
                RowLayout {
                    width: parent.width
                    Label { text: missions.board ? missions.board.weeklyTitle : ""; opacity: Look.dim(0.6); Layout.fillWidth: true }
                    Label { text: missions.board ? missions.board.weekly : "" }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: page.gizmo !== null
            columns: page.columnWidth > 700 ? 2 : 1
            columnSpacing: 14; rowSpacing: 14
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 12
                    RowLayout {
                        width: parent.width
                        Label { text: page.gizmo ? page.gizmo.streakTitle : ""; font.bold: true; Layout.fillWidth: true }
                        Label { text: page.gizmo ? page.gizmo.streakDetail : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                    }
                    Row {
                        id: week
                        width: parent.width; spacing: 6
                        Repeater {
                            model: page.gizmo ? page.gizmo.week : []
                            Column {
                                width: (week.width - 6 * 6) / 7; spacing: 4
                                Rectangle {
                                    width: parent.width; height: 28; radius: 7
                                    color: modelData.active ? (modelData.today ? page.colors.gold : page.colors.purple) : page.faint(0.08)
                                }
                                Label { text: modelData.label; font.pixelSize: Look.px(10); opacity: Look.dim(0.6); anchors.horizontalCenter: parent.horizontalCenter }
                            }
                        }
                    }
                    Label { text: page.gizmo ? page.gizmo.streakNote : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                }
            }
            Card {
                Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true
                Column {
                    width: parent.width; spacing: 12
                    Label { text: "Recent achievements"; font.bold: true }
                    Label { text: page.gizmo ? page.gizmo.achievementsNote : ""; visible: text !== ""; opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                    Repeater {
                        model: page.gizmo ? page.gizmo.achievements : []
                        AwardRow {
                            width: parent.width
                            glyph: page.kindGlyph(modelData.kind); tint: page.kindColor(modelData.kind)
                            title: modelData.title; detail: modelData.detail
                            badge: modelData.isNew ? "New" : "Unlocked"; badgeTint: modelData.isNew ? page.colors.gold : page.colors.green
                        }
                    }
                    Repeater {
                        model: page.gizmo ? page.gizmo.locked : []
                        AwardRow {
                            width: parent.width
                            locked: true
                            glyph: page.kindGlyph(modelData.kind); tint: page.kindColor(modelData.kind)
                            title: modelData.title; detail: modelData.detail
                            badge: "Locked"; badgeTint: page.colors.gold
                        }
                    }
                }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.gizmo !== null && page.gizmo.announcement !== ""
            Column {
                width: parent.width; spacing: 8
                Label { text: "GIZMO ANNOUNCEMENT"; color: page.colors.orange; font.weight: Font.Black }
                Label { text: page.gizmo ? "“" + page.gizmo.announcement + "”" : ""; width: parent.width; wrapMode: Text.Wrap }
            }
        }

        // Efficiency specialties: titles for working well, beside the stars for working much.
        Card {
            Layout.fillWidth: true
            visible: page.gizmo !== null && (page.gizmo.specialties || []).length > 0
            Column {
                width: parent.width; spacing: 12
                Label { text: "Specialties"; font.bold: true }
                Label { text: page.gizmo ? page.gizmo.specialtiesNote || "" : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                Repeater {
                    model: page.gizmo ? page.gizmo.specialties || [] : []
                    Column {
                        id: specialty
                        // The inner repeater's own modelData hides this one.
                        readonly property int tier: modelData.tier
                        width: parent.width; spacing: 4
                        RowLayout {
                            width: parent.width; spacing: 8
                            Label { text: modelData.title; font.weight: Font.DemiBold; opacity: specialty.tier > 0 ? 1 : 0.6 }
                            Repeater {
                                model: 3
                                Rectangle { width: 7; height: 7; radius: 3.5; color: index < specialty.tier ? page.colors.gold : page.faint(0.15) }
                            }
                            Item { Layout.fillWidth: true }
                            Label { text: modelData.today; font.pixelSize: Look.px(10); opacity: Look.dim(0.6); visible: text !== "" }
                        }
                        Label { text: modelData.rule + "."; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                        Rectangle {
                            width: parent.width; height: 6; radius: 3; color: page.faint(0.08)
                            Rectangle { width: parent.width * modelData.fraction; height: parent.height; radius: 3; color: page.colors.green }
                        }
                        Label { text: modelData.detail; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                    }
                }
            }
        }

        // The Machine Cup: this machine against the connected ones, a week at a time.
        Card {
            id: cup
            readonly property var battle: page.gizmo ? page.gizmo.battle || null : null
            Layout.fillWidth: true
            visible: battle !== null
            Column {
                width: parent.width; spacing: 10
                RowLayout {
                    width: parent.width
                    Label { text: "Machine Cup"; font.bold: true; Layout.fillWidth: true }
                    Label { text: cup.battle ? cup.battle.headline : ""; font.pixelSize: Look.px(12); font.weight: Font.DemiBold; color: page.colors.gold }
                    ShareButton { visible: cup.battle !== null && cup.battle.machines.length > 0 && page.backend.drill === null; onClicked: page.backend.share("cup", {}) }
                }
                Label { text: cup.battle ? cup.battle.waiting : ""; visible: text !== ""; font.pixelSize: Look.px(12); opacity: Look.dim(0.7); width: parent.width; wrapMode: Text.Wrap }
                RowLayout {
                    width: parent.width; spacing: 8
                    visible: cup.battle !== null && cup.battle.machines.length > 0
                    Item { Layout.fillWidth: true }
                    Repeater {
                        model: cup.battle ? cup.battle.machines : []
                        Label { text: modelData; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; horizontalAlignment: Text.AlignRight; elide: Text.ElideRight; Layout.preferredWidth: 110 }
                    }
                }
                Repeater {
                    model: cup.battle ? cup.battle.rounds : []
                    Column {
                        id: round
                        // The inner repeater's own modelData hides this one.
                        readonly property int winner: modelData.winner
                        width: parent.width; spacing: 2
                        RowLayout {
                            width: parent.width; spacing: 8
                            Label { text: modelData.title; font.weight: Font.DemiBold; Layout.fillWidth: true; elide: Text.ElideRight }
                            Repeater {
                                model: modelData.values
                                Label {
                                    text: (index === round.winner ? "★ " : "") + modelData
                                    font.pixelSize: Look.px(12); font.weight: index === round.winner ? Font.DemiBold : Font.Normal
                                    color: index === round.winner ? page.colors.gold : palette.text
                                    opacity: index === round.winner ? 1 : 0.75
                                    horizontalAlignment: Text.AlignRight; Layout.preferredWidth: 110
                                }
                            }
                        }
                        Label { text: modelData.rule + (modelData.note !== "" ? ". " + modelData.note : "") + "."; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
                    }
                }
                Label {
                    text: cup.battle ? [cup.battle.lastWeek, cup.battle.cups].filter(function (part) { return part !== "" }).join("  ·  ") : ""
                    visible: text !== ""; font.pixelSize: Look.px(11); width: parent.width; wrapMode: Text.Wrap
                }
                Label { text: cup.battle ? cup.battle.note : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); width: parent.width; wrapMode: Text.Wrap }
            }
        }

        Card {
            Layout.fillWidth: true
            visible: page.gizmo !== null
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    Label { text: "Wardrobe"; font.bold: true; Layout.fillWidth: true }
                    Label { text: page.gizmo ? page.gizmo.wardrobeDetail : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                }
                Flow {
                    id: closet
                    width: parent.width; spacing: 10
                    readonly property int across: Math.max(1, Math.floor((width + 10) / 180))
                    Repeater {
                        model: page.gizmo ? page.gizmo.wardrobe : []
                        Rectangle {
                            width: (closet.width - 10 * (closet.across - 1)) / closet.across; height: 46; radius: 10
                            color: modelData.wearing ? Qt.rgba(page.purple.r, page.purple.g, page.purple.b, 0.2) : page.faint(wardrobeHover.hovered && modelData.owned ? 0.08 : 0.04)
                            opacity: modelData.owned ? 1 : 0.55
                            Column {
                                anchors { left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                spacing: 1
                                Label { text: modelData.name; width: parent.width; elide: Text.ElideRight }
                                Label { text: modelData.detail; font.pixelSize: Look.px(10); opacity: Look.dim(0.6) }
                            }
                            HoverHandler { id: wardrobeHover; cursorShape: modelData.owned ? Qt.PointingHandCursor : Qt.ArrowCursor }
                            TapHandler { enabled: modelData.owned; onTapped: page.tell("wear", modelData.name) }
                            ToolTip.visible: wardrobeHover.hovered
                            ToolTip.delay: 600
                            ToolTip.text: modelData.owned ? (modelData.wearing ? "Take off the " : "Wear the ") + modelData.name : "Unlocks at " + modelData.detail.toLowerCase()
                        }
                    }
                }
                Label { text: "Gizmo's rewards, humor and notifications are under Settings."; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
            }
        }
    }
}
