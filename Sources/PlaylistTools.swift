import Foundation

enum PlaylistTools {
    static func resolveURL(_ raw: String, base: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if let u = URL(string: t, relativeTo: URL(string: base)) { return u.absoluteURL.absoluteString }
        return t
    }

    static func encodeQuery(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func isM3U8(_ urlStr: String) -> Bool {
        if let u = URL(string: urlStr) { return u.path.lowercased().hasSuffix(".m3u8") }
        return urlStr.lowercased().hasPrefix(".m3u8") || urlStr.lowercased().contains(".m3u8?")
    }

    static func rewrite(_ text: String, playlistURL: String, localBase: String, token: String) -> (text: String, segmentURLs: [String]) {
        var outLines: [String] = []
        var segs: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                var rewritten = line
                if line.contains("URI=\""), let re = try? NSRegularExpression(pattern: "URI=\"([^\"]+)\"") {
                    let ns = line as NSString
                    let matches = re.matches(in: line, range: NSRange(location: 0, length: ns.length))
                    for m in matches.reversed() {
                        let uri = ns.substring(with: m.range(at: 1))
                        if uri.lowercased().hasPrefix("data:") { continue }
                        let abs = resolveURL(uri, base: playlistURL)
                        let local = "\(localBase)/r/\(token)?u=\(encodeQuery(abs))"
                        rewritten = (rewritten as NSString).replacingCharacters(in: m.range, with: "URI=\"\(local)\"")
                    }
                }
                outLines.append(rewritten)
            } else {
                let abs = resolveURL(line, base: playlistURL)
                if isM3U8(abs) {
                    outLines.append("\(localBase)/p/\(token).m3u8?u=\(encodeQuery(abs))")
                } else {
                    segs.append(abs)
                    outLines.append("\(localBase)/r/\(token)?u=\(encodeQuery(abs))")
                }
            }
        }
        return (outLines.joined(separator: "\n") + "\n", segs)
    }

    static func contentType(for urlStr: String, upstream: String?, bodyCount: Int) -> String {
        let path = URL(string: urlStr)?.path.lowercased() ?? urlStr.lowercased()
        if path.hasSuffix(".ts") { return "video/mp2t" }
        if path.hasSuffix(".m4s") { return "video/iso.segment" }
        if path.hasSuffix(".mp4") { return "video/mp4" }
        if path.hasSuffix(".m4a") { return "audio/mp4" }
        if path.hasSuffix(".aac") { return "audio/aac" }
        if path.hasSuffix(".key") || bodyCount == 16 { return "application/octet-stream" }
        if let up = upstream?.lowercased(), !up.isEmpty, !up.hasPrefix("text/") {
            return up.components(separatedBy: ";")[0]
        }
        return "video/mp2t"
    }

    static func applyRange(_ data: Data, rangeHeader: String?) -> (Data, Int, [String: String]) {
        let full = (data, 200, [String: String]())
        guard let rh = rangeHeader, rh.lowercased().hasPrefix("bytes="), !data.isEmpty else { return full }
        let spec = String(rh.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        let halves = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard halves.count == 2 else { return full }
        let total = data.count
        var start = 0
        var end = total - 1
        if halves[0].isEmpty {
            guard let n = Int(halves[1]), n > 0 else { return full }
            start = max(0, total - n)
        } else {
            guard let s = Int(halves[0]) else { return full }
            start = s
            if !halves[1].isEmpty, let e = Int(halves[1]) { end = min(e, total - 1) }
        }
        if start < 0 || start >= total || start > end {
            return (Data(), 416, ["Content-Range": "bytes */\(total)"])
        }
        return (data.subdata(in: start..<(end + 1)), 206, ["Content-Range": "bytes \(start)-\(end)/\(total)"])
    }
}
