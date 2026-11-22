import QtQuick
import QtQuick.Controls
import "Look"

// The − / + at a card's top right that folds it to its header and opens it again.
Rectangle {
    id: fold
    property bool folded: false
    signal toggled()
    // Lets a click here fold the card instead of starting the Monitor card drag.
    readonly property bool clickInCard: true
    implicitWidth: 22; implicitHeight: 22
    radius: width / 2
    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, hover.hovered ? 0.14 : 0.07)
    Label { anchors.centerIn: parent; text: fold.folded ? "+" : "−"; font.pixelSize: Look.px(15); font.weight: Font.DemiBold; opacity: Look.dim(0.75) }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: fold.toggled() }
    ToolTip.visible: hover.hovered
    ToolTip.text: fold.folded ? "Expand this card" : "Collapse this card"
}
