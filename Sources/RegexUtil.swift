import Foundation

enum SiteError: LocalizedError {
    case badURL
    case httpStatus(Int)
    case emptyData
    case serverMessage(String)
    var errorDescription: String? {
        switch self {
        case .badURL: return "链接地址无效"
        case .httpStatus(let s): return "网络请求失败 (HTTP \(s))"
        case .emptyData: return "服务器返回为空，请重试"
        case .serverMessage(let m): return m
        }
    }
}

final class RegexStore {
    private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()
    static func re(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue)::\(pattern)"
        lock.lock(); defer { lock.unlock() }
        if let r = cache[key] { return r }
        guard let r = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        cache[key] = r
        return r
    }
}

func firstGroups(_ text: String, _ pattern: String, _ options: NSRegularExpression.Options = []) -> [String]? {
    guard let re = RegexStore.re(pattern, options) else { return nil }
    let ns = text as NSString
    guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
    var out: [String] = []
    for i in 0..<m.numberOfRanges {
        let r = m.range(at: i)
        out.append(r.location != NSNotFound ? ns.substring(with: r) : "")
    }
    return out
}

func allGroups(_ text: String, _ pattern: String, _ options: NSRegularExpression.Options = []) -> [[String]] {
    guard let re = RegexStore.re(pattern, options) else { return [] }
    let ns = text as NSString
    let ms = re.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
    var out: [[String]] = []
    for m in ms {
        var row: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            row.append(r.location != NSNotFound ? ns.substring(with: r) : "")
        }
        out.append(row)
    }
    return out
}

func replaceRegex(_ text: String, _ pattern: String, _ replacement: String, _ options: NSRegularExpression.Options = []) -> String {
    guard let re = RegexStore.re(pattern, options) else { return text }
    let range = NSRange(location: 0, length: (text as NSString).length)
    return re.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
}

func htmlDecode(_ input: String) -> String {
    var s = input
    if let re = RegexStore.re(#"&#(x[0-9a-fA-F]+|\d+);"#) {
        let matches = re.matches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length))
        let ns = NSMutableString(string: s)
        for m in matches.reversed() {
            let inner = (ns.substring(with: m.range(at: 1)))
            var code: UInt32 = 0
            if inner.lowercased().hasPrefix("x") { code = UInt32(inner.dropFirst(), radix: 16) ?? 0 }
            else { code = UInt32(inner) ?? 0 }
            if code > 0, let scalar = UnicodeScalar(code) { ns.replaceCharacters(in: m.range, with: String(Character(scalar))) }
        }
        s = ns as String
    }
    s = s.replacingOccurrences(of: "&nbsp;", with: " ")
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&#39;", with: "'")
        .replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&amp;", with: "&")
    return s
}

func cleanHTMLText(_ fragment: String) -> String {
    let noTags = replaceRegex(fragment, #"<[^>]+>"#, " ", [.caseInsensitive])
    let dec = htmlDecode(noTags)
    let collapsed = replaceRegex(dec, #"\s+"#, " ")
    return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
}

func absURL(_ s: String, _ base: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return "" }
    if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
    if t.hasPrefix("//") { return "https:" + t }
    if let u = URL(string: t, relativeTo: URL(string: base)) { return u.absoluteURL.absoluteString }
    return t
}

func formatSeconds(_ sec: Double) -> String {
    guard sec.isFinite, sec > 0 else { return "" }
    let t = Int(sec.rounded())
    let h = t / 3600, m = (t % 3600) / 60, s = t % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

func extractVideoTagAttr(_ tag: String, _ attr: String) -> String {
    let pattern = attr + #"=["']([^"']*)["']"#
    if let g = firstGroups(tag, pattern, [.caseInsensitive]), g.count >= 2 { return g[1] }
    return ""
}
