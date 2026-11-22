import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// How one figure is known, or why it isn't: the grade or the reason it is missing, where it came from, how
// Tokenmeter got to it and anything to keep in mind. Opened from a figure's dot or dash.
Popup {
    id: card
    property var figure: null
    property string name: ""
    readonly property var grades: Format.grades(palette.window)
    readonly property string grade: figure && figure.grade ? figure.grade : "unknown"
    readonly property string availabilityState: figure && figure.availability ? figure.availability.state : "notSupported"
    readonly property var reason: Format.availability(availabilityState, palette.window)
    readonly property bool known: grade !== "unknown" && (availabilityState === "reported" || availabilityState === "stale")
    // The hint for a figure that can be switched on, or the note on one that is missing.
    readonly property string hint: figure ? (figure.availability && figure.availability.hint ? figure.availability.hint : (figure.method || "")) : ""
    width: 300
    padding: 14
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    y: parent ? parent.height + 6 : 0
    x: -6
    // Kept inside the window, for a figure near its right edge.
    margins: 8

    background: Rectangle {
        radius: 10
        color: palette.window
        border.color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.18)
    }

    ColumnLayout {
        width: parent.width
        spacing: 8
        Label { text: card.name; font.bold: true; font.pixelSize: Look.px(13); visible: card.name !== ""; Layout.fillWidth: true; elide: Text.ElideRight }
        RowLayout {
            spacing: 8
            GradeMark { grade: card.grade; size: 10; visible: card.known; Layout.alignment: Qt.AlignVCenter }
            Rectangle {
                visible: !card.known
                width: 12; height: 2.5; radius: 1.25; color: card.reason.color
                Layout.alignment: Qt.AlignVCenter
            }
            Label {
                text: card.known ? (card.grades[card.grade] || card.grades.unknown).label : card.reason.label
                color: card.known ? (card.grades[card.grade] || card.grades.unknown).word : card.reason.color
                font.pixelSize: Look.px(12); font.weight: Font.DemiBold
                font.underline: !card.known && !!card.reason.link
            }
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.75)
            visible: card.known
            text: Format.gradeMeaning[card.grade] || ""
        }
        GridLayout {
            Layout.fillWidth: true
            visible: card.known
            columns: 2; columnSpacing: 10; rowSpacing: 4
            Label { text: "Source"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
            Label { text: card.figure ? card.figure.source || "—" : "—"; font.pixelSize: Look.px(11); Layout.fillWidth: true; wrapMode: Text.Wrap }
            Label { text: "How"; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.alignment: Qt.AlignTop }
            Label { text: card.figure ? card.figure.method || "—" : "—"; font.pixelSize: Look.px(11); Layout.fillWidth: true; wrapMode: Text.Wrap }
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11)
            visible: card.known && !!(card.figure && card.figure.caveat)
            text: card.figure && card.figure.caveat ? card.figure.caveat : ""
            color: Format.availability("stale", palette.window).color
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: 0.85
            visible: !card.known && card.hint !== ""
            text: card.hint
        }
        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(10); opacity: Look.dim(0.5)
            visible: !card.known
            text: "A dash is never zero: it means the figure isn't known."
        }
    }
}
