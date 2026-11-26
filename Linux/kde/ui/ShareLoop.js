.pragma library

// A moving share card: the Machine Room or Gizmo card (ShareCard.js) painted again and again as its clock runs,
// six seconds that start over, saved as a GIF (every app) or an MP4 (where the browser can make H.264 video:
// the web viewer in most browsers, and the Mac app, whose sheet draws with this same file). Only the parts that
// already move on the page move here; every figure stays the frozen card's. Nothing in this file reads a name or
// a figure: it turns pixels into a file. The web viewer gets it as /view/loop.js (scripts/embed-web.sh).

var seconds = 6
// The GIF's frames: 8 hundredths of a second each, 75 in six seconds.
var gifDelay = 8
var gifFrames = 75
// The video's frames a second.
var videoRate = 30

// Whether a card moves: only the Machine Room and Gizmo do.
function moving(card) { return !!card && (card.kind === "room" || card.kind === "gizmo") }

// The clock at frame `i` of `count`, in seconds. The card painters take 0 as "still", so the loop starts just after.
function clockAt(i, count) { return 0.001 + seconds * i / count }

// MARK: GIF

// A palette of at most 255 colours for the frames sampled (arrays of RGBA bytes), by median cut over a 15-bit
// histogram, and a function from a 15-bit colour to its palette index. Index 255 is left for "unchanged".
function palette(samples) {
    var counts = new Uint32Array(32768)
    for (var s = 0; s < samples.length; s++) {
        var data = samples[s]
        for (var p = 0; p < data.length; p += 8) {
            counts[((data[p] >> 3) << 10) | ((data[p + 1] >> 3) << 5) | (data[p + 2] >> 3)]++
        }
    }
    var used = []
    for (var key = 0; key < 32768; key++) if (counts[key]) used.push(key)
    var boxes = [used]
    function channel(key, c) { return c === 0 ? key >> 10 : c === 1 ? (key >> 5) & 31 : key & 31 }
    while (boxes.length < 255) {
        // Split the box with the most pixels spread over the widest channel.
        var best = -1, bestScore = 0, bestChannel = 0
        for (var b = 0; b < boxes.length; b++) {
            var box = boxes[b]
            if (box.length < 2) continue
            var weight = 0, ranges = [[31, 0], [31, 0], [31, 0]]
            for (var i = 0; i < box.length; i++) {
                weight += counts[box[i]]
                for (var c = 0; c < 3; c++) {
                    var v = channel(box[i], c)
                    if (v < ranges[c][0]) ranges[c][0] = v
                    if (v > ranges[c][1]) ranges[c][1] = v
                }
            }
            var widest = 0
            for (c = 1; c < 3; c++) if (ranges[c][1] - ranges[c][0] > ranges[widest][1] - ranges[widest][0]) widest = c
            var spread = ranges[widest][1] - ranges[widest][0]
            if (spread === 0) continue
            // Spread counts more than weight, so small bright marks (text, dots) keep their own colours.
            var score = spread * spread * Math.sqrt(weight)
            if (score > bestScore) { bestScore = score; best = b; bestChannel = widest }
        }
        if (best < 0) break
        var split = boxes[best].slice().sort(function (x, y) { return channel(x, bestChannel) - channel(y, bestChannel) })
        var total = 0, half = 0
        for (i = 0; i < split.length; i++) total += counts[split[i]]
        var cut = 1
        for (i = 0; i < split.length - 1; i++) {
            half += counts[split[i]]
            if (half * 2 >= total) { cut = i + 1; break }
        }
        boxes.splice(best, 1, split.slice(0, cut), split.slice(cut))
    }
    var colours = []
    for (b = 0; b < boxes.length; b++) {
        var sum = [0, 0, 0], n = 0
        for (i = 0; i < boxes[b].length; i++) {
            var k = boxes[b][i], w = counts[k]
            sum[0] += ((k >> 10) * 8 + 4) * w; sum[1] += (((k >> 5) & 31) * 8 + 4) * w; sum[2] += ((k & 31) * 8 + 4) * w
            n += w
        }
        colours.push([Math.round(sum[0] / n), Math.round(sum[1] / n), Math.round(sum[2] / n)])
    }
    if (colours.length === 0) colours.push([0, 0, 0])
    var lookup = new Int16Array(32768).fill(-1)
    function index(key) {
        var known = lookup[key]
        if (known >= 0) return known
        var r = (key >> 10) * 8 + 4, g = ((key >> 5) & 31) * 8 + 4, bl = (key & 31) * 8 + 4
        var nearest = 0, distance = 1e9
        for (var j = 0; j < colours.length; j++) {
            var dr = colours[j][0] - r, dg = colours[j][1] - g, db = colours[j][2] - bl
            var d = dr * dr * 2 + dg * dg * 4 + db * db * 3
            if (d < distance) { distance = d; nearest = j }
        }
        lookup[key] = nearest
        return nearest
    }
    return { colours: colours, index: index }
}

// A growing list of bytes.
function Bytes() { this.data = new Uint8Array(1 << 16); this.length = 0 }
Bytes.prototype.push = function (byte) {
    if (this.length === this.data.length) {
        var bigger = new Uint8Array(this.data.length * 2)
        bigger.set(this.data)
        this.data = bigger
    }
    this.data[this.length++] = byte
}
Bytes.prototype.word = function (value) { this.push(value & 255); this.push((value >> 8) & 255) }
Bytes.prototype.text = function (text) { for (var i = 0; i < text.length; i++) this.push(text.charCodeAt(i)) }
Bytes.prototype.done = function () { return this.data.subarray(0, this.length) }

// GIF's LZW for 8-bit indices, written in sub-blocks of at most 255 bytes.
function lzw(out, pixels) {
    var clear = 256, end = 257, size = 9, next = 258
    var stamp = new Int32Array(4096 * 256), codes = new Int16Array(4096 * 256), generation = 1
    var block = [], bits = 0, held = 0
    function emit(code) {
        held |= code << bits
        bits += size
        while (bits >= 8) {
            block.push(held & 255)
            held >>>= 8
            bits -= 8
            if (block.length === 255) { out.push(255); for (var i = 0; i < 255; i++) out.push(block[i]); block = [] }
        }
    }
    out.push(8)
    emit(clear)
    var prefix = pixels[0]
    for (var p = 1; p < pixels.length; p++) {
        var k = pixels[p], slot = prefix * 256 + k
        if (stamp[slot] === generation) { prefix = codes[slot]; continue }
        emit(prefix)
        if (next < 4096) {
            stamp[slot] = generation
            codes[slot] = next
            if (next === (1 << size) && size < 12) size++
            next++
        } else {
            emit(clear)
            generation++
            size = 9
            next = 258
        }
        prefix = k
    }
    emit(prefix)
    emit(end)
    if (bits > 0) block.push(held & 255)
    if (block.length) { out.push(block.length); for (var i = 0; i < block.length; i++) out.push(block[i]) }
    out.push(0)
}

// A looping GIF of `count` frames, each `frame(i)` an array of width × height RGBA bytes. Only what changed from
// the frame before is written, the rest left see-through, so a mostly still card stays small.
function gif(width, height, count, frame, delay) {
    var first = frame(0)
    var samples = [first]
    var middle = frame(Math.floor(count / 2))
    samples.push(middle)
    var colours = palette(samples)
    var out = new Bytes()
    out.text("GIF89a")
    out.word(width); out.word(height)
    out.push(0xF7); out.push(0); out.push(0)
    for (var c = 0; c < 256; c++) {
        var colour = colours.colours[c] || [0, 0, 0]
        out.push(colour[0]); out.push(colour[1]); out.push(colour[2])
    }
    // Plays forever.
    out.push(0x21); out.push(0xFF); out.push(11); out.text("NETSCAPE2.0"); out.push(3); out.push(1); out.word(0); out.push(0)
    var before = null
    for (var i = 0; i < count; i++) {
        var data = i === 0 ? first : frame(i)
        var indices = new Uint8Array(width * height)
        for (var p = 0, q = 0; q < indices.length; p += 4, q++) {
            indices[q] = colours.index(((data[p] >> 3) << 10) | ((data[p + 1] >> 3) << 5) | (data[p + 2] >> 3))
        }
        var left = 0, top = 0, right = width - 1, bottom = height - 1, pixels = indices
        if (before) {
            left = width; top = height; right = -1; bottom = -1
            for (var y = 0; y < height; y++) {
                var row = y * width
                for (var x = 0; x < width; x++) {
                    if (indices[row + x] !== before[row + x]) {
                        if (x < left) left = x
                        if (x > right) right = x
                        if (y < top) top = y
                        bottom = y
                    }
                }
            }
            if (right < 0) { left = 0; top = 0; right = 0; bottom = 0 }
            var w = right - left + 1, h = bottom - top + 1
            pixels = new Uint8Array(w * h)
            for (y = 0; y < h; y++) {
                for (x = 0; x < w; x++) {
                    var at = (top + y) * width + left + x
                    pixels[y * w + x] = indices[at] === before[at] ? 255 : indices[at]
                }
            }
        }
        // Graphic control: keep the frame before under this one, index 255 see-through after the first frame.
        out.push(0x21); out.push(0xF9); out.push(4); out.push(before ? 0x05 : 0x04); out.word(delay); out.push(255); out.push(0)
        out.push(0x2C); out.word(left); out.word(top); out.word(right - left + 1); out.word(bottom - top + 1); out.push(0)
        lzw(out, pixels)
        before = indices
    }
    out.push(0x3B)
    return out.done()
}

// MARK: MP4

// One H.264 track in an MP4 file, moov first so it plays while it loads. `samples` are { data, key } in order,
// each 1/rate of a second long; `avcC` is the encoder's decoder description.
function mp4(samples, avcC, width, height, rate) {
    function u32(v) { return [(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255] }
    function u16(v) { return [(v >> 8) & 255, v & 255] }
    function chars(t) { var a = []; for (var i = 0; i < t.length; i++) a.push(t.charCodeAt(i)); return a }
    function zeros(n) { var a = []; for (var i = 0; i < n; i++) a.push(0); return a }
    function box(type, parts) {
        var body = []
        for (var i = 0; i < parts.length; i++) {
            var part = parts[i]
            for (var j = 0; j < part.length; j++) body.push(part[j])
        }
        return u32(body.length + 8).concat(chars(type), body)
    }
    function full(type, version, flags, parts) { return box(type, [[version], u32(flags).slice(1)].concat(parts)) }
    var matrix = [].concat(u32(0x10000), u32(0), u32(0), u32(0), u32(0x10000), u32(0), u32(0), u32(0), u32(0x40000000))
    var timescale = rate * 1000, delta = 1000, duration = samples.length * delta
    var millis = Math.round(samples.length * 1000 / rate)
    var sizes = [], syncs = [], total = 0
    for (var i = 0; i < samples.length; i++) {
        sizes = sizes.concat(u32(samples[i].data.length))
        if (samples[i].key) syncs = syncs.concat(u32(i + 1))
        total += samples[i].data.length
    }
    var avc = Array.prototype.slice.call(avcC)
    var sampleEntry = box("avc1", [zeros(6), u16(1), zeros(16), u16(width), u16(height), u32(0x00480000), u32(0x00480000),
                                   u32(0), u16(1), zeros(32), u16(0x18), u16(0xFFFF), box("avcC", [avc])])
    function moov(offset) {
        var stbl = box("stbl", [
            full("stsd", 0, 0, [u32(1), sampleEntry]),
            full("stts", 0, 0, [u32(1), u32(samples.length), u32(delta)]),
            full("stss", 0, 0, [u32(syncs.length / 4), syncs]),
            full("stsc", 0, 0, [u32(1), u32(1), u32(samples.length), u32(1)]),
            full("stsz", 0, 0, [u32(0), u32(samples.length), sizes]),
            full("stco", 0, 0, [u32(1), u32(offset)])
        ])
        var minf = box("minf", [full("vmhd", 0, 1, [zeros(8)]),
                                box("dinf", [full("dref", 0, 0, [u32(1), full("url ", 0, 1, [])])]), stbl])
        var mdia = box("mdia", [full("mdhd", 0, 0, [u32(0), u32(0), u32(timescale), u32(duration), u16(0x55C4), u16(0)]),
                                full("hdlr", 0, 0, [u32(0), chars("vide"), zeros(12), chars("VideoHandler"), [0]]), minf])
        var trak = box("trak", [full("tkhd", 0, 3, [u32(0), u32(0), u32(1), u32(0), u32(millis), zeros(8), u16(0), u16(0), u16(0), u16(0),
                                                   matrix, u32(width * 65536), u32(height * 65536)]), mdia])
        return box("moov", [full("mvhd", 0, 0, [u32(0), u32(0), u32(1000), u32(millis), u32(0x10000), u16(0x100), zeros(10),
                                                matrix, zeros(24), u32(2)]), trak])
    }
    var ftyp = box("ftyp", [chars("isom"), u32(512), chars("isomiso2avc1mp41")])
    var head = moov(0)
    head = moov(ftyp.length + head.length + 8)
    var file = new Uint8Array(ftyp.length + head.length + 8 + total)
    file.set(ftyp, 0)
    file.set(head, ftyp.length)
    var at = ftyp.length + head.length
    file.set(u32(total + 8).concat(chars("mdat")), at)
    at += 8
    for (i = 0; i < samples.length; i++) { file.set(samples[i].data, at); at += samples[i].data.length }
    return file
}

// MARK: Browsers (the web viewer and the Mac app's sheet)

// Whether this browser can make the video.
function canVideo() { return typeof VideoEncoder !== "undefined" && typeof VideoFrame !== "undefined" }

// The card's frames on a canvas of its own: `paint(context, clock)` draws one at the canvas's size.
function canvasFor(width, height) {
    var canvas = document.createElement("canvas")
    canvas.width = width
    canvas.height = height
    return canvas
}

// The GIF, at the card's layout size (800 by 450 for a wide card), as bytes.
function gifOf(Share, answer, onProgress) {
    Share.shrink(answer)
    var size = Share.logical(answer.card)
    var width = Math.round(size.width), height = Math.round(size.height)
    var canvas = canvasFor(width, height), c = canvas.getContext("2d", { willReadFrequently: true })
    var done = 0
    return gif(width, height, gifFrames, function (i) {
        c.setTransform(1, 0, 0, 1, 0, 0)
        c.clearRect(0, 0, width, height)
        Share.paint(c, answer, 1, clockAt(i, gifFrames))
        if (onProgress) onProgress(++done / (gifFrames + 1))
        return c.getImageData(0, 0, width, height).data
    }, gifDelay)
}

// The MP4, at the saved picture's size (1600 by 900 for a wide card), as a promise of bytes, or null when this
// browser can't make H.264 video.
function videoOf(Share, answer, onProgress) {
    if (!canVideo()) return null
    Share.shrink(answer)
    var size = Share.logical(answer.card)
    var width = Math.round(size.width * 2), height = Math.round(size.height * 2)
    var canvas = canvasFor(width, height), c = canvas.getContext("2d")
    var count = seconds * videoRate
    var config = { codec: "avc1.640028", width: width, height: height, bitrate: 6000000, framerate: videoRate, avc: { format: "avc" } }
    return VideoEncoder.isConfigSupported(config).then(function (support) {
        if (!support.supported) return null
        return new Promise(function (resolve, reject) {
            var samples = [], description = null
            var encoder = new VideoEncoder({
                output: function (chunk, meta) {
                    if (meta && meta.decoderConfig && meta.decoderConfig.description) {
                        var d = meta.decoderConfig.description
                        description = ArrayBuffer.isView(d) ? new Uint8Array(d.buffer, d.byteOffset, d.byteLength).slice() : new Uint8Array(d)
                    }
                    var data = new Uint8Array(chunk.byteLength)
                    chunk.copyTo(data)
                    samples.push({ data: data, key: chunk.type === "key" })
                },
                error: reject
            })
            encoder.configure(config)
            var i = 0
            function step() {
                var until = Math.min(count, i + 10)
                for (; i < until; i++) {
                    c.setTransform(1, 0, 0, 1, 0, 0)
                    c.clearRect(0, 0, width, height)
                    Share.paint(c, answer, 2, clockAt(i, count))
                    var frame = new VideoFrame(canvas, { timestamp: Math.round(i * 1e6 / videoRate), duration: Math.round(1e6 / videoRate) })
                    encoder.encode(frame, { keyFrame: i % (videoRate * 2) === 0 })
                    frame.close()
                }
                if (onProgress) onProgress(i / (count + 1))
                if (i < count) { setTimeout(step, 0); return }
                encoder.flush().then(function () {
                    encoder.close()
                    if (!description || samples.length === 0) { resolve(null); return }
                    resolve(mp4(samples, description, width, height, videoRate))
                }, reject)
            }
            step()
        })
    })
}
