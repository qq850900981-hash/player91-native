import Foundation

final class SiteAPI {
    static let shared = SiteAPI()
    static let ua = "Dart/3.9 (dart:io)"

    let appTitle = "91短视频"
    let shortBadge = "91"
    let encryptedCovers = true
    let defaultCategoryId = "home"
    var searchScopes: [String] { ["短视频", "长视频"] }
    var hotKeywords: [String] {
        if let data = defaults.data(forKey: "s91_hot_json"), let arr = (try? JSONSerialization.jsonObject(with: data)) as? [String], !arr.isEmpty {
            return Array(arr.prefix(16))
        }
        return ["原创", "剧情", "丝袜", "制服", "传媒", "JK"]
    }

    private let pwaKeyStr = "cc88ddc9357ff461e08f047aedee692b"
    private let pwaIvStr = "e89225cfbbimgkcu"
    private let defaultHosts = ["https://api4.cdpebyuwy.cc/", "https://api4.gphphyshf.cc/"]
    private let defaults = UserDefaults.standard
    private let lock = NSLock()
    private var lastGoodHost: String = ""
    private var seenByCat: [String: Set<Int>] = [:]
    private var dramaMeta: [Int: (title: String, desc: String, cover: String)] = [:]

    private struct FallbackNav { let id: Int; let name: String }
    private let fallbackNav: [(Int, String)] = [
        (6, "热点"), (2, "原创"), (4, "最新"), (13, "乱伦"), (29, "黑料"), (10, "自制"),
        (11, "网黄"), (3, "传媒"), (15, "偷拍"), (16, "SM"), (9, "日本"), (30, "女优"), (21, "海外")
    ]

    private init() {
        lastGoodHost = defaults.string(forKey: "s91_last_host") ?? ""
    }

    // MARK: - Settings

    func settingsFields() -> [SettingField] {
        [
            SettingField(key: "host", title: "接口地址（留空自动切换官方节点）", placeholder: "https://api4.cdpebyuwy.cc/"),
            SettingField(key: "oauthId", title: "身份 ID（oauth_id，数字，默认 1）", placeholder: "1")
        ]
    }

    func currentSettingsValues() -> [String: String] {
        return [
            "host": defaults.string(forKey: "s91_host") ?? "",
            "oauthId": defaults.string(forKey: "s91_oauth") ?? "1"
        ]
    }

    func saveSettings(_ values: [String: String]) {
        if let h = values["host"] {
            var t = h.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && t.hasSuffix("/") == false { t += "/" }
            defaults.set(t, forKey: "s91_host")
            defaults.removeObject(forKey: "s91_last_host")
            lock.lock(); lastGoodHost = ""; lock.unlock()
        }
        if let o = values["oauthId"] {
            let digits = o.filter { $0.isNumber }
            defaults.set(digits.isEmpty ? "1" : digits, forKey: "s91_oauth")
        }
    }

    private func oauthId() -> String {
        let s = (defaults.string(forKey: "s91_oauth") ?? "1").filter { $0.isNumber }
        return s.isEmpty ? "1" : s
    }

    private func candidateHosts() -> [String] {
        var list: [String] = []
        let custom = (defaults.string(forKey: "s91_host") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { list.append(custom.hasSuffix("/") ? custom : custom + "/") }
        lock.lock()
        if !lastGoodHost.isEmpty { list.append(lastGoodHost) }
        lock.unlock()
        for h in defaultHosts where !list.contains(h) { list.append(h) }
        return list
    }

    var categoryBarItems: [CatOption] {
        var cats: [CatOption] = [CatOption(id: "home", title: "推荐")]
        var navs: [(Int, String)] = fallbackNav
        if let data = defaults.data(forKey: "s91_nav_json"), let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !arr.isEmpty {
            var parsed: [(Int, String)] = []
            for item in arr {
                let id = intVal(item["id"])
                let name = str(item["name"])
                if id > 1 && !name.isEmpty { parsed.append((id, name)) }
            }
            if !parsed.isEmpty { navs = parsed }
        }
        for (id, name) in navs { cats.append(CatOption(id: "nav:\(id)", title: name)) }
        cats.append(CatOption(id: "drama", title: "短剧"))
        return cats
    }

    func pickerItems(kind: String, completion: @escaping (Result<[CatOption], Error>) -> Void) {
        completion(.success([]))
    }

    // MARK: - Value helpers

    private func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private func intVal(_ v: Any?) -> Int {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) ?? 0 }
        return 0
    }

    private func boolVal(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.intValue != 0 }
        if let s = v as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    private func arr(_ v: Any?) -> [Any] { (v as? [Any]) ?? [] }
    private func dict(_ v: Any?) -> [String: Any] { (v as? [String: Any]) ?? [:] }

    private func durationText(_ item: [String: Any]) -> String {
        let ds = str(item["durationStr"])
        if !ds.isEmpty, ds != "00:00" { return ds }
        let d = intVal(item["duration"])
        return d > 0 ? formatSeconds(Double(d)) : ""
    }

    private func pickImage(_ raw: String, base: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == "https://" || t == "http://" { return "" }
        let low = t.lowercased()
        if low.hasSuffix(".mp4") || low.contains(".m3u8") || low.hasSuffix(".gif") { return "" }
        if t.hasPrefix("{"), let data = t.data(using: .utf8), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for k in ["720", "360", "ori"] {
                let u = str(obj[k])
                if u.hasPrefix("http") { return absURL(u, base) }
            }
            return ""
        }
        if t.hasPrefix("http") { return absURL(t, base) }
        return ""
    }

    private func posterOf(_ item: [String: Any]) -> String {
        let a = pickImage(str(item["thumbImg"]), base: "https://api4.cdpebyuwy.cc/")
        if !a.isEmpty { return a }
        return pickImage(str(item["thumb"]) != "" ? str(item["thumb"]) : str(item["cover"]), base: "https://api4.cdpebyuwy.cc/")
    }

    private func cardAspect(_ item: [String: Any]) -> Double {
        let w = doubleVal(item["thumbWidth"]), h = doubleVal(item["thumbHeight"])
        if w > 0, h > 0, w / h > 0.4, w / h < 2.5 { return w / h }
        return 0.83
    }

    private func doubleVal(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

    private func isVideoItem(_ v: [String: Any]) -> Bool {
        let vid = intVal(v["id"])
        let title = str(v["title"]).isEmpty ? str(v["name"]) : str(v["title"])
        return vid > 0 && !boolVal(v["is_hide"]) && !title.isEmpty
    }

    private func videoCard(_ v: [String: Any]) -> MovieCard? {
        guard isVideoItem(v) else { return nil }
        let vid = intVal(v["id"])
        let title = (str(v["title"]).isEmpty ? str(v["name"]) : str(v["title"])).trimmingCharacters(in: .whitespacesAndNewlines)
        let nick = str(v["nickName"])
        let dur = durationText(v)
        var subParts: [String] = []
        if !nick.isEmpty { subParts.append(nick) }
        if !dur.isEmpty { subParts.append(dur) }
        let badge = str(v["video_tag_name"]).isEmpty ? "视频" : str(v["video_tag_name"])
        return MovieCard(id: String(vid), title: title, cover: posterOf(v), subtitle: subParts.joined(separator: " · "), badge: String(badge.prefix(10)), duration: dur, mediaId: "", isSeries: false, aspect: cardAspect(v))
    }

    private func dramaCard(_ d: [String: Any]) -> MovieCard? {
        let did = intVal(d["id"])
        let title = str(d["title"])
        guard did > 0, !title.isEmpty else { return nil }
        lock.lock()
        dramaMeta[did] = (title, str(d["description"]), posterOf(d))
        lock.unlock()
        let totalEp = intVal(d["total_episodes"])
        let upd = str(d["update_status"])
        var sub = upd
        if totalEp > 0 { sub += (sub.isEmpty ? "" : " · ") + "共\(totalEp)集" }
        return MovieCard(id: "drama:\(did)", title: title, cover: posterOf(d), subtitle: sub, badge: "短剧", duration: "", mediaId: "", isSeries: true, aspect: 0.83)
    }

    // MARK: - Native PWA API

    private func pwaCall(biz: [String: Any], hostIndex: Int = 0, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        let hosts = candidateHosts()
        guard hostIndex < hosts.count else {
            completion(.failure(SiteError.serverMessage("接口节点均连接失败，请下拉重试或在设置中检查接口地址")))
            return
        }
        let host = hosts[hostIndex]
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        var inner: [String: Any] = [
            "oauth_type": "pwa", "trace_id": "", "aff_x_code": "",
            "version": "7.6.2", "timestamp": ts, "oauth_id": oauthId()
        ]
        for (k, v) in biz { inner[k] = v }
        if inner["code"] as? String == "detail_v1" {
            inner["host"] = host.hasSuffix("/") ? host : host + "/"
        }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: inner, options: []),
              let keyData = pwaKeyStr.data(using: .utf8), let ivData = pwaIvStr.data(using: .utf8) else {
            completion(.failure(SiteError.badURL)); return
        }
        let dataHex = CryptoBox.hexString(CryptoBox.cfb128(jsonData, key: keyData, iv: ivData, encrypting: true))
        let baseStr = "client=pwa&data=\(dataHex)&timestamp=\(ts)"
        let sign = CryptoBox.md5Hex(CryptoBox.sha256Hex(baseStr + pwaKeyStr))
        let bodyStr = "\(baseStr)&sign=\(sign)"

        guard let url = URL(string: host + "pwa.php") else {
            pwaCall(biz: biz, hostIndex: hostIndex + 1, completion: completion)
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        req.httpBody = Data(bodyStr.utf8)

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            let httpCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if err != nil || httpCode != 200 || data == nil {
                self.pwaCall(biz: biz, hostIndex: hostIndex + 1, completion: completion)
                return
            }
            guard let outer = (try? JSONSerialization.jsonObject(with: data!)) as? [String: Any],
                  self.intVal(outer["errcode"]) == 0,
                  let encData = CryptoBox.bytesFromHex(self.str(outer["data"])) else {
                self.pwaCall(biz: biz, hostIndex: hostIndex + 1, completion: completion)
                return
            }
            let plainData = CryptoBox.cfb128(encData, key: keyData, iv: ivData, encrypting: false)
            guard let plainStr = String(data: plainData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let plainBytes = plainStr.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: plainBytes)) as? [String: Any] else {
                self.pwaCall(biz: biz, hostIndex: hostIndex + 1, completion: completion)
                return
            }
            if self.intVal(obj["status"]) != 1 {
                let msg = self.str(obj["msg"]).isEmpty ? "接口返回异常" : self.str(obj["msg"])
                if msg.contains("身份") || msg.contains("oauth") {
                    // oauth_id invalid on server: retry once with guest oauth 1
                    if self.oauthId() != "1" {
                        self.defaults.set("1", forKey: "s91_oauth")
                        self.pwaCall(biz: biz, hostIndex: hostIndex, completion: completion)
                        return
                    }
                }
                self.pwaCall(biz: biz, hostIndex: hostIndex + 1, completion: completion)
                return
            }
            self.lock.lock(); self.lastGoodHost = host; self.lock.unlock()
            self.defaults.set(host, forKey: "s91_last_host")
            completion(.success(obj))
        }.resume()
    }

    private func warmSystemConfigIfNeeded() {
        if defaults.data(forKey: "s91_nav_json") != nil { return }
        pwaCall(biz: ["mod": "system", "code": "index", "data": [:]]) { [weak self] res in
            guard let self = self, case .success(let obj) = res, let d = obj["data"] as? [String: Any] else { return }
            let navs = self.arr(d["nav_list"])
            if let nd = try? JSONSerialization.data(withJSONObject: navs) { self.defaults.set(nd, forKey: "s91_nav_json") }
            var hot: [String] = []
            for key in ["keywords", "search_tags"] {
                for item in self.arr(d[key]) {
                    let s: String = (item as? String) ?? self.str((item as? [String: Any])?["name"] ?? (item as? [String: Any])?["keyword"])
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty, t.count <= 20, !hot.contains(t) { hot.append(t) }
                }
            }
            if !hot.isEmpty, let hd = try? JSONSerialization.data(withJSONObject: hot) { self.defaults.set(hd, forKey: "s91_hot_json") }
        }
    }

    // MARK: - Home / list

    func loadHomePage(cat: String, page: Int, artist: String, tag: String, completion: @escaping (Result<(cards: [MovieCard], hasMore: Bool, totalPages: Int?), Error>) -> Void) {
        warmSystemConfigIfNeeded()
        if cat == "drama" {
            pwaCall(biz: ["limit": 20, "page": page, "pay_type": "all", "sort": "all", "category_ids": "", "mod": "aidrama", "code": "home"]) { res in
                switch res {
                case .success(let obj):
                    let d = self.dict(obj["data"])
                    let rows = self.arr(d["list"])
                    let cards = rows.compactMap { ($0 as? [String: Any]).flatMap { self.dramaCard($0) } }
                    let hasMore = self.boolVal(d["has_more"]) || rows.count >= 20
                    completion(.success((cards, hasMore && page < 50, nil)))
                case .failure(let e): completion(.failure(e))
                }
            }
            return
        }
        if cat.hasPrefix("nav:"), let navId = Int(cat.dropFirst(4)) {
            pwaCall(biz: ["limit": 20, "page": page, "id": navId, "mod": "element", "code": "getConstructById"]) { res in
                switch res {
                case .success(let obj):
                    let blocks = self.arr(obj["data"])
                    var flat: [[String: Any]] = []
                    var pageSeen = Set<Int>()
                    for b in blocks {
                        let block = self.dict(b)
                        for v in self.arr(block["list"]) {
                            if let vd = v as? [String: Any] {
                                let vid = self.intVal(vd["id"])
                                if vid > 0 && !pageSeen.contains(vid) { pageSeen.insert(vid); flat.append(vd) }
                            }
                        }
                    }
                    self.lock.lock()
                    if page <= 1 { self.seenByCat[cat] = Set() }
                    var seen = self.seenByCat[cat] ?? Set<Int>()
                    let fresh = flat.filter { !seen.contains(self.intVal($0["id"])) }
                    for v in fresh { seen.insert(self.intVal(v["id"])) }
                    self.seenByCat[cat] = seen
                    self.lock.unlock()
                    let cards = fresh.compactMap { self.videoCard($0) }
                    let hasMore = !blocks.isEmpty && page < 30
                    completion(.success((cards, hasMore, nil)))
                case .failure(let e): completion(.failure(e))
                }
            }
            return
        }
        // default home
        pwaCall(biz: ["mod": "index", "code": "home", "page": page]) { res in
            switch res {
            case .success(let obj):
                let rows = self.arr(obj["data"])
                let cards = rows.compactMap { ($0 as? [String: Any]).flatMap { self.videoCard($0) } }
                completion(.success((cards, rows.count >= 10 && page < 50, nil)))
            case .failure(let e): completion(.failure(e))
            }
        }
    }

    // MARK: - Native search API (index/search_v1)

    func search(keyword: String, scope: Int, page: Int, completion: @escaping (Result<(cards: [MovieCard], hasMore: Bool, totalPages: Int?), Error>) -> Void) {
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { completion(.success(([], false, nil))); return }
        let type = scope == 1 ? 7 : 6
        pwaCall(biz: ["limit": 30, "mod": "index", "code": "search_v1", "page": page, "type": type, "key": key]) { res in
            switch res {
            case .success(let obj):
                let rows = self.arr(obj["data"])
                let cards = rows.compactMap { ($0 as? [String: Any]).flatMap { self.videoCard($0) } }
                let hasMore = rows.count > 0 && page < 100
                completion(.success((cards, hasMore, nil)))
            case .failure(let e): completion(.failure(e))
            }
        }
    }

    // MARK: - Detail

    func detail(card: MovieCard, completion: @escaping (Result<MovieDetail, Error>) -> Void) {
        if card.isSeries || card.id.hasPrefix("drama:") {
            let numStr = card.id.hasPrefix("drama:") ? String(card.id.dropFirst(6)) : card.id
            let dramaId = Int(numStr) ?? 0
            guard dramaId > 0 else { completion(.failure(SiteError.badURL)); return }
            pwaCall(biz: ["mod": "aidrama", "code": "episodes", "drama_id": dramaId, "ik": "drama_id"]) { [weak self] res in
                guard let self = self else { return }
                switch res {
                case .success(let obj):
                    let d = self.dict(obj["data"])
                    var eps = self.arr(d["list"]).compactMap { $0 as? [String: Any] }
                    eps.sort { self.intVal($0["episode_number"]) < self.intVal($1["episode_number"]) }
                    var items: [EpisodeItem] = []
                    for (idx, e) in eps.enumerated() {
                        let num = self.intVal(e["episode_number"])
                        let label = num > 0 ? "第\(num)集" : "第\(idx + 1)集"
                        let url = self.str(e["full_m3u8"])
                        let locked = url.isEmpty
                        items.append(EpisodeItem(id: self.str(e["id"]).isEmpty ? "ep\(idx)" : self.str(e["id"]), name: label, url: url, locked: locked, isPreview: false, tag: ""))
                    }
                    let meta = self.dramaMeta[dramaId]
                    let poster = card.cover.isEmpty ? (meta?.cover ?? "") : card.cover
                    let detail = MovieDetail(id: "drama:\(dramaId)", title: meta?.title ?? card.title, poster: poster, summary: meta?.desc ?? "", subtitle: card.subtitle, tags: [], episodes: items, aspect: 0.83, needsProxy: false, streamReferer: "", streamOrigin: "")
                    completion(.success(detail))
                case .failure(let e): completion(.failure(e))
                }
            }
            return
        }

        guard let vid = Int(card.id), vid > 0 else { completion(.failure(SiteError.badURL)); return }
        pwaCall(biz: ["mod": "index", "code": "detail_v1", "id": vid, "ik": "id", "time": 0, "token": "", "host": ""]) { [weak self] res in
            guard let self = self else { return }
            switch res {
            case .success(let obj):
                let d = self.dict(obj["data"])
                let title = self.str(d["title"]).isEmpty ? card.title : self.str(d["title"])
                let poster = self.posterOf(d).isEmpty ? card.cover : self.posterOf(d)
                let full = self.str(d["full_m3u8"])
                let play = self.str(d["playUrl"])
                let vs = self.dict(d["video_sources"])
                let u265 = self.str(vs["url_265"])
                let u264 = self.str(vs["url_264"])
                let pv = self.dict(d["preview_sources"])
                let pv264 = self.str(pv["url_264"])
                let pv265 = self.str(pv["url_265"])

                var episodes: [EpisodeItem] = []
                let mainURL = !full.isEmpty ? full : play
                if !mainURL.isEmpty {
                    episodes.append(EpisodeItem(id: "main", name: "正片", url: mainURL, locked: false, isPreview: false, tag: ""))
                }
                if !u265.isEmpty && u265 != mainURL { episodes.append(EpisodeItem(id: "q265", name: "高清线路", url: u265, locked: false, isPreview: false, tag: "")) }
                if !u264.isEmpty && u264 != mainURL && u264 != u265 { episodes.append(EpisodeItem(id: "q264", name: "流畅线路", url: u264, locked: false, isPreview: false, tag: "")) }
                if mainURL.isEmpty {
                    if !pv264.isEmpty { episodes.append(EpisodeItem(id: "pv264", name: "预览", url: pv264, locked: false, isPreview: true, tag: "")) }
                    if !pv265.isEmpty && pv265 != pv264 { episodes.append(EpisodeItem(id: "pv265", name: "预览高清", url: pv265, locked: false, isPreview: true, tag: "")) }
                }

                var tags: [String] = []
                let tagName = self.str(d["video_tag_name"])
                if !tagName.isEmpty { tags.append(tagName) }
                for t in self.arr(d["tags"]) {
                    let s: String = (t as? String) ?? self.str((t as? [String: Any])?["name"])
                    if !s.isEmpty && !tags.contains(s) { tags.append(s) }
                }

                var subParts: [String] = []
                let nick = self.str(d["nickName"])
                if !nick.isEmpty { subParts.append(nick) }
                let dur = self.durationText(d)
                if !dur.isEmpty { subParts.append(dur) }
                let coins = self.intVal(d["coins"])
                if mainURL.isEmpty && coins > 0 { subParts.append("\(coins)币完整解锁") }

                let detail = MovieDetail(id: String(vid), title: title, poster: poster, summary: self.str(d["descriptions"]), subtitle: subParts.joined(separator: " · "), tags: tags, episodes: episodes, aspect: cardAspect(d), needsProxy: false, streamReferer: "", streamOrigin: "")
                completion(.success(detail))
            case .failure(let e): completion(.failure(e))
            }
        }
    }
}
