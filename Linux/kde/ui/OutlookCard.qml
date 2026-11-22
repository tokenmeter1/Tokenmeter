import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// Capacity outlook: memory now and where it is heading, on the Overview. `outlook` is a `CapacityOutlook`.
Card {
    id: card
    property var outlook: ({})
    signal forecastsRequested()
    readonly property var tones: Format.tones(palette.window)
    readonly property var gauge: outlook.gauge || ({})
    readonly property bool close: (gauge.fraction || 0) >= 0.85

    ColumnLayout {
        width: parent.width
        spacing: 8
        RowLayout {
            Layout.fillWidth: true
            Label { text: "Capacity Outlook" + (card.outlook.machine ? " · " + card.outlook.machine : ""); font.bold: true }
            Item { Layout.fillWidth: true }
            Label { text: card.gauge.state || ""; font.pixelSize: Look.px(11); font.weight: Font.DemiBold; color: card.close ? card.tones.amber : palette.text }
        }
        Meter { Layout.fillWidth: true; fraction: card.gauge.fraction || 0; tint: card.close ? card.tones.amber : card.tones.blue }
        Label { text: card.gauge.detail || ""; font.pixelSize: Look.px(11); opacity: Look.dim(0.6) }
        Label { text: card.outlook.text || ""; font.pixelSize: Look.px(12); wrapMode: Text.Wrap; Layout.fillWidth: true }
        RowLayout {
            visible: !!card.outlook.forecast
            Label { text: "Prediction, not an engine-reported fact."; font.pixelSize: Look.px(11); font.italic: true; color: card.tones.violet }
            Item { Layout.fillWidth: true }
            Button { text: "Forecast"; flat: true; onClicked: card.forecastsRequested() }
        }
    }
}
