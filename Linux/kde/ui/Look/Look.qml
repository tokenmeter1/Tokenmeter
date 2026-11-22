pragma Singleton
import QtQuick
import QtCore

// Text size and contrast (U10), set in Settings › General and kept by this window (not the service), like its
// size and place. Every `font.pixelSize` of the window is `Look.px(n)`, and the quieter second lines' opacity is
// `Look.dim(o)`, so Small, Default and Large and Higher Contrast change them everywhere but in the Machine Room's
// drawings. The Mac app has the same steps and floors (App/TextLook.swift).
QtObject {
    id: look

    // "small", "default" or "large".
    readonly property string size: store && store.textSize ? store.textSize : "default"
    readonly property bool highContrast: !!store && store.highContrast === "true"
    readonly property real scale: size === "small" ? 0.9 : size === "large" ? 1.2 : 1
    // The least opacity a line of text is drawn at on the navy: 0.55 keeps it at 4.5:1 or better (WCAG AA) on
    // every panel; Higher Contrast lifts the quiet lines to 0.8, 7:1 or better.
    readonly property real floor: highContrast ? 0.8 : 0.55

    function px(n) { return Math.round(n * scale) }
    function dim(o) { return Math.max(o, floor) }
    function setSize(value) { if (store) store.textSize = value }
    function setHighContrast(on) { if (store) store.highContrast = on ? "true" : "false" }

    // Kept in ~/.config/tokenmeter-kde.conf under [Look], like the window's other choices (see
    // Backend.keptSettings): QtCore's Settings where Qt has it (6.5 and later), else Qt.labs.settings.
    property var store: {
        var file = String(StandardPaths.writableLocation(StandardPaths.ConfigLocation)) + "/tokenmeter-kde.conf"
        var body = '; category: "Look"; property string textSize: "default"; property string highContrast: "false" }'
        try {
            return Qt.createQmlObject('import QtCore; Settings { location: "' + file + '"' + body, look, "LookSettings")
        } catch (e) {
            try {
                return Qt.createQmlObject('import Qt.labs.settings; Settings { fileName: "' + file.replace(/^file:\/\//, "") + '"' + body,
                                          look, "LookSettings")
            } catch (e2) { return null }
        }
    }
}
