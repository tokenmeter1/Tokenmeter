import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Why Tokenmeter thinks what it thinks: what was observed, what it worked out, what it judges (and so could be
// wrong), what is missing, and what else could explain the same figures. Each line carries its grade's mark.
Rectangle {
    id: panel
    property var evidence: ({})
    radius: 10
    color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.04)
    implicitHeight: body.implicitHeight + 24
    readonly property var sections: [
        { title: "Observed", lines: evidence.observed || [] },
        { title: "Worked out", lines: evidence.calculated || [] },
        { title: "Judged (could be wrong)", lines: evidence.inferred || [] }
    ].filter(function (section) { return section.lines.length > 0 })

    ColumnLayout {
        id: body
        x: 12; y: 12
        width: panel.width - 24
        spacing: 10

        Repeater {
            model: panel.sections
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Label { text: modelData.title; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.6) }
                Repeater {
                    model: modelData.lines
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        GradeMark { grade: modelData.grade || "unknown"; size: 7; Layout.alignment: Qt.AlignVCenter }
                        Label { text: modelData.label; font.pixelSize: Look.px(11); Layout.fillWidth: true; wrapMode: Text.Wrap }
                        // A number reads in monospace; a sentence (a likely factor) in the normal face, wrapped.
                        Label {
                            readonly property bool sentence: modelData.value.length > 24
                            text: modelData.value; font.pixelSize: Look.px(11); font.weight: Font.DemiBold
                            font.family: sentence ? Qt.application.font.family : "monospace"
                            wrapMode: Text.Wrap; horizontalAlignment: Text.AlignRight
                            Layout.maximumWidth: panel.width * 0.55
                        }
                        HoverHandler { id: lineHover }
                        ToolTip.visible: lineHover.hovered; ToolTip.delay: 600
                        ToolTip.text: (Format.grades(palette.window)[modelData.grade] || {}).label + ". " + (Format.gradeMeaning[modelData.grade] || "")
                    }
                }
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            visible: (panel.evidence.missing || []).length > 0
            spacing: 4
            Label { text: "Missing"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.6) }
            Repeater {
                model: panel.evidence.missing || []
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle { width: 10; height: 2.5; radius: 1.25; color: Format.availability("notSupported", palette.window).color; Layout.alignment: Qt.AlignVCenter }
                    Label { text: modelData; font.pixelSize: Look.px(11); Layout.fillWidth: true; wrapMode: Text.Wrap }
                }
            }
        }
        ColumnLayout {
            Layout.fillWidth: true
            visible: (panel.evidence.alternatives || []).length > 0
            spacing: 4
            Label { text: "Could also be"; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.6) }
            Repeater {
                model: panel.evidence.alternatives || []
                Label { text: "· " + modelData; font.pixelSize: Look.px(11); Layout.fillWidth: true; wrapMode: Text.Wrap }
            }
        }
        Label {
            visible: !!panel.evidence.asOf
            text: "As of " + (panel.evidence.asOf ? new Date(panel.evidence.asOf).toLocaleTimeString(Qt.locale(), "HH:mm:ss") : "")
            font.pixelSize: Look.px(10); opacity: Look.dim(0.5)
        }
    }
}
