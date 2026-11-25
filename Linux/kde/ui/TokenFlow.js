.pragma library

// Where a task's tokens went, laid out as the Mac app's TokenFlow.layout does: inputs in column 0, reads in column 1
// (one scale, as they total the same tokens), outputs and what was thrown away in column 2, drawn `outScale` times
// larger. Returns { nodes: [{key, column, y, height}], ribbons: [{from, to, y0, y1, height}], outScale }.
function layout(flow, height, gap, minimum) {
    gap = gap === undefined ? 8 : gap
    minimum = minimum === undefined ? 2 : minimum
    var columns = [flow.inputs, flow.reads, flow.outputs.concat(flow.waste)]
    var most = Math.max(1, Math.max.apply(null, columns.map(function (c) { return c.length }))) - 1
    var room = Math.max(1, height - gap * most)
    var scale = room / Math.max(1, flow.read)
    var outScale = flow.written > 0 ? Math.max(1, Math.min(8, Math.floor(flow.read * 0.6 / flow.written))) : 1
    var nodes = []
    columns.forEach(function (bands, column) {
        var y = 0
        var factor = column === 2 ? scale * outScale : scale
        bands.forEach(function (band) {
            var h = Math.max(minimum, band.tokens * factor)
            nodes.push({ key: band.key, column: column, y: y, height: h })
            y += h + gap
        })
    })
    function find(key, column) { return nodes.filter(function (n) { return n.key === key && n.column === column })[0] }
    var used = {}, ribbons = []
    flow.links.forEach(function (link) {
        var source = find(link.from, 0), target = find(link.to, 1)
        if (!source || !target) return
        var h = link.tokens * scale
        ribbons.push({ from: link.from, to: link.to, y0: source.y + (used["0" + link.from] || 0), y1: target.y + (used["1" + link.to] || 0), height: h })
        used["0" + link.from] = (used["0" + link.from] || 0) + h
        used["1" + link.to] = (used["1" + link.to] || 0) + h
    })
    return { nodes: nodes, ribbons: ribbons, outScale: outScale }
}

// "950", "8.5k", "214k", "1.2M", as XRay.kTokens.
function tokens(count) {
    if (count < 1000) return String(count)
    if (count < 100000) return (count / 1000).toFixed(1) + "k"
    if (count < 1000000) return Math.round(count / 1000) + "k"
    return (count / 1000000).toFixed(1) + "M"
}

function colorKey(key) {
    return { hit: "green", "new": "blue", lost: "red", thinking: "violet", answer: "teal", tool: "sky",
             cancelled: "amber", failed: "amber", cut: "amber" }[key] || "slate"
}
