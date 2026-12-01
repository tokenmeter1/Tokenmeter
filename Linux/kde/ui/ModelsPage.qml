import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Usage.js" as Usage
import "Look"

// Models: a row for each model that answered a request, on any machine; "Will it fit?", whether a model would
// fit on each machine before it is loaded there; and the model files each machine keeps on disk, with the ones
// nothing has asked for in a month marked (App/ModelsPage.swift, `GET /models`, `GET /models/fit`). Everything
// comes from what Tokenmeter already has: no model is loaded and nothing is sent to one.
Flickable {
    id: page
    property Backend backend
    property bool active: false

    readonly property var tones: Format.tones(palette.window)
    readonly property var room: Format.room
    readonly property string range: backend ? backend.rangeFor("models", ["all", "thisMonth", "last30Days", "last7Days", "last3Days", "today"], "last30Days") : "last30Days"
    property var report: null
    // The model "Will it fit?" is asked about ("" until one is picked: the busiest), the context (0: as it was
    // loaded), and the answer.
    property string asked: ""
    property int context: 0
    property var fit: null
    readonly property string model: asked !== "" ? asked : report && report.choices.length > 0 ? report.choices[0] : ""

    function load() { backend.get("/models?range=" + range, function (got) { if (got) page.report = got }) }
    function loadFit() {
        if (model === "") { fit = null; return }
        backend.get("/models/fit?model=" + encodeURIComponent(model) + (context > 0 ? "&context=" + context : ""), function (got) { if (got) page.fit = got })
    }
    onRangeChanged: if (active) load()
    onModelChanged: loadFit()
    onContextChanged: loadFit()
    onReportChanged: loadFit()
    Connections { target: page.backend; function onConnectedChanged() { if (page.backend.connected && page.active) page.load() } }
    Timer { interval: 15000; repeat: true; triggeredOnStart: true; running: page.active && page.backend.running; onTriggered: page.load() }

    function speed(value) { return Format.has(value) ? value.toFixed(1) : "—" }
    function percent(value) { return Format.has(value) ? Math.round(value * 100) + "%" : "—" }
    function size(bytes) {
        if (bytes >= 1e11) return (bytes / 1e9).toFixed(0) + " GB"
        if (bytes >= 1e8) return (bytes / 1e9).toFixed(1) + " GB"
        return Math.max(1, Math.round(bytes / 1e6)) + " MB"
    }
    function gigabytes(value) { return Format.has(value) ? (value >= 100 ? value.toFixed(0) : value.toFixed(1)) + " GB" : "—" }
    function idle(file) {
        return page.report !== null && Date.now() / 1000 - (Format.has(file.lastRan) ? file.lastRan : file.modified) > page.report.idleDays * 86400
    }
    function idleBytes(machine) {
        var sum = 0
        for (var i = 0; i < machine.files.length; i++) if (idle(machine.files[i])) sum += machine.files[i].bytes
        return sum
    }
    function totalBytes(machine) {
        var sum = 0
        for (var i = 0; i < machine.files.length; i++) sum += machine.files[i].bytes
        return sum
    }
    function verdictWord(verdict) { return verdict === "fits" ? "Fits" : verdict === "tight" ? "Tight" : verdict === "no" ? "Won't fit" : "Can't say" }
    function verdictColor(verdict) { return verdict === "fits" ? tones.green : verdict === "tight" ? tones.amber : verdict === "no" ? tones.red : tones.grey }
    function gradeWord(grade) { return grade === "measured" ? "measured here" : grade === "calculated" ? "worked out" : "rough estimate" }
    readonly property var contexts: [0, 8192, 16384, 32768, 65536, 131072, 262144]

    contentWidth: width
    contentHeight: column.height + 48
    clip: true
    ScrollBar.vertical: ScrollBar {}
    readonly property real columnWidth: Math.min(1180, width - 48)

    ColumnLayout {
        id: column
        x: (page.width - page.columnWidth) / 2
        y: 24
        width: page.columnWidth
        spacing: 14

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            Label { text: "Models"; font.pixelSize: Look.px(26); font.bold: true }
            Label {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                text: "Every model that answered a request, whether one would fit on a machine, and the model files on disk"
                font.pixelSize: Look.px(15); color: page.room.accent
            }
        }

        Label {
            Layout.fillWidth: true; Layout.topMargin: 60
            visible: page.report === null
            horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; opacity: Look.dim(0.6)
            text: "The Tokenmeter service hasn't answered yet."
        }

        Card {
            objectName: "modelsCard"
            name: "Models"
            Layout.fillWidth: true
            visible: page.report !== null
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    spacing: 0
                    Label { text: "Models"; font.bold: true; rightPadding: 14 }
                    Repeater {
                        model: Usage.ranges
                        Button {
                            text: modelData.title
                            checkable: true; autoExclusive: true
                            checked: page.range === modelData.id
                            onClicked: backend.setRange("models", modelData.id)
                            flat: !checked
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Label {
                        visible: page.report !== null && page.report.reading === true
                        text: "Reading saved history…"; font.pixelSize: Look.px(11); color: page.tones.amber
                    }
                }
                Table {
                    objectName: "modelsTable"
                    width: parent.width
                    visible: rows.length > 0
                    columns: [
                        { title: "Model", weight: 2.8 }, { title: "Requests", right: true }, { title: "Write tok/s", right: true, bold: true },
                        { title: "First Token", right: true }, { title: "Cache", weight: 0.8, right: true }, { title: "Tok/Wh", weight: 0.9, right: true },
                        { title: "Not Finished", weight: 1.1, right: true }, { title: "Last Ran", weight: 1.6, right: true }, { title: "Machines", weight: 1.7 }
                    ]
                    rows: (page.report ? page.report.rows : []).map(function (m) {
                        var troubled = Format.has(m.notFinished) && m.known >= 5 && m.notFinished >= 0.1
                        return [m.name, Format.grouped(m.requests), page.speed(m.typicalWrite), Format.duration(m.typicalFirstToken), page.percent(m.cacheRate),
                                Format.has(m.tokensPerWattHour) ? Format.compactTokens(Math.floor(m.tokensPerWattHour)) : "—",
                                troubled ? { text: page.percent(m.notFinished), color: page.tones.amber } : page.percent(m.notFinished),
                                Format.has(m.lastRan) ? Format.ago(m.lastRan) : "—", m.machines.length > 0 ? m.machines.join(", ") : "—"]
                    })
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                    visible: page.report !== null && page.report.rows.length === 0
                    property var entry: Usage.ranges.find(function (r) { return r.id === page.range })
                    text: "No model finished a request " + (entry ? entry.phrase : "") + "."
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "One row for each model, over every machine that shares its history. Write speed and first token are the middle request; Not Finished is the share of requests that were cut off, aborted or failed, among those that say how they ended."
                }
            }
        }

        Card {
            objectName: "fitCard"
            name: "Will it fit?"
            Layout.fillWidth: true
            visible: page.report !== null && page.report.choices.length > 0
            Column {
                width: parent.width; spacing: 12
                RowLayout {
                    width: parent.width
                    spacing: 10
                    Label { text: "Will It Fit?"; font.bold: true }
                    Item { Layout.fillWidth: true }
                    ComboBox {
                        objectName: "fitModel"
                        Accessible.name: "Model"
                        model: page.report ? page.report.choices : []
                        implicitWidth: Math.min(360, page.columnWidth * 0.4)
                        currentIndex: page.report ? Math.max(0, page.report.choices.indexOf(page.model)) : 0
                        onActivated: function (index) { page.asked = page.report.choices[index] }
                    }
                    ComboBox {
                        objectName: "fitContext"
                        Accessible.name: "Context"
                        model: page.contexts.map(function (c) { return c === 0 ? "Context as it was loaded" : Format.grouped(c) + " tokens of context" })
                        implicitWidth: 230
                        currentIndex: Math.max(0, page.contexts.indexOf(page.context))
                        onActivated: function (index) { page.context = page.contexts[index] }
                    }
                }
                Repeater {
                    model: page.fit ? page.fit.fits : []
                    Rectangle {
                        objectName: "fit:" + modelData.machineID
                        width: parent.width
                        height: line.height + 20
                        radius: 9
                        color: page.room.field; border.color: page.room.line
                        Accessible.role: Accessible.StaticText
                        Accessible.name: modelData.machine + ": " + page.verdictWord(modelData.verdict) + ". " + modelData.basis
                        RowLayout {
                            id: line
                            x: 12; y: 10
                            width: parent.width - 24
                            spacing: 12
                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                implicitWidth: 86; implicitHeight: 22; radius: 11
                                readonly property color tone: page.verdictColor(modelData.verdict)
                                color: Qt.rgba(tone.r, tone.g, tone.b, 0.16)
                                Label { anchors.centerIn: parent; text: page.verdictWord(modelData.verdict); color: parent.tone; font.pixelSize: Look.px(12); font.bold: true }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Label { text: modelData.machine; font.bold: true }
                                    Label {
                                        visible: Format.has(modelData.needGB) && modelData.roomGB > 0
                                        text: "about " + page.gigabytes(modelData.needGB) + " of " + page.gigabytes(modelData.roomGB) + " " + modelData.roomName
                                        color: page.room.soft
                                    }
                                    Label {
                                        visible: Format.has(modelData.needGB)
                                        text: "· " + page.gradeWord(modelData.grade); color: page.room.muted; font.pixelSize: Look.px(11)
                                    }
                                    Item { Layout.fillWidth: true }
                                }
                                // How much of the room it would take, where both are known.
                                Rectangle {
                                    Layout.fillWidth: true
                                    visible: Format.has(modelData.needGB) && modelData.roomGB > 0
                                    implicitHeight: 5; radius: 2.5
                                    color: page.room.raised
                                    Rectangle {
                                        width: parent.width * Math.min(1, (modelData.needGB || 0) / Math.max(0.001, modelData.roomGB))
                                        height: parent.height; radius: 2.5
                                        color: page.verdictColor(modelData.verdict)
                                    }
                                }
                                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: modelData.basis; color: page.room.muted; font.pixelSize: Look.px(12) }
                            }
                        }
                    }
                }
                Label {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Worked out from the memory each server reported while the model was loaded, and from the size of its file where it never ran. Nothing is loaded to find out. Tight means over nine tenths of the memory; a model that fits may still be slow if other programs hold memory too."
                }
            }
        }

        Repeater {
            model: page.report ? page.report.machines : []
            Card {
                id: filesCard
                objectName: "files:" + modelData.id
                name: "Model files on " + modelData.name
                Layout.fillWidth: true
                readonly property var machine: modelData
                readonly property real unused: page.idleBytes(modelData)
                Column {
                    width: parent.width; spacing: 12
                    RowLayout {
                        width: parent.width
                        spacing: 10
                        Label { text: "Model Files on " + filesCard.machine.name; font.bold: true }
                        Label {
                            visible: filesCard.machine.files.length > 0
                            text: filesCard.machine.files.length + (filesCard.machine.files.length === 1 ? " model, " : " models, ") + page.size(page.totalBytes(filesCard.machine))
                            color: page.room.muted; font.pixelSize: Look.px(12)
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            visible: filesCard.unused > 0
                            implicitHeight: 20; radius: 10; implicitWidth: unusedText.implicitWidth + 16
                            color: Qt.rgba(page.tones.amber.r, page.tones.amber.g, page.tones.amber.b, 0.14)
                            Label {
                                id: unusedText; anchors.centerIn: parent; color: page.tones.amber; font.pixelSize: Look.px(11)
                                text: page.size(filesCard.unused) + " not used in " + (page.report ? page.report.idleDays : 30) + " days"
                            }
                        }
                    }
                    Table {
                        width: parent.width
                        visible: rows.length > 0
                        columns: [
                            { title: "Model", weight: 3.2 }, { title: "Kept By", weight: 1.4 }, { title: "Size", right: true },
                            { title: "Downloaded", weight: 1.2, right: true }, { title: "Last Ran", weight: 1.6, right: true }
                        ]
                        rows: filesCard.machine.files.map(function (f) {
                            var last = Format.has(f.lastRan) ? Format.ago(f.lastRan) : "no request seen"
                            return [f.name, f.source, page.size(f.bytes), f.modified > 0 ? Format.ago(f.modified) : "—",
                                    page.idle(f) ? { text: last, color: page.tones.amber } : last]
                        })
                    }
                    Label {
                        width: parent.width; wrapMode: Text.Wrap; opacity: Look.dim(0.7)
                        visible: filesCard.machine.files.length === 0
                        text: !Format.has(filesCard.machine.scanned)
                            ? (filesCard.machine.id === "here" ? "Looking through the model folders…" : "Waiting for " + filesCard.machine.name + " to answer. It needs Tokenmeter 0.9.10 or later.")
                            : "No model files found in the folders of Ollama, LM Studio, Hugging Face or llama.cpp."
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true; wrapMode: Text.Wrap
            visible: page.report !== null
            text: "Model files are found by listing the folders of Ollama, LM Studio, the Hugging Face cache and llama.cpp and reading their sizes; no model file is opened, and Tokenmeter never deletes one. A file counts as run when a request named a model it matches."
            color: page.room.faint; font.pixelSize: Look.px(11)
        }
    }
}
