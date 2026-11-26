import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import "Format.js" as Format
import "ShareCard.js" as ShareCard
import "Usage.js" as Usage
import "Look"

// The Share sheet: a frozen card made by the service (`GET /share/card`, docs/wiki/Sharing.md) with every name and
// address taken out, drawn by ShareCard.js. A box for each field, the sizes, the span of days where a card has one,
// and what never goes on a card. Save PNG keeps the picture in Pictures/Tokenmeter with the card's figures inside
// it; Copy Image puts it on the clipboard. Nothing is posted or uploaded from here.
Popup {
    id: sheet
    property Backend backend
    readonly property var room: Format.room
    readonly property var tones: Format.tones(room.background)
    // The window's helper for saving with the figures inside and copying (Linux/flatpak/window/sharepicture.cpp);
    // null under Qt's `qml` tool, where Save uses Canvas.save and there is no Copy Image.
    readonly property var helper: typeof sharePicture !== "undefined" ? sharePicture : null

    property string kind: ""
    property var params: ({})
    property var off: []
    property var on: []
    property string size: "wide"
    property var answer: null
    property string note: ""
    property int asked: 0
    readonly property var card: answer ? answer.card : null
    readonly property bool leaking: card !== null && (card.leaks || []).length > 0
    readonly property var ranged: ["speed", "usage", "cloud"]

    modal: true
    focus: true
    padding: 16
    width: Math.min(1180, parent ? parent.width - 48 : 1180)
    height: Math.min(contentColumn.implicitHeight + 32, parent ? parent.height - 48 : 800)
    x: parent ? (parent.width - width) / 2 : 0
    y: parent ? (parent.height - height) / 2 : 0
    Overlay.modal: Rectangle { color: Qt.rgba(5 / 255, 8 / 255, 15 / 255, 0.72) }
    background: Rectangle { radius: 14; color: sheet.room.surface; border.color: sheet.room.line }

    function kept() {
        try { return JSON.parse(backend.shareKept.kept || "{}") } catch (e) { return {} }
    }
    function keep() {
        var all = kept()
        all.size = size
        all.boxes = all.boxes || {}
        all.boxes[kind] = { off: off, on: on }
        backend.shareKept.kept = JSON.stringify(all)
    }
    // Opens the sheet for a card of `kind`, with the boxes this kind of card was last left with.
    function show(newKind, newParams) {
        var all = kept()
        var boxes = (all.boxes || {})[newKind] || {}
        kind = newKind
        params = newParams || {}
        off = boxes.off || []
        on = boxes.on || []
        size = all.size || "wide"
        answer = null
        note = ""
        open()
        load()
    }
    function query() {
        var parts = ["kind=" + encodeURIComponent(kind), "size=" + size]
        for (var key in params) parts.push(encodeURIComponent(key) + "=" + encodeURIComponent(params[key]))
        if (off.length) parts.push("off=" + off.join(","))
        if (on.length) parts.push("on=" + on.join(","))
        return "/share/card?" + parts.join("&")
    }
    function load() {
        var ticket = ++asked
        backend.get(query(), function (got) {
            if (ticket !== sheet.asked) return
            sheet.answer = got && got.card ? got : null
            sheet.note = sheet.answer ? "" : "This Tokenmeter can't make that card yet."
        })
    }
    function tick(id, shown) {
        var newOff = off.filter(function (f) { return f !== id })
        var newOn = on.filter(function (f) { return f !== id })
        if (shown) newOn.push(id); else newOff.push(id)
        off = newOff; on = newOn
        keep()
        load()
    }
    function fileName() {
        var date = card.date ? "-" + card.date.replace(/\s+/g, "-").toLowerCase() : ""
        return "tokenmeter-" + card.kind + date + ".png"
    }
    // The whole-size picture is drawn, then saved or copied once it has been.
    property string pending: ""
    function make(action) { pending = action; full.requestPaint() }
    function finish() {
        var action = pending
        pending = ""
        if (!card || leaking) return
        if (action === "copy") {
            note = helper && helper.copy(full.toDataURL("image/png")) ? "Copied. Paste it into a post." : "The picture couldn't be copied. Save it instead."
            return
        }
        var path = ""
        if (helper) path = helper.save(full.toDataURL("image/png"), JSON.stringify(card), fileName())
        else {
            var folder = String(StandardPaths.writableLocation(StandardPaths.PicturesLocation)).replace(/^file:\/\//, "")
            path = folder + "/" + fileName()
            if (!full.save(path)) path = ""
        }
        note = path ? "Saved as " + path : "The picture couldn't be saved."
    }

    // The picture at its whole size, out of sight, for saving and copying.
    Item {
        width: 0; height: 0; clip: true
        Canvas {
            id: full
            readonly property var logical: sheet.card ? ShareCard.logical(sheet.card) : { width: 800, height: 450 }
            width: logical.width * 2; height: logical.height * 2
            renderStrategy: Canvas.Immediate
            onPaint: {
                var c = getContext("2d")
                c.reset()
                if (sheet.answer) ShareCard.paint(c, sheet.answer, 2, 0)
                if (sheet.pending !== "") Qt.callLater(sheet.finish)
            }
        }
    }

    ColumnLayout {
        id: contentColumn
        width: parent.width
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            Label { Layout.fillWidth: true; text: "Share " + (sheet.card ? sheet.card.title : ""); font.bold: true; font.pixelSize: Look.px(15) }
            Button { text: "Close"; onClicked: sheet.close() }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 18

            // The picture as it will be posted.
            Item {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                readonly property var logical: sheet.card ? ShareCard.logical(sheet.card) : { width: 800, height: 450 }
                readonly property real scale: width / logical.width
                implicitHeight: Math.min(logical.height * scale, sheet.parent ? sheet.parent.height - 160 : 600)
                Canvas {
                    id: preview
                    anchors.centerIn: parent
                    readonly property real fit: Math.min(parent.width / parent.logical.width, parent.height / parent.logical.height)
                    width: parent.logical.width * fit; height: parent.logical.height * fit
                    visible: sheet.card !== null
                    onPaint: {
                        var c = getContext("2d")
                        c.reset()
                        if (sheet.answer) ShareCard.paint(c, sheet.answer, fit, 0)
                    }
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    Connections { target: sheet; function onAnswerChanged() { preview.requestPaint() } }
                }
                Label {
                    anchors.centerIn: parent
                    visible: sheet.card === null
                    text: sheet.note || "Making the card…"
                    opacity: Look.dim(0.6)
                }
            }

            ColumnLayout {
                Layout.preferredWidth: 340
                Layout.maximumWidth: 340
                Layout.alignment: Qt.AlignTop
                spacing: 8

                RowLayout {
                    spacing: 0
                    Repeater {
                        model: [{ id: "wide", title: "Wide 16:9" }, { id: "square", title: "Square" }, { id: "tall", title: "Tall 4:5" }]
                        Button {
                            text: modelData.title
                            checkable: true; autoExclusive: true
                            checked: sheet.size === modelData.id
                            flat: !checked
                            onClicked: { sheet.size = modelData.id; sheet.keep(); sheet.load() }
                        }
                    }
                }
                Flow {
                    Layout.fillWidth: true
                    visible: sheet.ranged.indexOf(sheet.kind) >= 0
                    spacing: 0
                    Repeater {
                        model: Usage.ranges
                        Button {
                            text: modelData.title
                            checkable: true; autoExclusive: true
                            checked: (sheet.params.range || "last30Days") === modelData.id
                            flat: !checked
                            onClicked: {
                                var next = Object.assign({}, sheet.params)
                                next.range = modelData.id
                                sheet.params = next
                                sheet.load()
                            }
                        }
                    }
                }
                Label {
                    text: "ON THE CARD  ·  UNTICK WHAT YOU DON'T WANT TO SHARE"
                    font.pixelSize: Look.px(10); font.weight: Font.DemiBold; font.letterSpacing: 0.6; opacity: Look.dim(0.55)
                }
                Repeater {
                    model: sheet.card ? sheet.card.fields : []
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        CheckBox {
                            checked: modelData.on
                            onToggled: sheet.tick(modelData.id, checked)
                        }
                        Label {
                            text: modelData.label
                            font.strikeout: !modelData.on
                            opacity: modelData.on ? 1 : Look.dim(0.5)
                        }
                        Label {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideRight
                            text: modelData.on ? modelData.detail : "not shared"
                            font.pixelSize: Look.px(11); opacity: Look.dim(0.55)
                        }
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: never.implicitHeight + 16
                    radius: 10; color: sheet.room.background; border.color: sheet.room.line
                    Label {
                        id: never
                        x: 10; y: 8; width: parent.width - 20
                        wrapMode: Text.Wrap; font.pixelSize: Look.px(11); textFormat: Text.StyledText
                        text: "<b>Never on a card:</b> " + ((sheet.card ? sheet.card.never : []) || []).join(", ").toLowerCase() + "."
                        opacity: Look.dim(0.75)
                    }
                }
                Label {
                    Layout.fillWidth: true
                    visible: sheet.card !== null
                    wrapMode: Text.Wrap; font.pixelSize: Look.px(11)
                    color: sheet.leaking ? sheet.tones.red : sheet.tones.green
                    text: sheet.leaking ? "Holds " + sheet.card.leaks.join(", ") + ": this card can't be saved. Untick what holds it."
                                        : "✓ Checked for your machines' names and addresses: none found."
                }
                Label {
                    Layout.fillWidth: true
                    visible: sheet.note !== "" && sheet.card !== null
                    wrapMode: Text.WrapAnywhere; font.pixelSize: Look.px(11); opacity: Look.dim(0.7)
                    text: sheet.note
                }
                RowLayout {
                    spacing: 8
                    Button { text: "Save PNG"; enabled: sheet.card !== null && !sheet.leaking; highlighted: true; onClicked: sheet.make("save") }
                    Button { text: "Copy Image"; visible: sheet.helper !== null; enabled: sheet.card !== null && !sheet.leaking; onClicked: sheet.make("copy") }
                }
            }
        }
    }
}
