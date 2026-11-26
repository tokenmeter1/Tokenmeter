import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The command palette (Ctrl K, or the search glass at the bottom of the sidebar): type a model, a machine, a page,
// a setting or something to do, and Enter goes there. The service finds the matches (`GET /palette?q=`, see
// App/CommandPalette.swift), so the Mac app finds the same things the same way.
Popup {
    id: finder
    property Backend backend
    // Items the window can't do here (such as starting at login without the window's service control).
    property var unavailable: []
    // An item was chosen: the window does its `action`.
    signal chosen(var item)

    readonly property var room: Format.room
    readonly property var tones: Format.tones(room.background)
    property var items: []
    property int current: 0
    // The last question asked, so an answer to an older one is dropped.
    property int asked: 0

    modal: true
    focus: true
    padding: 0
    width: Math.min(720, parent ? parent.width - 64 : 720)
    x: parent ? (parent.width - width) / 2 : 0
    y: 70
    height: Math.min(contentColumn.implicitHeight, parent ? parent.height - 120 : 600)
    Overlay.modal: Rectangle { color: Qt.rgba(5 / 255, 8 / 255, 15 / 255, 0.55) }
    background: Rectangle { radius: 14; color: finder.room.surface; border.color: finder.room.line }

    function search(text) {
        var ticket = ++asked
        backend.get("/palette?q=" + encodeURIComponent(text), function (answer) {
            if (ticket !== finder.asked) return
            var unavailable = finder.unavailable
            finder.items = (answer.items || []).filter(function (item) { return unavailable.indexOf(item.action) < 0 })
            finder.current = 0
        })
    }
    function choose(index) {
        if (index < 0 || index >= items.length) return
        var item = items[index]
        close()
        chosen(item)
    }
    function move(by) {
        if (items.length === 0) return
        current = (current + by + items.length) % items.length
        list.positionViewAtIndex(current, ListView.Contain)
    }
    onOpened: { field.text = ""; search(""); field.forceActiveFocus() }

    readonly property var dotColors: ({ green: tones.green, blue: tones.blue, violet: tones.violet, grey: room.faint })

    ColumnLayout {
        id: contentColumn
        anchors.fill: parent
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 6
            TextField {
                id: field
                Layout.fillWidth: true
                font.pixelSize: Look.px(18)
                placeholderText: "Search models, machines, pages, settings and actions"
                background: Item {}
                onTextEdited: finder.search(text)
                Keys.onDownPressed: finder.move(1)
                Keys.onUpPressed: finder.move(-1)
                Keys.onTabPressed: finder.move(1)
                Keys.onBacktabPressed: finder.move(-1)
                Keys.onReturnPressed: finder.choose(finder.current)
                Keys.onEnterPressed: finder.choose(finder.current)
                Keys.onEscapePressed: finder.close()
            }
            Label { text: "Ctrl K"; color: finder.room.faint; font.pixelSize: Look.px(11); Layout.rightMargin: 12 }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: finder.room.line }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(contentHeight, 460)
            Layout.topMargin: 6
            clip: true
            model: finder.items
            currentIndex: finder.current
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            delegate: Column {
                width: list.width
                // A section's title above its first row.
                readonly property bool first: index === 0 || finder.items[index - 1].group !== modelData.group
                Label {
                    visible: parent.first
                    leftPadding: 22; topPadding: index === 0 ? 4 : 10; bottomPadding: 4
                    text: ({ models: "MODELS", machines: "MACHINES", actions: "ACTIONS", pages: "PAGES AND SETTINGS", figures: "ON THE PAGES" })[modelData.group] || ""
                    font.pixelSize: Look.px(10); font.weight: Font.Bold; font.letterSpacing: 0.9; color: finder.room.muted
                }
                ItemDelegate {
                    width: parent.width
                    height: 34
                    hoverEnabled: true
                    onHoveredChanged: if (hovered) finder.current = index
                    onClicked: finder.choose(index)
                    background: Rectangle {
                        color: index === finder.current ? Qt.rgba(72 / 255, 184 / 255, 255 / 255, 0.14) : "transparent"
                        Rectangle { visible: index === finder.current; width: 3; height: parent.height; color: finder.room.accent }
                    }
                    contentItem: RowLayout {
                        spacing: 10
                        Rectangle {
                            Layout.leftMargin: 10
                            width: 8; height: 8; radius: 4
                            color: finder.dotColors[modelData.tone] || finder.room.faint
                        }
                        Label { text: modelData.title; font.pixelSize: Look.px(13); color: finder.room.ink; elide: Text.ElideRight; Layout.maximumWidth: list.width * 0.55 }
                        Label {
                            Layout.fillWidth: true
                            text: modelData.detail || ""; font.pixelSize: Look.px(11); color: finder.room.muted; elide: Text.ElideRight
                        }
                        Label {
                            Layout.rightMargin: 8
                            text: index === finder.current ? "Enter" : modelData.key ? "Ctrl " + modelData.key : ""
                            font.pixelSize: Look.px(11); color: finder.room.faint
                        }
                    }
                }
            }
        }
        Label {
            visible: finder.items.length === 0
            Layout.margins: 22
            text: finder.backend && finder.backend.connected ? "Nothing matches “" + field.text + "”." : "The Tokenmeter service isn't running, so there is nothing to search."
            color: finder.room.muted
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: finder.room.line }
        Label {
            Layout.fillWidth: true
            Layout.margins: 12; Layout.leftMargin: 22
            text: "↑↓ move      Enter open      Ctrl 1 to 9 pages      Esc close"
            font.pixelSize: Look.px(11); color: finder.room.muted
        }
    }
}
