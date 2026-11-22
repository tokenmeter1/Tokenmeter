import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// One forecast: a prediction, never a fact. A deadline gives a range, what it assumes, what it rests on and
// when it will be scored; a slow trend says it isn't scored. Violet, the colour of what is judged.
Card {
    id: card
    property var forecast: ({})
    readonly property var tones: Format.tones(palette.window)
    readonly property bool deadline: forecast.family === "deadline"
    accent: tones.violet

    function ago(time) {
        var minutes = Math.max(0, Math.round((Date.now() - new Date(time).getTime()) / 60000))
        return minutes < 1 ? "made just now" : minutes < 120 ? "made " + minutes + " min ago" : "made " + Math.round(minutes / 60) + " h ago"
    }

    ColumnLayout {
        width: parent.width
        spacing: 8
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Rectangle {
                radius: 9; color: Qt.rgba(card.tones.violet.r, card.tones.violet.g, card.tones.violet.b, 0.18)
                implicitWidth: tag.implicitWidth + 14; implicitHeight: tag.implicitHeight + 4
                Label { id: tag; anchors.centerIn: parent; text: card.deadline ? "Forecast" : "Slow trend"; color: card.tones.violet; font.pixelSize: Look.px(10); font.weight: Font.DemiBold }
            }
            Label { text: card.forecast.title || ""; font.bold: true; font.pixelSize: Look.px(14); Layout.fillWidth: true; elide: Text.ElideRight }
        }
        Label {
            text: (card.forecast.subject || "") + (card.deadline ? " · " + card.ago(card.forecast.made) : "")
            font.pixelSize: Look.px(11); opacity: Look.dim(0.6); Layout.fillWidth: true; elide: Text.ElideRight
        }
        // How close it is now.
        ColumnLayout {
            visible: !!card.forecast.gauge
            Layout.fillWidth: true
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                Label { text: card.forecast.gauge ? card.forecast.gauge.label : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
                Item { Layout.fillWidth: true }
                Label { text: card.forecast.gauge ? card.forecast.gauge.state : ""; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; color: card.forecast.gauge && card.forecast.gauge.fraction >= 0.85 ? card.tones.amber : palette.text }
            }
            Meter { Layout.fillWidth: true; fraction: card.forecast.gauge ? card.forecast.gauge.fraction : 0; tint: card.forecast.gauge && card.forecast.gauge.fraction >= 0.85 ? card.tones.amber : card.tones.blue }
            Label { text: card.forecast.gauge ? card.forecast.gauge.detail : ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
        }
        Label { text: card.forecast.summary || ""; font.pixelSize: Look.px(13); wrapMode: Text.Wrap; Layout.fillWidth: true }
        Label { text: "Prediction, not an engine-reported fact."; font.pixelSize: Look.px(11); font.italic: true; color: card.tones.violet }
        ForecastChart {
            visible: !!card.forecast.chart
            Layout.fillWidth: true; Layout.preferredHeight: 150
            chart: card.forecast.chart || ({})
        }
        Label {
            visible: !!card.forecast.chart
            text: card.forecast.chart && card.forecast.chart.unit === "GB" ? "Memory in use, GB. The shaded area is the range of the forecast." : "Requests waiting. The shaded area is the range of the forecast."
            font.pixelSize: Look.px(10); opacity: Look.dim(0.55)
        }
        GridLayout {
            Layout.fillWidth: true
            columns: card.width > 700 ? 3 : 1
            columnSpacing: 18; rowSpacing: 8
            Repeater {
                model: [{ title: "It assumes", text: card.forecast.assumes }, { title: "It rests on", text: card.forecast.restsOn },
                        { title: card.deadline ? "It will be scored" : "Scoring", text: card.forecast.scoring }]
                ColumnLayout {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.alignment: Qt.AlignTop
                    spacing: 2
                    Label { text: modelData.title; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; opacity: Look.dim(0.6) }
                    Label { text: modelData.text || ""; font.pixelSize: Look.px(11); wrapMode: Text.Wrap; Layout.fillWidth: true }
                }
            }
        }
        Label {
            visible: (card.forecast.alternatives || []).length > 0
            text: "Other explanations: " + (card.forecast.alternatives || []).map(function (a) { return a.charAt(0).toLowerCase() + a.slice(1) }).join(", ") + "."
            font.pixelSize: Look.px(11); opacity: Look.dim(0.6); wrapMode: Text.Wrap; Layout.fillWidth: true
        }
    }
}
