import QtQuick

// The rounded panel every section sits in.
Rectangle {
    id: card
    default property alias content: inner.data
    property int padding: 20
    property color accent: "transparent"
    readonly property SystemPalette colors: SystemPalette {}

    implicitHeight: inner.childrenRect.height + padding * 2
    radius: 12
    color: Qt.rgba(colors.text.r, colors.text.g, colors.text.b, 0.04)
    border.color: Qt.rgba(colors.text.r, colors.text.g, colors.text.b, 0.09)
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
