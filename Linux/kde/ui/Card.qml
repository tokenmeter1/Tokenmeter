import QtQuick
import "Format.js" as Format

// The rounded panel every section sits in: a Machine Room panel, the surface colour on the navy ground.
Rectangle {
    id: card
    default property alias content: inner.data
    property int padding: 20
    property color accent: "transparent"

    implicitHeight: inner.childrenRect.height + padding * 2
    radius: 14
    color: Format.room.surface
    border.color: Format.room.line
    border.width: 1
    clip: true

    Rectangle { width: 3; height: parent.height; color: card.accent; visible: card.accent.a > 0 }
    Item {
        id: inner
        x: card.padding; y: card.padding
        width: card.width - card.padding * 2
        height: childrenRect.height
    }
}
