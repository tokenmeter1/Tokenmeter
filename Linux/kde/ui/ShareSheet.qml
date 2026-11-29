import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import "Format.js" as Format
import "ShareCard.js" as ShareCard
import "ShareLoop.js" as ShareLoop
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
    // "png", or "gif" for a card that moves (the Machine Room, Gizmo): six seconds that start over, made by the
    // window's helper from frames painted here (ShareLoop.js says how many and how long).
    property string format: "png"
    readonly property bool canLoop: helper !== null && card !== null && ShareLoop.moving(card)
    readonly property string shownFormat: canLoop ? format : "png"
    property int frame: -1
    readonly property bool making: frame >= 0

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
        format = "png"
        if (helper) helper.loopReset()
        frame = -1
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
    // Closing the sheet or changing the card stops a GIF being made.
    onClosed: stopLoop()
    function stopLoop() {
        if (frame >= 0 && helper) helper.loopReset()
        frame = -1
    }
    function load() {
        stopLoop()
        var ticket = ++asked
        backend.get(query(), function (got) {
            if (ticket !== sheet.asked) return
            // Cut to what it shows, so boxes left unticked leave no empty band at the bottom or on the right; the picture's
            // own canvas measures the text.
            sheet.answer = got && got.card ? ShareCard.shrink(got, full.getContext("2d")) : null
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
        return "tokenmeter-" + card.kind + date + "." + shownFormat
    }
    // The whole-size picture is drawn, then saved or copied once it has been.
    property string pending: ""
    function make(action) {
        if (action === "save" && shownFormat === "gif") {
            if (!card || leaking || making) return
            helper.loopReset()
            note = "Making the GIF…"
            frame = 0
            loop.requestPaint()
            return
        }
        pending = action
        full.requestPaint()
    }
    // Hands the frame just painted to the helper, then paints the next one or writes the GIF.
    function nextFrame() {
        if (frame < 0) return
        helper.loopFrame(loop.toDataURL("image/png"))
        frame += 1
        if (frame < ShareLoop.gifFrames) {
            note = "Making the GIF… " + Math.round(100 * frame / ShareLoop.gifFrames) + "%"
            loop.requestPaint()
            return
        }
        frame = -1
        var path = helper.saveLoop(fileName(), ShareLoop.gifDelay)
        note = path ? "Saved as " + path : "The GIF couldn't be saved."
    }
    function finish() {
        var action = pending
        pending = ""
        if (!card || leaking) return
        if (action === "page") {
            var name = fileName().replace(/\.[a-z0-9]+$/, ".html")
            var saved = helper ? helper.savePage(ShareCard.page(card, full.toDataURL("image/png")), name) : ""
            note = saved ? "Saved as " + saved : "The page couldn't be saved."
            return
        }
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

    // The loop's frames at the card's layout size, out of sight, one at a time.
    Item {
        width: 0; height: 0; clip: true
        Canvas {
            id: loop
            readonly property var logical: sheet.card ? ShareCard.logical(sheet.card) : { width: 800, height: 450 }
            width: logical.width; height: logical.height
            renderStrategy: Canvas.Immediate
            onPaint: {
                if (sheet.frame < 0 || !sheet.answer) return
                var c = getContext("2d")
                c.reset()
                ShareCard.paint(c, sheet.answer, 1, ShareLoop.clockAt(sheet.frame, ShareLoop.gifFrames))
                Qt.callLater(sheet.nextFrame)
            }
        }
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
                RowLayout {
                    visible: sheet.canLoop
                    spacing: 0
                    Repeater {
                        model: [{ id: "png", title: "Picture" }, { id: "gif", title: "GIF" }]
                        Button {
                            text: modelData.title
                            checkable: true; autoExclusive: true
                            checked: sheet.format === modelData.id
                            flat: !checked
                            onClicked: sheet.format = modelData.id
                            ToolTip.visible: hovered
                            ToolTip.text: modelData.id === "png" ? "A still picture" : "Six seconds of the card moving, that start over"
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
                    Button {
                        text: sheet.shownFormat === "gif" ? "Save GIF" : "Save PNG"
                        enabled: sheet.card !== null && !sheet.leaking && !sheet.making
                        highlighted: true
                        onClicked: sheet.make("save")
                    }
                    Button {
                        text: "Copy Image"
                        visible: sheet.helper !== null && sheet.shownFormat === "png"
                        enabled: sheet.card !== null && !sheet.leaking
                        onClicked: sheet.make("copy")
                    }
                    Button {
                        text: "Save Page"
                        visible: sheet.helper !== null
                        enabled: sheet.card !== null && !sheet.leaking && !sheet.making
                        ToolTip.visible: hovered
                        ToolTip.text: "One HTML file with the picture and its figures as text, to keep or put on a website. Nothing on it loads or runs."
                        onClicked: sheet.make("page")
                    }
                }
            }
        }
    }
}
