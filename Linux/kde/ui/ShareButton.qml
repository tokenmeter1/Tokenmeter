import QtQuick
import QtQuick.Controls
import "Look"

// "Share" at a card's or a page's top right: opens the Share sheet (ShareSheet.qml) for a picture of it.
Rectangle {
    id: share
    property string text: "Share"
    signal clicked()
    // Lets a click here open the sheet instead of starting the Monitor card drag.
    readonly property bool clickInCard: true
    implicitWidth: label.implicitWidth + 20; implicitHeight: 22
    radius: height / 2
    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, hover.hovered ? 0.14 : 0.07)
    Label { id: label; anchors.centerIn: parent; text: share.text; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.8) }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    // Takes the press itself, so a row or card it sits on doesn't also take the click.
    TapHandler { gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: share.clicked() }
    ToolTip.visible: hover.hovered
    ToolTip.text: "Make a picture to share, without names or addresses"
}
