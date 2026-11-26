import Foundation

/// SHA-256 and HMAC-SHA-256, written out here so the Mac app and the Linux service sign mesh requests with the
/// same code and the service needs no package for it (FIPS 180-4, RFC 2104).
enum MeshCrypto {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func sha256(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var data = message
        let bits = UInt64(message.count) &* 8
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8((bits >> UInt64(shift)) & 0xff)) }

        var w = [UInt32](repeating: 0, count: 64)
        for block in stride(from: 0, to: data.count, by: 64) {
            for i in 0..<16 {
                let at = block + i * 4
                w[i] = UInt32(data[at]) << 24 | UInt32(data[at + 1]) << 16 | UInt32(data[at + 2]) << 8 | UInt32(data[at + 3])
            }
            for i in 16..<64 {
                let s0 = rotate(w[i - 15], 7) ^ rotate(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotate(w[i - 2], 17) ^ rotate(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
                let choose = (e & f) ^ (~e & g)
                let t1 = hh &+ s1 &+ choose &+ k[i] &+ w[i]
                let s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ majority
                hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
            h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        var digest: [UInt8] = []
        digest.reserveCapacity(32)
        for word in h {
            digest.append(UInt8(word >> 24))
            digest.append(UInt8((word >> 16) & 0xff))
            digest.append(UInt8((word >> 8) & 0xff))
            digest.append(UInt8(word & 0xff))
        }
        return digest
    }

    private static func rotate(_ value: UInt32, _ by: UInt32) -> UInt32 { (value >> by) | (value << (32 - by)) }

    static func hmac(key: [UInt8], message: [UInt8]) -> [UInt8] {
        var key = key.count > 64 ? sha256(key) : key
        key += [UInt8](repeating: 0, count: 64 - key.count)
        let inner = sha256(key.map { $0 ^ 0x36 } + message)
        return sha256(key.map { $0 ^ 0x5c } + inner)
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var text = [UInt8]()
        text.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: text, as: UTF8.self)
    }

    /// The signature of `message` under `key`, in hex.
    static func sign(_ message: String, key: String) -> String {
        hex(hmac(key: Array(key.utf8), message: Array(message.utf8)))
    }

    /// 32 random bytes in hex: a machine's id or its key.
    static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return hex((0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    /// Whether two signatures are the same, taking as long whichever byte differs.
    static func same(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8), b = Array(b.utf8)
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices { difference |= a[index] ^ b[index] }
        return difference == 0
    }
}

extension MeshCrypto {
    /// `data` sealed with `key` for the way between two members, whose requests are signed but not encrypted:
    /// a fresh 16-byte nonce, the data XORed with an HMAC-SHA-256 keystream (counter mode), and an HMAC-SHA-256
    /// over nonce and ciphertext, all in base64. Separate keys for the stream and the check are drawn from `key`.
    /// For what must not cross the network readable, such as an alert channel's password.
    static func seal(_ data: Data, key: String) -> String {
        var generator = SystemRandomNumberGenerator()
        let nonce = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let (streamKey, checkKey) = sealKeys(key)
        let cipher = xor(Array(data), streamKey: streamKey, nonce: nonce)
        let check = hmac(key: checkKey, message: nonce + cipher)
        return Data(nonce + cipher + check).base64EncodedString()
    }

    /// What `seal` sealed with the same key, or nil when it was sealed with another or changed on the way.
    static func open(_ sealed: String, key: String) -> Data? {
        guard let bytes = Data(base64Encoded: sealed).map(Array.init), bytes.count >= 48 else { return nil }
        let nonce = Array(bytes[0..<16]), cipher = Array(bytes[16..<(bytes.count - 32)]), check = Array(bytes[(bytes.count - 32)...])
        let (streamKey, checkKey) = sealKeys(key)
        guard same(hex(hmac(key: checkKey, message: nonce + cipher)), hex(check)) else { return nil }
        return Data(xor(cipher, streamKey: streamKey, nonce: nonce))
    }

    private static func sealKeys(_ key: String) -> (stream: [UInt8], check: [UInt8]) {
        let base = Array(key.utf8)
        return (hmac(key: base, message: Array("tokenmeter seal stream".utf8)), hmac(key: base, message: Array("tokenmeter seal check".utf8)))
    }

    private static func xor(_ bytes: [UInt8], streamKey: [UInt8], nonce: [UInt8]) -> [UInt8] {
        var out = bytes
        var block: UInt32 = 0
        var index = 0
        while index < out.count {
            let counter = [UInt8(block >> 24 & 0xff), UInt8(block >> 16 & 0xff), UInt8(block >> 8 & 0xff), UInt8(block & 0xff)]
            let stream = hmac(key: streamKey, message: nonce + counter)
            for byte in stream where index < out.count {
                out[index] ^= byte
                index += 1
            }
            block += 1
        }
        return out
    }
}
