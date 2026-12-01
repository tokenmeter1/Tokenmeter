import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Format.js" as Format
import "Look"

// The detail an engine gives beyond its server card, laid out like MTPLX's own dashboard: speculative decoding by
// depth, the latest request (speeds, time to first token, context window), where decoding time went, the prompt
// cache, tool-call parsing, then the latest requests. The same as the Mac app's EngineDetails; each panel shows
// only when the engine reports its figures.
Card {
    id: details
    // The state colours, light or dark as the desktop is.
    readonly property var tones: Format.tones(palette.window)
    property var server
    // Where the folded cards are kept; without one the card can't fold.
    property var backend: null
    // The name the card is folded under, as on ServerCard.
    property string foldKey: "details:" + (server ? server.id : "")
    // The machine that reports this server, for a badge; "" for one this computer watches.
    property string machine: ""
    readonly property bool folded: backend ? backend.isFolded(foldKey) : false
    readonly property var extras: server.extras || {}
    readonly property var requests: server.requests || []
    readonly property var latest: requests.length > 0 ? requests[requests.length - 1] : null
    readonly property var speculation: extras.speculation || null
    readonly property var cache: extras.cache || null
    readonly property var parsing: extras.toolParsing || null
    readonly property var breakdown: extras.decodeBreakdown || []
    // Every panel in the grid is a fixed, narrow box, so several sit side by side and a lone one doesn't stretch.
    readonly property int panelWidth: 200
    readonly property int columns: Math.max(1, Math.floor((width - 40 + 12) / (panelWidth + 12)))

    function percent(share) { return (share * 100).toFixed(0) + "%" }
    function ms(value) { return Format.has(value) ? Format.duration(value / 1000) : "—" }
    function promptSpeed(r) { return r.prefillMs > 0 && r.prompt > r.cached ? (r.prompt - r.cached) * 1000 / r.prefillMs : null }
    function gb(bytes) { return (bytes / 1073741824).toFixed(1) + " GB" }

    component Title: Label { font.pixelSize: Look.px(10); font.weight: Font.DemiBold; font.letterSpacing: 0.8; opacity: Look.dim(0.6); font.capitalization: Font.AllUppercase }
    component Big: Label { font.pixelSize: Look.px(24); font.weight: Font.DemiBold; font.family: "monospace" }
    component Row2: ColumnLayout {
        property string label
        property string value
        property color tint: "transparent"
        Layout.fillWidth: true
        spacing: 4
        RowLayout {
            Layout.fillWidth: true
            Rectangle { visible: tint.a > 0; width: 7; height: 7; radius: 3.5; color: tint }
            Label { text: label; font.pixelSize: Look.px(11); opacity: Look.dim(0.65); Layout.fillWidth: true; elide: Text.ElideRight }
            Label { text: value; font.pixelSize: Look.px(11); font.family: "monospace"; font.weight: Font.Medium }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.08) }
    }
    component Panel: Card { padding: 12; Layout.preferredWidth: details.panelWidth; Layout.maximumWidth: details.panelWidth; Layout.alignment: Qt.AlignTop }
    component Key: Row {
        property string label
        property string value
        property color tint
        spacing: 4
        Rectangle { width: 8; height: 8; radius: 2; color: tint; anchors.verticalCenter: parent.verticalCenter }
        Label { text: label; font.pixelSize: Look.px(10); opacity: Look.dim(0.65) }
        Label { text: value; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; font.family: "monospace" }
    }

    ColumnLayout {
        width: parent.width
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            Label { text: server.engine + " Details"; font.bold: true }
            Item { Layout.fillWidth: true }
            Label {
                text: (details.machine !== "" ? details.machine + "  ·  " : "") + server.model + "  ·  :" + server.port
                font.pixelSize: Look.px(11); opacity: Look.dim(0.6); elide: Text.ElideMiddle
            }
            FoldButton {
                visible: !!details.backend
                folded: details.folded
                onToggled: details.backend.toggleFold(details.foldKey)
            }
        }

        // Speculative decoding.
        Panel {
            visible: !!details.speculation && !details.folded
            ColumnLayout {
                id: spec
                width: parent.width; spacing: 12
                readonly property var s: details.speculation || {}
                readonly property var drafted: s.draftedByDepth || []
                readonly property var accepted: s.acceptedByDepth || []
                readonly property var probability: s.acceptProbabilityByDepth || []
                readonly property var recent: s.recentAcceptance || []
                Title { text: "Speculative Decoding" }
                Label {
                    Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6)
                    text: "Tokens drafted ahead, verified and committed per pass of the main model" + (spec.s.scope ? " (" + spec.s.scope + ")" : "")
                }
                GridLayout {
                    Layout.fillWidth: true
                    columns: details.width > 760 ? 3 : 1
                    columnSpacing: 24; rowSpacing: 16

                    ColumnLayout {
                        Layout.fillWidth: true; Layout.alignment: Qt.AlignTop; spacing: 6
                        Row {
                            spacing: 4; visible: Format.has(spec.s.tokensPerPass)
                            Label { id: perPass; text: Format.fixed(spec.s.tokensPerPass, 2); font.pixelSize: Look.px(32); font.weight: Font.DemiBold }
                            Label { text: "tok / pass"; opacity: Look.dim(0.6); anchors.baseline: perPass.baseline }
                        }
                        Repeater {
                            model: {
                                var s = spec.s, rows = []
                                if (Format.has(s.drafted) && s.drafted > 0 && Format.has(s.accepted)) rows.push(["Overall acceptance", (Math.min(1, s.accepted / s.drafted) * 100).toFixed(1) + "%"])
                                if (Format.has(s.drafted)) rows.push(["Drafted tokens", Format.grouped(s.drafted)])
                                if (Format.has(s.accepted)) rows.push(["Accepted tokens", Format.grouped(s.accepted)])
                                if (Format.has(s.bonus)) rows.push(["Bonus tokens", Format.grouped(s.bonus)])
                                if (Format.has(s.corrections)) rows.push(["Correction tokens", Format.grouped(s.corrections)])
                                if (Format.has(s.verifyCalls)) rows.push(["Verify calls", Format.grouped(s.verifyCalls)])
                                if (Format.has(s.depth)) rows.push(["Draft depth", String(s.depth)])
                                return rows
                            }
                            Row2 { label: modelData[0]; value: modelData[1] }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.alignment: Qt.AlignTop; spacing: 14
                        visible: spec.accepted.length > 0
                        Repeater {
                            model: spec.accepted.length
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 5
                                id: depthRow
                                readonly property int a: spec.accepted[index]
                                readonly property int d: index < spec.drafted.length ? spec.drafted[index] : 0
                                readonly property var p: index < spec.probability.length ? spec.probability[index] : null
                                RowLayout {
                                    Layout.fillWidth: true
                                    Label { text: "Depth " + (index + 1); font.weight: Font.Medium; Layout.fillWidth: true }
                                    Label {
                                        font.pixelSize: Look.px(11); font.family: "monospace"
                                        text: depthRow.a + (depthRow.d > 0 ? " of " + depthRow.d + " accepted · " + details.percent(depthRow.a / depthRow.d) : " accepted")
                                    }
                                }
                                StackedBar {
                                    Layout.fillWidth: true; barHeight: 16; visible: depthRow.d > 0
                                    parts: [{ value: depthRow.a, color: details.tones.blue }, { value: Math.max(0, depthRow.d - depthRow.a), color: details.tones.blueSoft }]
                                }
                                Meter {
                                    Layout.fillWidth: true; visible: depthRow.p !== null
                                    title: "mean accept probability"; fraction: depthRow.p || 0; value: details.percent(depthRow.p || 0); tint: details.tones.blue
                                }
                            }
                        }
                        Row {
                            spacing: 12
                            Key { label: "accepted"; value: ""; tint: details.tones.blue }
                            Key { label: "drafted, not accepted"; value: ""; tint: details.tones.blueSoft }
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.alignment: Qt.AlignTop; spacing: 6
                        visible: spec.recent.length > 1
                        Label { text: "Acceptance rate, recent requests"; font.pixelSize: Look.px(12); font.weight: Font.Medium }
                        Sparkline { about: "Acceptance rate, recent requests"; Layout.fillWidth: true; values: spec.recent; maximum: 1; tint: details.tones.blue }
                        Label {
                            font.pixelSize: Look.px(10); opacity: Look.dim(0.6)
                            readonly property var r: spec.recent
                            text: r.length > 0 ? "last " + r.length + " requests · min " + details.percent(Math.min.apply(null, r)) + " · max " + details.percent(Math.max.apply(null, r)) : ""
                        }
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            visible: !details.folded && (details.requests.length > 0 || details.breakdown.length > 0 || !!details.cache || !!details.parsing)
            columns: details.columns
            columnSpacing: 12; rowSpacing: 12

            Panel {
                id: decodePanel
                readonly property var values: details.requests.filter(function (r) { return r.tokensPerSecond > 0 }).map(function (r) { return r.tokensPerSecond })
                visible: values.length > 0
                ColumnLayout {
                    width: parent.width; spacing: 8
                    Title { text: "Decode Throughput" }
                    Row { spacing: 4; Big { id: decode; text: decodePanel.values.length ? decodePanel.values[decodePanel.values.length - 1].toFixed(1) : "—" } Label { text: "tok/s"; opacity: Look.dim(0.6); anchors.baseline: decode.baseline } }
                    Sparkline { about: "Writing speed, recent requests"; Layout.fillWidth: true; values: decodePanel.values }
                    Label { text: "latest request; the line shows the last " + decodePanel.values.length; font.pixelSize: Look.px(10); opacity: Look.dim(0.6) }
                }
            }
            Panel {
                id: prefillPanel
                readonly property var values: details.requests.map(details.promptSpeed).filter(function (v) { return v !== null })
                visible: values.length > 0
                ColumnLayout {
                    width: parent.width; spacing: 8
                    Title { text: "Prefill Throughput" }
                    Row { spacing: 4; Big { id: prefill; text: prefillPanel.values.length ? prefillPanel.values[prefillPanel.values.length - 1].toFixed(0) : "—" } Label { text: "tok/s"; opacity: Look.dim(0.6); anchors.baseline: prefill.baseline } }
                    Sparkline { about: "Prompt reading speed, recent requests"; Layout.fillWidth: true; values: prefillPanel.values }
                    Label { text: "latest request; the line shows the last " + prefillPanel.values.length; font.pixelSize: Look.px(10); opacity: Look.dim(0.6) }
                }
            }
            Panel {
                id: firstPanel
                readonly property var values: details.requests.map(function (r) { return Format.has(r.firstTokenMs) ? r.firstTokenMs : r.prefillMs })
                    .filter(function (v) { return Format.has(v) && v > 0 }).map(function (v) { return v / 1000 })
                visible: values.length > 0
                ColumnLayout {
                    width: parent.width; spacing: 8
                    Title { text: "Time to First Token" }
                    Big { text: firstPanel.values.length ? Format.duration(firstPanel.values[firstPanel.values.length - 1]) : "—" }
                    Sparkline { about: "Time to first token, recent requests"; Layout.fillWidth: true; values: firstPanel.values }
                    Row2 { visible: !!details.latest && details.latest.decodeMs > 0; label: "Decode elapsed"; value: details.latest ? details.ms(details.latest.decodeMs) : "" }
                    Row2 { visible: !!details.latest && Format.has(details.latest.totalMs); label: "Request total"; value: details.latest ? details.ms(details.latest.totalMs) : "" }
                }
            }
            Panel {
                id: ctxPanel
                readonly property var r: details.latest
                readonly property int window: details.server.usableContext || 0
                visible: !!r && window > 0 && r.prompt > 0
                ColumnLayout {
                    id: context
                    width: parent.width; spacing: 8
                    readonly property var r: ctxPanel.r || ({ prompt: 0, cached: 0, output: 0 })
                    readonly property int window: Math.max(1, ctxPanel.window)
                    readonly property int used: r.prompt + r.output
                    readonly property int fresh: Math.max(0, r.prompt - r.cached)
                    Title { text: "Context Window" }
                    Row { spacing: 4; Big { id: used; text: Format.compactTokens(context.used) } Label { text: "/ " + Format.shortTokens(context.window) + " tok"; opacity: Look.dim(0.6); anchors.baseline: used.baseline } }
                    Meter { Layout.fillWidth: true; title: (parent.used / parent.window * 100).toFixed(1) + "% used of " + Format.grouped(parent.window); fraction: parent.used / parent.window; tint: details.tones.blue }
                    StackedBar {
                        Layout.fillWidth: true
                        parts: [{ value: parent.r.cached, color: details.tones.blueSoft }, { value: parent.fresh, color: details.tones.blue }, { value: parent.r.output, color: details.tones.violet }]
                    }
                    Flow {
                        Layout.fillWidth: true; spacing: 10
                        Key { label: "cached"; value: Format.compactTokens(context.r.cached); tint: details.tones.blueSoft }
                        Key { label: "fresh prefill"; value: Format.compactTokens(context.fresh); tint: details.tones.blue }
                        Key { label: "reply"; value: Format.compactTokens(context.r.output); tint: details.tones.violet }
                    }
                    Row2 { visible: Format.has(parent.r.messages); label: "Messages"; value: String(parent.r.messages) }
                    Row2 { visible: Format.has(parent.r.thinkingTokens); label: "Thinking tokens"; value: Format.grouped(parent.r.thinkingTokens || 0) }
                }
            }
            Panel {
                visible: details.breakdown.length > 0
                ColumnLayout {
                    id: split
                    width: parent.width; spacing: 8
                    readonly property var colors: Format.series(palette.window)
                    readonly property real total: details.breakdown.reduce(function (sum, p) { return sum + p.seconds }, 0)
                    Title { text: "Verify-Time Breakdown" }
                    Label { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Look.px(11); opacity: Look.dim(0.6); text: "Where the latest request's decoding went, as a share of the measured parts (they can overlap the wall clock)" }
                    StackedBar {
                        Layout.fillWidth: true
                        parts: details.breakdown.map(function (p, i) { return { value: p.seconds, color: split.colors[i % split.colors.length] } })
                    }
                    Repeater {
                        model: details.breakdown
                        Row2 {
                            label: modelData.name; tint: split.colors[index % split.colors.length]
                            value: Format.duration(modelData.seconds) + (split.total > 0 ? "   " + (modelData.seconds / split.total * 100).toFixed(1) + "%" : "")
                        }
                    }
                }
            }
            Panel {
                visible: !!details.cache
                ColumnLayout {
                    id: cachePanel
                    width: parent.width; spacing: 8
                    readonly property var c: details.cache || {}
                    Title { text: "KV Cache" }
                    Flow {
                        Layout.fillWidth: true; spacing: 6
                        Repeater {
                            model: {
                                var c = cachePanel.c, chips = []
                                if (c.source) chips.push({ text: c.source.toUpperCase() + " CACHE", color: details.tones.blue })
                                if (Format.has(c.hit)) chips.push(c.hit ? { text: "SESSION HIT", color: details.tones.green } : { text: "MISS", color: details.tones.amber })
                                if (c.ssdHit === true) chips.push({ text: "SSD HIT", color: details.tones.green })
                                return chips
                            }
                            Rectangle {
                                radius: 5; color: Qt.rgba(0, 0, 0, 0); border.color: modelData.color; border.width: 1
                                width: chip.implicitWidth + 14; height: chip.implicitHeight + 6
                                Label { id: chip; anchors.centerIn: parent; text: modelData.text; color: modelData.color; font.pixelSize: Look.px(10); font.weight: Font.DemiBold; font.letterSpacing: 0.6 }
                            }
                        }
                    }
                    Repeater {
                        model: {
                            var c = cachePanel.c, rows = []
                            if (Format.has(c.cachedTokens)) rows.push(["Cached tokens", Format.compactTokens(c.cachedTokens)])
                            if (Format.has(c.restoreSeconds)) rows.push(["Restore time", Format.duration(c.restoreSeconds)])
                            if (c.missReason && c.hit !== true) rows.push(["Miss reason", c.missReason])
                            if (Format.has(c.ssdHit)) rows.push(["SSD cache hit", c.ssdHit ? "yes" : "no"])
                            if (Format.has(c.ssdCachedTokens)) rows.push(["SSD cached tokens", Format.compactTokens(c.ssdCachedTokens)])
                            if (c.ssdRestoreSeconds > 0) rows.push(["SSD restore time", Format.duration(c.ssdRestoreSeconds)])
                            if (Format.has(c.hits)) {
                                var total = c.hits + (c.misses || 0)
                                rows.push(["Prefix hits", Format.grouped(c.hits) + (total > 0 ? " (" + (c.hits / total * 100).toFixed(0) + "%)" : "")])
                            }
                            if (Format.has(c.misses)) rows.push(["Cold misses", Format.grouped(c.misses)])
                            if (Format.has(c.entries)) rows.push(["Entries", Format.grouped(c.entries)])
                            if (Format.has(c.memoryBytes)) rows.push(["In memory", details.gb(c.memoryBytes)])
                            if (Format.has(c.diskBytes) && !Format.has(c.diskLimitBytes)) rows.push(["On disk", details.gb(c.diskBytes)])
                            return rows
                        }
                        Row2 { label: modelData[0]; value: modelData[1] }
                    }
                    // The SSD tier: its figure on the label's line and the bar below, to fit the narrow panel.
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 5
                        visible: Format.has(cachePanel.c.diskBytes) && cachePanel.c.diskLimitBytes > 0
                        readonly property real fraction: cachePanel.c.diskLimitBytes > 0 ? Math.min(1, cachePanel.c.diskBytes / cachePanel.c.diskLimitBytes) : 0
                        RowLayout {
                            Layout.fillWidth: true
                            Label { text: "SSD cache"; font.pixelSize: Look.px(11); opacity: Look.dim(0.65); Layout.fillWidth: true; elide: Text.ElideRight }
                            Label {
                                text: cachePanel.c.diskLimitBytes > 0 ? (cachePanel.c.diskBytes / 1073741824).toFixed(1) + " / " + (cachePanel.c.diskLimitBytes / 1073741824).toFixed(0) + " GB" : ""
                                font.pixelSize: Look.px(11); font.family: "monospace"; font.weight: Font.Medium
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true; height: 6; radius: 3
                            color: Qt.rgba(palette.text.r, palette.text.g, palette.text.b, 0.12)
                            Rectangle { width: parent.parent.fraction * parent.width; height: parent.height; radius: 3; color: details.tones.blue }
                        }
                    }
                }
            }
            Panel {
                visible: !!details.parsing
                ColumnLayout {
                    id: tools
                    width: parent.width; spacing: 8
                    readonly property var p: details.parsing || { clean: 0, fallback: 0 }
                    readonly property int total: p.clean + p.fallback
                    Title { text: "Tool-Call Parsing" }
                    Row {
                        spacing: 4; visible: tools.total > 0
                        Big { id: clean; text: tools.total > 0 ? (tools.p.clean / tools.total * 100).toFixed(1) + "%" : "—" }
                        Label { text: "clean"; opacity: Look.dim(0.6); anchors.baseline: clean.baseline }
                    }
                    StackedBar { Layout.fillWidth: true; parts: [{ value: parent.p.clean, color: details.tones.green }, { value: parent.p.fallback, color: details.tones.red }] }
                    Row2 { label: "Clean parses"; value: Format.grouped(parent.p.clean); tint: details.tones.green }
                    Row2 { label: "Fallback parses"; value: Format.grouped(parent.p.fallback); tint: details.tones.red }
                    Row2 { visible: parent.p.unknownTool > 0; label: "Unknown tool name"; value: String(parent.p.unknownTool || 0); tint: details.tones.red }
                    Row2 { visible: parent.p.malformed > 0; label: "Malformed call"; value: String(parent.p.malformed || 0); tint: details.tones.red }
                    Row2 { visible: parent.p.unclosed > 0; label: "Unclosed call"; value: String(parent.p.unclosed || 0); tint: details.tones.red }
                }
            }
        }

        // The latest requests, newest first, with the columns only some engines fill shown when any row has them.
        Table {
            Layout.fillWidth: true
            visible: details.requests.length > 0 && !details.folded
            readonly property var newest: details.requests.slice().reverse()
            function any(field) { return details.requests.some(function (r) { return Format.has(r[field]) }) }
            readonly property var picked: {
                var all = [
                    { title: "Time", weight: 1.1, cell: function (r) { return Format.clock(r.time) } },
                    { title: "Client", weight: 1.1, cell: function (r) { return r.client || "—" } },
                    { title: "Prompt", weight: 1, right: true, cell: function (r) { return Format.compactTokens(r.prompt) } },
                    { title: "Cache", weight: 0.8, right: true, cell: function (r) { return r.prompt > 0 ? (r.cached / r.prompt * 100).toFixed(0) + "%" : "0%" } },
                    { title: "First", weight: 0.9, right: true, cell: function (r) { return details.ms(Format.has(r.firstTokenMs) ? r.firstTokenMs : r.prefillMs) } },
                    { title: "Out", weight: 0.8, right: true, cell: function (r) { return Format.grouped(r.output) } },
                    { title: "Tok/s", weight: 0.8, right: true, bold: true, cell: function (r) { return Number(r.tokensPerSecond).toFixed(1) } }
                ]
                if (any("totalMs")) all.push({ title: "Took", weight: 0.9, right: true, cell: function (r) { return details.ms(r.totalMs) } })
                if (any("acceptance")) all.push({ title: "Accept", weight: 0.8, right: true, cell: function (r) { return Format.has(r.acceptance) ? details.percent(r.acceptance) : "—" } })
                if (details.requests.some(function (r) { return r.toolCalls > 0 })) all.push({ title: "Tools", weight: 0.6, right: true, cell: function (r) { return Format.has(r.toolCalls) ? String(r.toolCalls) : "—" } })
                if (any("messages")) all.push({ title: "Msgs", weight: 0.6, right: true, cell: function (r) { return Format.has(r.messages) ? String(r.messages) : "—" } })
                all.push({ title: "Finish", weight: 0.9, cell: function (r) { return r.finish || "—" } })
                if (any("session")) all.push({ title: "Session", weight: 1, cell: function (r) { return r.session || "—" } })
                return all
            }
            columns: picked
            rows: newest.slice(0, 16).map(function (r) { return picked.map(function (c) { return c.cell(r) }) })
        }
    }
}
