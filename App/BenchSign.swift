import Foundation

// Signing standard run results. Each installation makes an Ed25519 key on its first standard run and signs every
// result file with it, so anyone can check that a file wasn't changed after the run. It can't show the run was
// honest; the apps say so beside it. Written out here (after TweetNaCl, public domain) because the service has no
// crypto library on Linux, and checked against the RFC 8032 test vectors in Tests/BenchTests.swift.

// MARK: - SHA-512

enum SHA512 {
    private static let k: [UInt64] = [
        0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc, 0x3956c25bf348b538, 0x59f111f1b605d019,
        0x923f82a4af194f9b, 0xab1c5ed5da6d8118, 0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
        0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694, 0xe49b69c19ef14ad2, 0xefbe4786384f25e3,
        0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65, 0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
        0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4, 0xc6e00bf33da88fc2, 0xd5a79147930aa725,
        0x06ca6351e003826f, 0x142929670a0e6e70, 0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
        0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b, 0xa2bfe8a14cf10364, 0xa81a664bbc423001,
        0xc24b8b70d0f89791, 0xc76c51a30654be30, 0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
        0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8, 0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb,
        0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3, 0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
        0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b, 0xca273eceea26619c, 0xd186b8c721c0c207,
        0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178, 0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
        0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c, 0x4cc5d4becb3e42b6, 0x597f299cfc657e2a,
        0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
    ]

    static func hash(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt64] = [0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
                           0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179]
        var data = message
        let bits = UInt64(message.count) &* 8
        data.append(0x80)
        while data.count % 128 != 112 { data.append(0) }
        data += [UInt8](repeating: 0, count: 8)
        for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8((bits >> UInt64(shift)) & 0xff)) }
        func rotr(_ x: UInt64, _ n: UInt64) -> UInt64 { (x >> n) | (x << (64 - n)) }
        var w = [UInt64](repeating: 0, count: 80)
        for chunk in stride(from: 0, to: data.count, by: 128) {
            for i in 0..<16 {
                var value: UInt64 = 0
                for j in 0..<8 { value = (value << 8) | UInt64(data[chunk + i * 8 + j]) }
                w[i] = value
            }
            for i in 16..<80 {
                let s0 = rotr(w[i - 15], 1) ^ rotr(w[i - 15], 8) ^ (w[i - 15] >> 7)
                let s1 = rotr(w[i - 2], 19) ^ rotr(w[i - 2], 61) ^ (w[i - 2] >> 6)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<80 {
                let s1 = rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41)
                let ch = (e & f) ^ (~e & g)
                let t1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ maj
                hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for value in h { for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8((value >> UInt64(shift)) & 0xff)) } }
        return out
    }
}

// MARK: - Ed25519

enum Ed25519 {
    typealias GF = [Int64]

    private static func gf(_ values: [Int64] = []) -> GF { values + [Int64](repeating: 0, count: 16 - values.count) }
    private static let gf0 = gf()
    private static let gf1 = gf([1])
    private static let curveD = gf([0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070, 0xe898, 0x7779, 0x4079, 0x8cc7,
                                    0xfe73, 0x2b6f, 0x6cee, 0x5203])
    private static let curveD2 = gf([0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0, 0xd130, 0xeef3, 0x80f2, 0x198e,
                                     0xfce7, 0x56df, 0xd9dc, 0x2406])
    private static let baseX = gf([0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c, 0xdc5c, 0xfdd6, 0xe231, 0xc0a4,
                                   0x53fe, 0xcd6e, 0x36d3, 0x2169])
    private static let baseY = gf([0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666,
                                   0x6666, 0x6666, 0x6666, 0x6666])
    private static let sqrtM1 = gf([0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43, 0xd7a7, 0x3dfb, 0x0099, 0x2b4d,
                                    0xdf0b, 0x4fc1, 0x2480, 0x2b83])
    private static let orderL: [Int64] = [0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
                                          0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10]

    private static func car(_ o: inout GF) {
        for i in 0..<16 {
            o[i] &+= 1 << 16
            let c = o[i] >> 16
            if i < 15 { o[i + 1] &+= c &- 1 } else { o[0] &+= (c &- 1) &* 38 }
            o[i] &-= c << 16
        }
    }

    private static func sel(_ p: inout GF, _ q: inout GF, _ b: Int64) {
        let c = ~(b &- 1)
        for i in 0..<16 {
            let t = c & (p[i] ^ q[i])
            p[i] ^= t
            q[i] ^= t
        }
    }

    private static func pack25519(_ n: GF) -> [UInt8] {
        var t = n
        car(&t); car(&t); car(&t)
        var m = gf()
        for _ in 0..<2 {
            m[0] = t[0] &- 0xffed
            for i in 1..<15 {
                m[i] = t[i] &- 0xffff &- ((m[i - 1] >> 16) & 1)
                m[i - 1] &= 0xffff
            }
            m[15] = t[15] &- 0x7fff &- ((m[14] >> 16) & 1)
            let b = (m[15] >> 16) & 1
            m[14] &= 0xffff
            sel(&t, &m, 1 &- b)
        }
        var o = [UInt8](repeating: 0, count: 32)
        for i in 0..<16 {
            o[2 * i] = UInt8(t[i] & 0xff)
            o[2 * i + 1] = UInt8((t[i] >> 8) & 0xff)
        }
        return o
    }

    private static func neq(_ a: GF, _ b: GF) -> Bool { pack25519(a) != pack25519(b) }
    private static func par(_ a: GF) -> Int64 { Int64(pack25519(a)[0] & 1) }

    private static func unpack25519(_ n: [UInt8]) -> GF {
        var o = gf()
        for i in 0..<16 { o[i] = Int64(n[2 * i]) + (Int64(n[2 * i + 1]) << 8) }
        o[15] &= 0x7fff
        return o
    }

    private static func add(_ a: GF, _ b: GF) -> GF { (0..<16).map { a[$0] &+ b[$0] } }
    private static func sub(_ a: GF, _ b: GF) -> GF { (0..<16).map { a[$0] &- b[$0] } }

    private static func mul(_ a: GF, _ b: GF) -> GF {
        var t = [Int64](repeating: 0, count: 31)
        for i in 0..<16 { for j in 0..<16 { t[i + j] &+= a[i] &* b[j] } }
        for i in 0..<15 { t[i] &+= 38 &* t[i + 16] }
        var o = Array(t[0..<16])
        car(&o); car(&o)
        return o
    }

    private static func square(_ a: GF) -> GF { mul(a, a) }

    private static func inverse(_ i: GF) -> GF {
        var c = i
        for a in stride(from: 253, through: 0, by: -1) {
            c = square(c)
            if a != 2 && a != 4 { c = mul(c, i) }
        }
        return c
    }

    private static func pow2523(_ i: GF) -> GF {
        var c = i
        for a in stride(from: 250, through: 0, by: -1) {
            c = square(c)
            if a != 1 { c = mul(c, i) }
        }
        return c
    }

    /// A point in extended coordinates.
    private typealias Point = [GF]

    private static func addPoints(_ p: inout Point, _ q: Point) {
        let a = mul(sub(p[1], p[0]), sub(q[1], q[0]))
        let b = mul(add(p[0], p[1]), add(q[0], q[1]))
        let c = mul(mul(p[3], q[3]), curveD2)
        var d = mul(p[2], q[2])
        d = add(d, d)
        let e = sub(b, a), f = sub(d, c), g = add(d, c), h = add(b, a)
        p[0] = mul(e, f)
        p[1] = mul(h, g)
        p[2] = mul(g, f)
        p[3] = mul(e, h)
    }

    private static func cswap(_ p: inout Point, _ q: inout Point, _ b: Int64) {
        for i in 0..<4 { sel(&p[i], &q[i], b) }
    }

    private static func pack(_ p: Point) -> [UInt8] {
        let zi = inverse(p[2])
        let tx = mul(p[0], zi), ty = mul(p[1], zi)
        var r = pack25519(ty)
        r[31] ^= UInt8(par(tx) << 7)
        return r
    }

    private static func scalarmult(_ q: Point, _ s: [UInt8]) -> Point {
        var p: Point = [gf0, gf1, gf1, gf0]
        var q = q
        for i in stride(from: 255, through: 0, by: -1) {
            let b = Int64((s[i / 8] >> UInt8(i & 7)) & 1)
            cswap(&p, &q, b)
            addPoints(&q, p)
            let copy = p
            addPoints(&p, copy)
            cswap(&p, &q, b)
        }
        return p
    }

    private static func scalarbase(_ s: [UInt8]) -> Point {
        scalarmult([baseX, baseY, gf1, mul(baseX, baseY)], s)
    }

    private static func modL(_ x: inout [Int64]) -> [UInt8] {
        for i in stride(from: 63, through: 32, by: -1) {
            var carry: Int64 = 0
            var j = i - 32
            while j < i - 12 {
                x[j] &+= carry &- 16 &* x[i] &* orderL[j - (i - 32)]
                carry = (x[j] &+ 128) >> 8
                x[j] &-= carry << 8
                j += 1
            }
            x[j] &+= carry
            x[i] = 0
        }
        var carry: Int64 = 0
        for j in 0..<32 {
            x[j] &+= carry &- (x[31] >> 4) &* orderL[j]
            carry = x[j] >> 8
            x[j] &= 255
        }
        for j in 0..<32 { x[j] &-= carry &* orderL[j] }
        var r = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 {
            x[i + 1] &+= x[i] >> 8
            r[i] = UInt8(x[i] & 255)
        }
        return r
    }

    private static func reduce(_ r: [UInt8]) -> [UInt8] {
        var x = r.map { Int64($0) }
        return modL(&x)
    }

    private static func expand(_ seed: [UInt8]) -> [UInt8] {
        var d = SHA512.hash(seed)
        d[0] &= 248
        d[31] &= 127
        d[31] |= 64
        return d
    }

    /// The public key of a 32-byte seed.
    static func publicKey(seed: [UInt8]) -> [UInt8] {
        precondition(seed.count == 32)
        return pack(scalarbase(Array(expand(seed)[0..<32])))
    }

    /// The 64-byte signature of a message.
    static func sign(_ message: [UInt8], seed: [UInt8]) -> [UInt8] {
        let d = expand(seed)
        let pk = publicKey(seed: seed)
        let r = reduce(SHA512.hash(Array(d[32..<64]) + message))
        let big = pack(scalarbase(r))
        let h = reduce(SHA512.hash(big + pk + message))
        var x = [Int64](repeating: 0, count: 64)
        for i in 0..<32 { x[i] = Int64(r[i]) }
        for i in 0..<32 { for j in 0..<32 { x[i + j] &+= Int64(h[i]) &* Int64(d[j]) } }
        return big + modL(&x)
    }

    private static func unpackneg(_ p: [UInt8]) -> Point? {
        var r: Point = [gf0, gf0, gf1, gf0]
        r[1] = unpack25519(p)
        var num = square(r[1])
        var den = mul(num, curveD)
        num = sub(num, r[2])
        den = add(r[2], den)
        let den2 = square(den), den4 = square(den2), den6 = mul(den4, den2)
        var t = mul(mul(den6, num), den)
        t = pow2523(t)
        t = mul(mul(mul(t, num), den), den)
        r[0] = mul(t, den)
        var chk = mul(square(r[0]), den)
        if neq(chk, num) { r[0] = mul(r[0], sqrtM1) }
        chk = mul(square(r[0]), den)
        if neq(chk, num) { return nil }
        if par(r[0]) == Int64(p[31] >> 7) { r[0] = sub(gf0, r[0]) }
        r[3] = mul(r[0], r[1])
        return r
    }

    /// Whether `signature` is `publicKey`'s signature of `message`.
    static func verify(_ signature: [UInt8], message: [UInt8], publicKey: [UInt8]) -> Bool {
        guard signature.count == 64, publicKey.count == 32, let q = unpackneg(publicKey) else { return false }
        let h = reduce(SHA512.hash(Array(signature[0..<32]) + publicKey + message))
        var p = scalarmult(q, h)
        addPoints(&p, scalarbase(Array(signature[32..<64])))
        return pack(p) == Array(signature[0..<32])
    }
}

// MARK: - This installation's key

/// The key this installation signs its standard runs with: a random seed kept in `bench-key` (readable by its owner
/// only), made on first use. The public key goes in every result file; the seed never leaves the machine.
enum BenchKey {
    private static var url: URL { AppPaths.support.appendingPathComponent("bench-key") }
    private static var cached: [UInt8]?

    static func seed() -> [UInt8] {
        if let cached { return cached }
        if let text = try? String(contentsOf: url, encoding: .utf8), let bytes = bytes(hex: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           bytes.count == 32 {
            cached = bytes
            return bytes
        }
        var made = [UInt8](repeating: 0, count: 32)
        var generator = SystemRandomNumberGenerator()
        for i in 0..<32 { made[i] = UInt8.random(in: 0...255, using: &generator) }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? Data(MeshCrypto.hex(made).utf8).write(to: url, options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        cached = made
        return made
    }

    static var publicKey: String { MeshCrypto.hex(Ed25519.publicKey(seed: seed())) }

    static func bytes(hex: String) -> [UInt8]? {
        let characters = Array(hex.utf8)
        guard characters.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(characters.count / 2)
        var index = 0
        while index < characters.count {
            guard let byte = UInt8(String(decoding: characters[index..<index + 2], as: UTF8.self), radix: 16) else { return nil }
            out.append(byte)
            index += 2
        }
        return out
    }
}
