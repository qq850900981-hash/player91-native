import Foundation
import CryptoKit

enum CryptoBox {
    private static let sbox: [UInt8] = [
        0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
        0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
        0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
        0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
        0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
        0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
        0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
        0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
        0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
        0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
        0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
        0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
        0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
        0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
        0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
        0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
    ]
    private static let invSbox: [UInt8] = [
        0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
        0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
        0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
        0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
        0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
        0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
        0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
        0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
        0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
        0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
        0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
        0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
        0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
        0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
        0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
        0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
    ]
    private static let rcon: [UInt8] = [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36, 0x6c]

    private static func expandKey(_ key: [UInt8]) -> (keys: [UInt8], nr: Int) {
        let nk = key.count / 4
        let nr = nk + 6
        let total = 16 * (nr + 1)
        var w = [UInt8](repeating: 0, count: total)
        for i in 0..<min(key.count, 32) { w[i] = key[i] }
        var i = nk * 4
        while i < total {
            let wordIdx = i / 4
            var t0 = w[i - 4], t1 = w[i - 3], t2 = w[i - 2], t3 = w[i - 1]
            if wordIdx % nk == 0 {
                let a = t0
                t0 = sbox[Int(t1)] ^ rcon[min(wordIdx / nk, rcon.count - 1)]
                t1 = sbox[Int(t2)]
                t2 = sbox[Int(t3)]
                t3 = sbox[Int(a)]
            } else if nk > 6 && wordIdx % nk == 4 {
                t0 = sbox[Int(t0)]; t1 = sbox[Int(t1)]; t2 = sbox[Int(t2)]; t3 = sbox[Int(t3)]
            }
            w[i]     = w[i - nk * 4]     ^ t0
            w[i + 1] = w[i - nk * 4 + 1] ^ t1
            w[i + 2] = w[i - nk * 4 + 2] ^ t2
            w[i + 3] = w[i - nk * 4 + 3] ^ t3
            i += 4
        }
        return (w, nr)
    }

    private static func xtime(_ x: UInt8) -> UInt8 {
        return (x & 0x80) != 0 ? ((x << 1) ^ 0x1b) : (x << 1)
    }

    private static func gfMul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var aa = a, bb = b, p: UInt8 = 0
        for _ in 0..<8 {
            if bb & 1 != 0 { p ^= aa }
            aa = xtime(aa)
            bb >>= 1
        }
        return p
    }

    private static func encryptBlock(_ inp: [UInt8], _ w: [UInt8], _ nr: Int) -> [UInt8] {
        var s = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { s[i] = inp[i] ^ w[i] }
        for r in 1..<nr {
            for i in 0..<16 { s[i] = sbox[Int(s[i])] }
            let t = s
            for rr in 1..<4 {
                for c in 0..<4 { s[rr + 4 * c] = t[rr + 4 * ((c + rr) % 4)] }
            }
            for c in 0..<4 {
                let b = 4 * c
                let a0 = s[b], a1 = s[b + 1], a2 = s[b + 2], a3 = s[b + 3]
                s[b]     = xtime(a0) ^ (xtime(a1) ^ a1) ^ a2 ^ a3
                s[b + 1] = a0 ^ xtime(a1) ^ (xtime(a2) ^ a2) ^ a3
                s[b + 2] = a0 ^ a1 ^ xtime(a2) ^ (xtime(a3) ^ a3)
                s[b + 3] = (xtime(a0) ^ a0) ^ a1 ^ a2 ^ xtime(a3)
            }
            for i in 0..<16 { s[i] ^= w[r * 16 + i] }
        }
        for i in 0..<16 { s[i] = sbox[Int(s[i])] }
        let t = s
        for rr in 1..<4 {
            for c in 0..<4 { s[rr + 4 * c] = t[rr + 4 * ((c + rr) % 4)] }
        }
        for i in 0..<16 { s[i] ^= w[nr * 16 + i] }
        return s
    }

    private static func decryptBlock(_ inp: [UInt8], _ w: [UInt8], _ nr: Int) -> [UInt8] {
        var s = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { s[i] = inp[i] ^ w[nr * 16 + i] }
        if nr > 1 {
            for r in stride(from: nr - 1, through: 1, by: -1) {
                let t = s
                for rr in 1..<4 {
                    for c in 0..<4 { s[rr + 4 * c] = t[rr + 4 * ((c - rr + 4) % 4)] }
                }
                for i in 0..<16 { s[i] = invSbox[Int(s[i])] }
                for i in 0..<16 { s[i] ^= w[r * 16 + i] }
                for c in 0..<4 {
                    let b = 4 * c
                    let a0 = s[b], a1 = s[b + 1], a2 = s[b + 2], a3 = s[b + 3]
                    s[b]     = gfMul(a0, 14) ^ gfMul(a1, 11) ^ gfMul(a2, 13) ^ gfMul(a3, 9)
                    s[b + 1] = gfMul(a0, 9)  ^ gfMul(a1, 14) ^ gfMul(a2, 11) ^ gfMul(a3, 13)
                    s[b + 2] = gfMul(a0, 13) ^ gfMul(a1, 9)  ^ gfMul(a2, 14) ^ gfMul(a3, 11)
                    s[b + 3] = gfMul(a0, 11) ^ gfMul(a1, 13) ^ gfMul(a2, 9)  ^ gfMul(a3, 14)
                }
            }
        }
        let t = s
        for rr in 1..<4 {
            for c in 0..<4 { s[rr + 4 * c] = t[rr + 4 * ((c - rr + 4) % 4)] }
        }
        for i in 0..<16 { s[i] = invSbox[Int(s[i])] }
        for i in 0..<16 { s[i] ^= w[i] }
        return s
    }

    static func cfb128(_ data: Data, key: Data, iv: Data, encrypting: Bool) -> Data {
        guard key.count == 32 || key.count == 16, iv.count == 16 else { return Data() }
        let (w, nr) = expandKey([UInt8](key))
        var reg = [UInt8](iv)
        let input = [UInt8](data)
        var out = [UInt8](repeating: 0, count: input.count)
        var i = 0
        while i < input.count {
            let ks = encryptBlock(reg, w, nr)
            let n = min(16, input.count - i)
            for j in 0..<n {
                let b = input[i + j]
                let r = b ^ ks[j]
                out[i + j] = r
                reg[j] = encrypting ? r : b
            }
            i += n
        }
        return Data(out)
    }

    static func cbcDecryptPKCS7(_ data: Data, key: Data, iv: Data) -> Data? {
        guard (key.count == 16 || key.count == 32), iv.count == 16, data.count > 0, data.count % 16 == 0 else { return nil }
        let (w, nr) = expandKey([UInt8](key))
        let input = [UInt8](data)
        var out = [UInt8]()
        out.reserveCapacity(input.count)
        var prev = [UInt8](iv)
        var off = 0
        while off < input.count {
            let blk = Array(input[off..<(off + 16)])
            let dec = decryptBlock(blk, w, nr)
            for j in 0..<16 { out.append(dec[j] ^ prev[j]) }
            prev = blk
            off += 16
        }
        guard let pad = out.last, pad >= 1, pad <= 16, Int(pad) <= out.count else { return nil }
        for j in 0..<Int(pad) {
            if out[out.count - 1 - j] != pad { return nil }
        }
        return Data(out.dropLast(Int(pad)))
    }

    static func hexString(_ bytes: [UInt8]) -> String {
        let chars = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(chars[Int(b >> 4)])
            out.append(chars[Int(b & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func hexString(_ data: Data) -> String { hexString([UInt8](data)) }

    static func bytesFromHex(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.count % 2 == 0 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(clean.count / 2)
        let chars = Array(clean.utf8)
        var i = 0
        while i < chars.count {
            guard let hi = hexVal(chars[i]), let lo = hexVal(chars[i + 1]) else { return nil }
            out.append((hi << 4) | lo)
            i += 2
        }
        return Data(out)
    }

    private static func hexVal(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 97...102: return c - 87
        case 65...70: return c - 55
        default: return nil
        }
    }

    static func md5Hex(_ s: String) -> String {
        let d = Insecure.MD5.hash(data: Data(s.utf8))
        return hexString(Array(d))
    }

    static func sha256Hex(_ s: String) -> String {
        let d = SHA256.hash(data: Data(s.utf8))
        return hexString(Array(d))
    }
}
