import Foundation

/// A QR code for a short text such as a link, so the Mac app, the KDE app and the command line show the same
/// picture without a library: model 2, byte mode, error correction level M, versions 1 to 20. The rules follow
/// ISO/IEC 18004; the layout of the work follows Project Nayuki's public QR code generator.
enum QRCode {
    /// Error correction codewords per block, and blocks, at level M, by version (index 0 unused).
    private static let eccPerBlock = [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26]
    private static let blockCount = [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16]
    static let maxVersion = 20

    /// The modules, row by row, true for dark, without the quiet zone around them; nil when the text is too long.
    static func encode(_ text: String) -> [[Bool]]? {
        let data = Array(text.utf8)
        guard let version = (1...maxVersion).first(where: { 4 + ($0 <= 9 ? 8 : 16) + data.count * 8 <= dataCodewords($0) * 8 }) else { return nil }
        var bits: [Bool] = []
        func append(_ value: Int, _ count: Int) {
            for shift in stride(from: count - 1, through: 0, by: -1) { bits.append((value >> shift) & 1 == 1) }
        }
        append(0b0100, 4)
        append(data.count, version <= 9 ? 8 : 16)
        for byte in data { append(Int(byte), 8) }
        let capacity = dataCodewords(version) * 8
        append(0, min(4, capacity - bits.count))
        append(0, (8 - bits.count % 8) % 8)
        var pad = 0xEC
        while bits.count < capacity {
            append(pad, 8)
            pad ^= 0xEC ^ 0x11
        }
        var codewords = [UInt8](repeating: 0, count: bits.count / 8)
        for (index, bit) in bits.enumerated() where bit { codewords[index >> 3] |= UInt8(1 << (7 - (index & 7))) }
        let all = interleaved(codewords, version: version)

        var best: [[Bool]] = []
        var bestPenalty = Int.max
        for mask in 0..<8 {
            var grid = Grid(version: version)
            grid.drawCodewords(all)
            grid.apply(mask: mask)
            grid.drawFormat(mask: mask)
            let penalty = grid.penalty()
            if penalty < bestPenalty {
                bestPenalty = penalty
                best = grid.modules
            }
        }
        return best
    }

    /// The code as text rows of "1" (dark) and "0", for JSON.
    static func rows(_ text: String) -> [String]? {
        encode(text)?.map { row in row.map { $0 ? "1" : "0" }.joined() }
    }

    /// The code drawn with half blocks for a terminal, two rows to a line, with a quiet zone of two modules
    /// (light is drawn as the block, so it reads on a dark terminal too).
    static func terminal(_ text: String) -> String? {
        guard let modules = encode(text) else { return nil }
        let quiet = 2, size = modules.count + quiet * 2
        func dark(_ x: Int, _ y: Int) -> Bool {
            let mx = x - quiet, my = y - quiet
            guard mx >= 0, my >= 0, mx < modules.count, my < modules.count else { return false }
            return modules[my][mx]
        }
        var lines: [String] = []
        for y in stride(from: 0, to: size, by: 2) {
            var line = ""
            for x in 0..<size {
                let top = !dark(x, y), bottom = y + 1 < size ? !dark(x, y + 1) : false
                line += top && bottom ? "█" : top ? "▀" : bottom ? "▄" : " "
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Sizes

    static func rawModules(_ version: Int) -> Int {
        var result = (16 * version + 128) * version + 64
        if version >= 2 {
            let aligns = version / 7 + 2
            result -= (25 * aligns - 10) * aligns - 55
            if version >= 7 { result -= 36 }
        }
        return result
    }

    static func dataCodewords(_ version: Int) -> Int {
        rawModules(version) / 8 - eccPerBlock[version] * blockCount[version]
    }

    // MARK: Error correction

    private static func interleaved(_ data: [UInt8], version: Int) -> [UInt8] {
        let blocks = blockCount[version], ecc = eccPerBlock[version]
        let raw = rawModules(version) / 8
        let short = blocks - raw % blocks
        let shortLength = raw / blocks
        let divisor = reedSolomonDivisor(degree: ecc)
        var parts: [[UInt8]] = []
        var start = 0
        for index in 0..<blocks {
            let length = shortLength - ecc + (index < short ? 0 : 1)
            var part = Array(data[start..<(start + length)])
            start += length
            let remainder = reedSolomonRemainder(part, divisor: divisor)
            if index < short { part.append(0) }
            parts.append(part + remainder)
        }
        var result: [UInt8] = []
        for column in 0..<parts[0].count {
            for (row, part) in parts.enumerated() where column != shortLength - ecc || row >= short {
                result.append(part[column])
            }
        }
        return result
    }

    private static func multiply(_ x: Int, _ y: Int) -> Int {
        var z = 0
        for shift in stride(from: 7, through: 0, by: -1) {
            z = (z << 1) ^ ((z >> 7) * 0x11D)
            z ^= ((y >> shift) & 1) * x
        }
        return z
    }

    private static func reedSolomonDivisor(degree: Int) -> [Int] {
        var result = [Int](repeating: 0, count: degree)
        result[degree - 1] = 1
        var root = 1
        for _ in 0..<degree {
            for index in 0..<degree {
                result[index] = multiply(result[index], root)
                if index + 1 < degree { result[index] ^= result[index + 1] }
            }
            root = multiply(root, 0x02)
        }
        return result
    }

    private static func reedSolomonRemainder(_ data: [UInt8], divisor: [Int]) -> [UInt8] {
        var result = [Int](repeating: 0, count: divisor.count)
        for byte in data {
            let factor = Int(byte) ^ result.removeFirst()
            result.append(0)
            for index in result.indices { result[index] ^= multiply(divisor[index], factor) }
        }
        return result.map { UInt8($0) }
    }

    // MARK: The grid

    private struct Grid {
        let version: Int
        let size: Int
        var modules: [[Bool]]
        var reserved: [[Bool]]

        init(version: Int) {
            self.version = version
            size = version * 4 + 17
            modules = Array(repeating: Array(repeating: false, count: size), count: size)
            reserved = modules
            for index in 0..<size {
                set(6, index, index % 2 == 0)
                set(index, 6, index % 2 == 0)
            }
            finder(3, 3)
            finder(size - 4, 3)
            finder(3, size - 4)
            let places = alignments()
            let last = places.count - 1
            for (i, x) in places.enumerated() {
                for (j, y) in places.enumerated() where !(i == 0 && j == 0) && !(i == 0 && j == last) && !(i == last && j == 0) {
                    alignment(x, y)
                }
            }
            drawFormat(mask: 0)
            drawVersion()
        }

        mutating func set(_ x: Int, _ y: Int, _ dark: Bool) {
            modules[y][x] = dark
            reserved[y][x] = true
        }

        private mutating func finder(_ cx: Int, _ cy: Int) {
            for dy in -4...4 {
                for dx in -4...4 {
                    let x = cx + dx, y = cy + dy
                    guard x >= 0, y >= 0, x < size, y < size else { continue }
                    let distance = max(abs(dx), abs(dy))
                    set(x, y, distance != 2 && distance != 4)
                }
            }
        }

        private mutating func alignment(_ cx: Int, _ cy: Int) {
            for dy in -2...2 {
                for dx in -2...2 { set(cx + dx, cy + dy, max(abs(dx), abs(dy)) != 1) }
            }
        }

        private func alignments() -> [Int] {
            guard version > 1 else { return [] }
            let count = version / 7 + 2
            let step = (version * 8 + count * 3 + 5) / (count * 4 - 4) * 2
            var result = [6]
            var place = size - 7
            for _ in 0..<(count - 1) {
                result.insert(place, at: 1)
                place -= step
            }
            return result
        }

        mutating func drawFormat(mask: Int) {
            // Level M is 00.
            let data = mask
            var remainder = data
            for _ in 0..<10 { remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537) }
            let bits = (data << 10 | remainder) ^ 0x5412
            func bit(_ index: Int) -> Bool { (bits >> index) & 1 == 1 }
            for index in 0...5 { set(8, index, bit(index)) }
            set(8, 7, bit(6))
            set(8, 8, bit(7))
            set(7, 8, bit(8))
            for index in 9..<15 { set(14 - index, 8, bit(index)) }
            for index in 0..<8 { set(size - 1 - index, 8, bit(index)) }
            for index in 8..<15 { set(8, size - 15 + index, bit(index)) }
            set(8, size - 8, true)
        }

        private mutating func drawVersion() {
            guard version >= 7 else { return }
            var remainder = version
            for _ in 0..<12 { remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25) }
            let bits = version << 12 | remainder
            for index in 0..<18 {
                let dark = (bits >> index) & 1 == 1
                let a = size - 11 + index % 3, b = index / 3
                set(a, b, dark)
                set(b, a, dark)
            }
        }

        mutating func drawCodewords(_ data: [UInt8]) {
            var index = 0
            var right = size - 1
            while right >= 1 {
                if right == 6 { right = 5 }
                for vertical in 0..<size {
                    for side in 0..<2 {
                        let x = right - side
                        let upward = (right + 1) & 2 == 0
                        let y = upward ? size - 1 - vertical : vertical
                        if !reserved[y][x], index < data.count * 8 {
                            modules[y][x] = (data[index >> 3] >> (7 - (index & 7))) & 1 == 1
                            index += 1
                        }
                    }
                }
                right -= 2
            }
        }

        mutating func apply(mask: Int) {
            for y in 0..<size {
                for x in 0..<size where !reserved[y][x] {
                    let flip: Bool
                    switch mask {
                    case 0: flip = (x + y) % 2 == 0
                    case 1: flip = y % 2 == 0
                    case 2: flip = x % 3 == 0
                    case 3: flip = (x + y) % 3 == 0
                    case 4: flip = (x / 3 + y / 2) % 2 == 0
                    case 5: flip = x * y % 2 + x * y % 3 == 0
                    case 6: flip = (x * y % 2 + x * y % 3) % 2 == 0
                    default: flip = ((x + y) % 2 + x * y % 3) % 2 == 0
                    }
                    if flip { modules[y][x].toggle() }
                }
            }
        }

        /// How hard the code is to read with this mask: runs of one colour, 2x2 blocks, finder-like patterns
        /// and how far the dark share is from half.
        func penalty() -> Int {
            var result = 0
            func lines(_ horizontal: Bool) -> [[Bool]] {
                horizontal ? modules : (0..<size).map { x in (0..<size).map { y in modules[y][x] } }
            }
            for horizontal in [true, false] {
                for line in lines(horizontal) {
                    var run = 1
                    for index in 1..<size {
                        if line[index] == line[index - 1] {
                            run += 1
                        } else {
                            if run >= 5 { result += run - 2 }
                            run = 1
                        }
                    }
                    if run >= 5 { result += run - 2 }
                    let pattern: [Bool] = [true, false, true, true, true, false, true]
                    if size >= 11 {
                        for start in 0...(size - 7) where Array(line[start..<(start + 7)]) == pattern {
                            let before = start >= 4 && !line[(start - 4)..<start].contains(true)
                            let after = start + 11 <= size && !line[(start + 7)..<(start + 11)].contains(true)
                            if before || after { result += 40 }
                        }
                    }
                }
            }
            for y in 0..<(size - 1) {
                for x in 0..<(size - 1) {
                    let colour = modules[y][x]
                    if modules[y][x + 1] == colour, modules[y + 1][x] == colour, modules[y + 1][x + 1] == colour { result += 3 }
                }
            }
            let dark = modules.reduce(0) { $0 + $1.filter { $0 }.count }
            let total = size * size
            let k = (abs(dark * 20 - total * 10) + total - 1) / total - 1
            result += max(0, k) * 10
            return result
        }
    }
}
