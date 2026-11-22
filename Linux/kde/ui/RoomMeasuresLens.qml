import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "CampusPainter.js" as Painter
import "Look"

// The Machine Room's Performance lens: one measure per panel, so buildings and machines compare on a shared
// scale. The service works the panels out (RoomMeasures in App/RoomLenses.swift): how full each bar is, the
// figure beside it, and the words that stand in for a figure nobody reports. This only lays them out.
Rectangle {
    id: lens
    property var measures: null
    // The full Performance page, for the history behind these figures.
    signal performanceRequested()

    readonly property var colors: Painter.C
    function alpha(hex, amount) { var c = Qt.color(hex); return Qt.rgba(c.r, c.g, c.b, amount) }
    readonly property var panels: measures ? measures.panels : []
    readonly property bool empty: {
        for (var i = 0; i < panels.length; i++) if (panels[i].bars.length > 0) return false
        return true
    }

    implicitHeight: body.height + 32
    radius: 14
    color: colors.surface
    border.color: alpha(colors.ink, 0.08)

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        spacing: 0
        Label { text: "Performance"; color: lens.colors.ink; font.pixelSize: Look.px(16); font.weight: Font.Bold; bottomPadding: 6 }
        Label {
            width: Math.min(parent.width, 620); wrapMode: Text.Wrap; bottomPadding: 14
            color: lens.colors.muted; font.pixelSize: Look.px(13)
            text: "One measure per panel, so buildings compare on a shared scale. A figure an engine does not report is named, not drawn as zero."
        }
        Label {
            visible: lens.empty
            text: "No engine is running yet."; color: lens.colors.muted; font.pixelSize: Look.px(12)
        }
        GridLayout {
            id: grid
            visible: !lens.empty
            width: parent.width
            columns: width >= 780 ? 3 : width >= 500 ? 2 : 1
            columnSpacing: 22; rowSpacing: 22
            Repeater {
                model: lens.panels
                Column {
                    id: panel
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.alignment: Qt.AlignTop
                    spacing: 0
                    Label {
                        text: modelData.title.toUpperCase(); bottomPadding: 8
                        color: lens.colors.muted; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; font.letterSpacing: 1
                    }
                    Repeater {
                        model: modelData.bars
                        Item {
                            id: row
                            width: panel.width; height: 23
                            readonly property bool known: modelData.share >= 0
                            readonly property real nameWidth: Math.round(width * 0.46)
                            readonly property real figureWidth: 58
                            Label {
                                width: row.nameWidth - 10; anchors.verticalCenter: parent.verticalCenter
                                text: modelData.name; elide: Text.ElideMiddle
                                color: lens.colors.ink; font.pixelSize: Look.px(12)
                            }
                            // The bar, on its panel's scale: never so short that it can't be seen.
                            Rectangle {
                                visible: row.known
                                x: row.nameWidth; anchors.verticalCenter: parent.verticalCenter
                                width: row.width - row.nameWidth - row.figureWidth; height: 8; radius: 4
                                color: lens.alpha(lens.colors.ink, 0.07)
                                Rectangle {
                                    width: Math.max(4, parent.width * Math.max(0.015, modelData.share)); height: 8; radius: 4
                                    color: lens.colors.violet
                                }
                            }
                            Label {
                                visible: row.known
                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                text: modelData.text; color: lens.colors.ink; font.pixelSize: Look.px(12)
                            }
                            // No figure: the reason, where the bar would be.
                            Label {
                                visible: !row.known
                                x: row.nameWidth; width: row.width - row.nameWidth; anchors.verticalCenter: parent.verticalCenter
                                text: modelData.text; elide: Text.ElideRight
                                color: lens.colors.muted; font.pixelSize: Look.px(11)
                            }
                            HoverHandler { id: hover }
                            ToolTip.visible: hover.hovered && modelData.tip !== ""
                            ToolTip.text: modelData.tip
                            ToolTip.delay: 400
                        }
                    }
                }
            }
        }
        Label {
            visible: !lens.empty
            topPadding: 18
            text: "These are the figures of this moment and the last hour. Open Performance for the history."
            color: link.containsMouse ? lens.colors.ink : lens.colors.muted; font.pixelSize: Look.px(12)
            MouseArea {
                id: link
                anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onClicked: lens.performanceRequested()
            }
        }
    }
}
