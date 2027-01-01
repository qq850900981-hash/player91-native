import Foundation

var failures: [String] = []
func expect(_ cond: Bool, _ msg: String) {
    if !cond { failures.append(msg); print("FAIL:", msg) } else { print("OK:", msg) }
}

// 1. PWA AES-256-CFB128 with official ASCII key/IV against Node-generated ciphertext
let pwaKey = Data("cc88ddc9357ff461e08f047aedee692b".utf8)
let pwaIv = Data("e89225cfbbimgkcu".utf8)
let cfbPlain = "{\"mod\":\"index\",\"code\":\"home\",\"page\":1,\"oauth_type\":\"pwa\",\"version\":\"7.6.2\",\"timestamp\":1798800000000,\"oauth_id\":\"1\"}"
let cfbExpectedHex = "46cf916791cf63c9c92730e4fc91e48f095f85bbccd3dc8a4b7f82f8c880ceec003585cc88ab3b3cebc689a3f65780f5ac431cf8956b82eafa11aa30ee9f7efcdcbc6c333faa9b2dc65bb9685701f2e24b2cb8f66b456336bb5251f2298cd0063e28d51d6d3f50bd3655875166c9292d646b3109"
let enc = CryptoBox.cfb128(Data(cfbPlain.utf8), key: pwaKey, iv: pwaIv, encrypting: true)
expect(CryptoBox.hexString(enc) == cfbExpectedHex, "AES-256-CFB128 encrypt matches Node")
let dec = CryptoBox.cfb128(enc, key: pwaKey, iv: pwaIv, encrypting: false)
expect(String(data: dec, encoding: .utf8) == cfbPlain, "AES-256-CFB128 decrypt roundtrip")

// 2. MD5 / SHA256 hashes
expect(CryptoBox.md5Hex("abc") == "900150983cd24fb0d6963f7d28e17f72", "MD5 known vector")
expect(CryptoBox.sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA256 known vector")

// 3. Cover AES-128-CBC PKCS7 decryption against Node-generated ciphertext
if let cbcEnc = CryptoBox.bytesFromHex("f1a6c5c795e1a4cab8f2def9089efdc846348bf368f2c0bb3541ae5064f31d9f499e40b8fe3991efce754135b838010c") {
    let plain = CryptoBox.cbcDecryptPKCS7(cbcEnc, key: Data("f5d965df75336270".utf8), iv: Data("97b60394abc2fbe1".utf8))
    expect(plain != nil && String(data: plain!, encoding: .utf8) == "COVER_TEST_PLAINTEXT_0123456789_END", "AES-128-CBC PKCS7 cover decrypt matches Node")
} else {
    expect(false, "CBC hex decode")
}

// 4. Playlist rewrite static checks
let sampleM3U8 = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"enc.key\",IV=0x0102\n#EXTINF:6,\nseg0.ts\n"
let rw = PlaylistTools.rewrite(sampleM3U8, playlistURL: "http://127.0.0.1:18923/test.m3u8", localBase: "http://127.0.0.1:9999", token: "tok1")
expect(rw.segmentURLs.count == 1 && rw.text.contains("IV=0x0102") && !rw.text.contains("\nseg0.ts\n"), "PlaylistTools rewrite segments & preserve key IV")

// 5. End-to-end loopback StreamProxy test against mock upstream requiring Referer/Origin
let sem = DispatchSemaphore(value: 0)
var proxyResults: [String] = []
StreamProxy.shared.makePlaybackURL(remoteURL: "http://127.0.0.1:18923/test.m3u8", referer: "https://tangxinvlog.pro/", origin: "https://tangxinvlog.pro", userAgent: "VerifyAgent/1.0") { localURL in
    guard let localURL = localURL else {
        proxyResults.append("makePlaybackURL returned nil")
        sem.signal()
        return
    }
    URLSession.shared.dataTask(with: localURL) { data, resp, _ in
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, let data = data, let text = String(data: data, encoding: .utf8) else {
            proxyResults.append("playlist fetch status \(code)")
            sem.signal()
            return
        }
        proxyResults.append("playlist ok")
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let segLine = lines.first(where: { $0.hasPrefix("http://127.0.0.1:") && $0.contains("/r/") && !$0.hasSuffix(".m3u8") }) else {
            proxyResults.append("no rewritten segment URL found: \(text)")
            sem.signal()
            return
        }
        // Extract key URI
        var keyLocal = ""
        if let m = text.range(of: "URI=\"([^\"]+)\"", options: .regularExpression) {
            keyLocal = String(text[m]).replacingOccurrences(of: "URI=\"", with: "").replacingOccurrences(of: "\"", with: "")
        }
        let group = DispatchGroup()
        group.enter()
        URLSession.shared.dataTask(with: URL(string: segLine)!) { d, r, _ in
            let c = (r as? HTTPURLResponse)?.statusCode ?? 0
            let ct = (r as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
            let bytes = d ?? Data()
            if c == 200 && ct.contains("video/mp2t") && bytes.first == 0x47 && bytes.count == 752 {
                proxyResults.append("segment ok ct=\(ct)")
            } else {
                proxyResults.append("segment bad status=\(c) ct=\(ct) count=\(bytes.count)")
            }
            group.leave()
        }.resume()
        if !keyLocal.isEmpty, let ku = URL(string: keyLocal) {
            group.enter()
            URLSession.shared.dataTask(with: ku) { d, r, _ in
                let c = (r as? HTTPURLResponse)?.statusCode ?? 0
                let bytes = d ?? Data()
                if c == 200 && bytes.count == 16 && bytes == Data((0..<16).map { UInt8($0) }) {
                    proxyResults.append("key ok")
                } else {
                    proxyResults.append("key bad status=\(c) count=\(bytes.count)")
                }
                group.leave()
            }.resume()
        } else {
            proxyResults.append("key local URI missing")
        }
        group.notify(queue: .global()) { sem.signal() }
    }.resume()
}

let deadline = Date().addingTimeInterval(30)
var timedOut = false
while sem.wait(timeout: .now()) == .timedOut {
    if Date() >= deadline { timedOut = true; break }
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
if timedOut {
    print("FAIL: StreamProxy integration test timed out; results so far:", proxyResults)
    failures.append("StreamProxy integration test timed out")
} else {
    for r in proxyResults {
        print("PROXY:", r)
        if r.hasPrefix("segment bad") || r.hasPrefix("key bad") || r.contains("bad ") || r.contains("missing") || r.contains("no rewritten") || r.contains("status ") || r.contains("nil") {
            failures.append(r)
        }
    }
    let joined = proxyResults.joined(separator: " | ")
    expect(proxyResults.count >= 3 && joined.contains("playlist ok") && joined.contains("segment ok") && joined.contains("key ok"), "End-to-end proxy playlist+segment+key verified")
}

if failures.isEmpty {
    print("ALL VERIFICATIONS PASSED")
    exit(0)
} else {
    print("VERIFICATION FAILED COUNT:", failures.count)
    exit(1)
}
