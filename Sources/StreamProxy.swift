import Foundation
import Network

final class StreamProxy {
    static let shared = StreamProxy()

    struct SessionConfig {
        let token: String
        let initialURL: String
        let referer: String
        let origin: String
        let userAgent: String
        let createdAt: Date
    }

    private final class PendingRequest {
        let conn: NWConnection
        let rangeHeader: String?
        let isHead: Bool
        let upstreamRange: String
        init(conn: NWConnection, rangeHeader: String?, isHead: Bool) {
            self.conn = conn
            self.rangeHeader = rangeHeader
            self.isHead = isHead
            self.upstreamRange = rangeHeader ?? ""
        }
    }

    private struct RemoteResult {
        let status: Int
        let contentType: String?
        let contentRange: String?
        let finalURL: String
        let data: Data
    }

    private let listenerQueue = DispatchQueue(label: "streamproxy.listener", qos: .userInteractive)
    private let connQueue = DispatchQueue(label: "streamproxy.conn", qos: .userInteractive)
    private let workQueue = DispatchQueue(label: "streamproxy.work", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener? = nil
    private var _port: UInt16 = 0
    private var startWaiters: [(Bool) -> Void] = []
    private var isStarting = false
    private var configs: [String: SessionConfig] = [:]
    private var configOrder: [String] = []
    private var segmentLists: [String: [String]] = [:]
    private var inflight: [String: [PendingRequest]] = [:]
    private var prefetching: Set<String> = []
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let segmentCache = NSCache<NSString, NSData>()
    private let session: URLSession

    var port: UInt16 { lock.lock(); defer { lock.unlock() }; return _port }
    var localBase: String { "http://127.0.0.1:\(port)" }

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 45
        cfg.httpMaximumConnectionsPerHost = 16
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
        segmentCache.totalCostLimit = 96 * 1024 * 1024
    }

    func startIfNeeded(completion: @escaping (Bool) -> Void) {
        lock.lock()
        if _port > 0 {
            lock.unlock()
            completion(true)
            return
        }
        startWaiters.append(completion)
        if isStarting {
            lock.unlock()
            return
        }
        isStarting = true
        lock.unlock()

        let params = NWParameters.tcp
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: NWEndpoint.Port.any)
        guard let l = try? NWListener(using: params, on: NWEndpoint.Port.any) else {
            finishStart(false)
            return
        }
        lock.lock(); self.listener = l; lock.unlock()
        l.stateUpdateHandler = { [weak self] st in
            guard let self = self else { return }
            switch st {
            case .ready:
                if let p = l.port {
                    self.lock.lock(); self._port = p.rawValue; self.lock.unlock()
                }
                self.finishStart(true)
            case .failed:
                self.finishStart(false)
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.acceptConnection(conn)
        }
        l.start(queue: listenerQueue)
    }

    private func finishStart(_ ok: Bool) {
        lock.lock()
        let ws = startWaiters
        startWaiters.removeAll()
        isStarting = false
        lock.unlock()
        DispatchQueue.main.async { for w in ws { w(ok) } }
    }

    func makePlaybackURL(remoteURL: String, referer: String, origin: String, userAgent: String, completion: @escaping (URL?) -> Void) {
        startIfNeeded { [weak self] ok in
            guard let self = self, ok else { completion(nil); return }
            let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let cfg = SessionConfig(token: token, initialURL: remoteURL, referer: referer, origin: origin, userAgent: userAgent, createdAt: Date())
            self.lock.lock()
            self.configs[token] = cfg
            self.configOrder.append(token)
            while self.configOrder.count > 24 {
                let old = self.configOrder.removeFirst()
                self.configs.removeValue(forKey: old)
                self.segmentLists.removeValue(forKey: old)
            }
            let p = self._port
            self.lock.unlock()
            completion(URL(string: "http://127.0.0.1:\(p)/p/\(token).m3u8"))
        }
    }

    // MARK: - Connection handling

    private func acceptConnection(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        lock.lock(); connections[id] = conn; lock.unlock()
        conn.stateUpdateHandler = { [weak self, weak conn] st in
            guard let self = self, let conn = conn else { return }
            switch st {
            case .ready:
                self.receiveHeader(conn, buffer: Data())
            case .failed, .cancelled:
                self.lock.lock(); self.connections.removeValue(forKey: id); self.lock.unlock()
            default:
                break
            }
        }
        conn.start(queue: connQueue)
    }

    private func receiveHeader(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 32768) { [weak self, weak conn] data, _, isComplete, err in
            guard let self = self, let conn = conn else { return }
            var buf = buffer
            if let d = data { buf.append(d) }
            let sep = Data([13, 10, 13, 10])
            if let r = buf.range(of: sep) {
                if let txt = String(data: buf.subdata(in: 0..<r.lowerBound), encoding: .utf8) {
                    self.handleHTTPRequest(conn, headerText: txt)
                    return
                }
            }
            if err == nil && !isComplete && buf.count < 65536 {
                self.receiveHeader(conn, buffer: buf)
            } else {
                conn.cancel()
            }
        }
    }

    private func handleHTTPRequest(_ conn: NWConnection, headerText: String) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let first = lines.first else { conn.cancel(); return }
        let parts = first.split(separator: " ").map(String.init)
        guard parts.count >= 2 else { conn.cancel(); return }
        let isHead = parts[0].uppercased() == "HEAD"
        let target = parts[1]
        var rangeHeader: String? = nil
        for l in lines.dropFirst() {
            if let colon = l.firstIndex(of: ":") {
                let k = String(l[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(l[l.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if k == "range" { rangeHeader = v }
            }
        }
        let pathOnly = String(target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
        let queryU = URLComponents(string: "http://127.0.0.1" + target)?.queryItems?.first(where: { $0.name == "u" })?.value

        if pathOnly.hasPrefix("/p/") && pathOnly.hasSuffix(".m3u8") {
            let token = String(pathOnly.dropFirst(3).dropLast(5))
            handlePlaylist(conn, token: token, nestedURL: queryU, isHead: isHead)
            return
        }
        if pathOnly.hasPrefix("/r/") {
            let token = String(pathOnly.dropFirst(3))
            guard let u = queryU, !u.isEmpty else { sendSimple(conn, status: 400, contentType: "text/plain", body: Data(), isHead: isHead); return }
            if PlaylistTools.isM3U8(u) {
                handlePlaylist(conn, token: token, nestedURL: u, isHead: isHead)
            } else {
                handleResource(conn, token: token, remoteURL: u, rangeHeader: rangeHeader, isHead: isHead)
            }
            return
        }
        sendSimple(conn, status: 404, contentType: "text/plain", body: Data(), isHead: isHead)
    }

    private func configFor(_ token: String) -> SessionConfig? {
        lock.lock(); defer { lock.unlock() }
        return configs[token]
    }

    private func handlePlaylist(_ conn: NWConnection, token: String, nestedURL: String?, isHead: Bool, attempt: Int = 0) {
        guard let cfg = configFor(token) else { sendSimple(conn, status: 404, contentType: "text/plain", body: Data(), isHead: isHead); return }
        let target = (nestedURL != nil && !(nestedURL ?? "").isEmpty) ? nestedURL! : cfg.initialURL
        fetchRemote(target, referer: cfg.referer, origin: cfg.origin, userAgent: cfg.userAgent, rangeHeader: nil) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let r):
                if let txt = String(data: r.data, encoding: .utf8), txt.contains("#EXTM3U") {
                    let base = r.finalURL.isEmpty ? target : r.finalURL
                    let rw = PlaylistTools.rewrite(txt, playlistURL: base, localBase: self.localBase, token: token)
                    self.lock.lock(); self.segmentLists[token] = rw.segmentURLs; self.lock.unlock()
                    let body = Data(rw.text.utf8)
                    self.sendResponse(conn, status: 200, contentType: "application/vnd.apple.mpegurl", body: body, isHead: isHead, includeRanges: false, extra: [:])
                } else if attempt < 2 {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { self.handlePlaylist(conn, token: token, nestedURL: nestedURL, isHead: isHead, attempt: attempt + 1) }
                } else {
                    self.sendSimple(conn, status: 502, contentType: "text/plain", body: Data(), isHead: isHead)
                }
            case .failure:
                if attempt < 2 {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { self.handlePlaylist(conn, token: token, nestedURL: nestedURL, isHead: isHead, attempt: attempt + 1) }
                } else {
                    self.sendSimple(conn, status: 502, contentType: "text/plain", body: Data(), isHead: isHead)
                }
            }
        }
    }

    private func handleResource(_ conn: NWConnection, token: String, remoteURL: String, rangeHeader: String?, isHead: Bool) {
        // Non-range GET can be deduplicated & cached; range requests go direct to upstream with Range header.
        let isFullGet = (rangeHeader == nil && !isHead)
        let cacheKey = token + "|" + remoteURL
        if isFullGet {
            if let d = segmentCache.object(forKey: cacheKey as NSString) {
                sendResponse(conn, status: 200, contentType: PlaylistTools.contentType(for: remoteURL, upstream: nil, bodyCount: d.length), body: d as Data, isHead: isHead, includeRanges: true, extra: [:])
                prefetchAround(token: token, currentURL: remoteURL)
                return
            }
        }

        lock.lock()
        if var list = inflight[cacheKey], isFullGet {
            list.append(PendingRequest(conn: conn, rangeHeader: rangeHeader, isHead: isHead))
            inflight[cacheKey] = list
            lock.unlock()
            return
        }
        if isFullGet { inflight[cacheKey] = [PendingRequest(conn: conn, rangeHeader: rangeHeader, isHead: isHead)] }
        lock.unlock()

        if !isFullGet {
            performResourceFetch(conn, token: token, remoteURL: remoteURL, rangeHeader: rangeHeader, isHead: isHead, attempt: 0)
            return
        }

        guard let cfg = configFor(token) else { sendSimple(conn, status: 404, contentType: "text/plain", body: Data(), isHead: isHead); return }
        fetchRemote(remoteURL, referer: cfg.referer, origin: cfg.origin, userAgent: cfg.userAgent, rangeHeader: nil) { [weak self] result in
            guard let self = self else { return }
            self.lock.lock()
            let waiters = self.inflight.removeValue(forKey: cacheKey) ?? []
            self.lock.unlock()
            switch result {
            case .success(let r) where (200...299).contains(r.status):
                self.segmentCache.setObject(r.data as NSData, forKey: cacheKey as NSString, cost: r.data.count)
                for w in waiters {
                    self.sendResponse(w.conn, status: 200, contentType: PlaylistTools.contentType(for: remoteURL, upstream: r.contentType, bodyCount: r.data.count), body: r.data, isHead: w.isHead, includeRanges: true, extra: [:])
                }
                self.prefetchAround(token: token, currentURL: remoteURL)
            case .success(let r):
                for w in waiters { self.sendSimple(w.conn, status: 502, contentType: "text/plain", body: Data(), isHead: w.isHead) }
                _ = r
            case .failure:
                for w in waiters { self.sendSimple(w.conn, status: 502, contentType: "text/plain", body: Data(), isHead: w.isHead) }
            }
        }
    }

    private func performResourceFetch(_ conn: NWConnection, token: String, remoteURL: String, rangeHeader: String?, isHead: Bool, attempt: Int) {
        let cfg = configFor(token)
        fetchRemote(remoteURL, referer: cfg?.referer ?? "https://tangxinvlog.pro/", origin: cfg?.origin ?? "https://tangxinvlog.pro", userAgent: cfg?.userAgent ?? "", rangeHeader: rangeHeader) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let r) where (200...299).contains(r.status):
                let ct = PlaylistTools.contentType(for: remoteURL, upstream: r.contentType, bodyCount: r.data.count)
                if r.status == 206 {
                    var extra: [String: String] = [:]
                    if let cr = r.contentRange { extra["Content-Range"] = cr }
                    self.sendResponse(conn, status: 206, contentType: ct, body: r.data, isHead: isHead, includeRanges: true, extra: extra)
                } else {
                    let (body, status, extra) = PlaylistTools.applyRange(r.data, rangeHeader: rangeHeader)
                    self.sendResponse(conn, status: status, contentType: ct, body: body, isHead: isHead, includeRanges: true, extra: extra)
                }
            default:
                if attempt < 2 {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { self.performResourceFetch(conn, token: token, remoteURL: remoteURL, rangeHeader: rangeHeader, isHead: isHead, attempt: attempt + 1) }
                } else {
                    self.sendSimple(conn, status: 502, contentType: "text/plain", body: Data(), isHead: isHead)
                }
            }
        }
    }

    private func prefetchAround(token: String, currentURL: String) {
        lock.lock()
        let list = segmentLists[token] ?? []
        lock.unlock()
        guard let idx = list.firstIndex(of: currentURL), idx + 1 < list.count else { return }
        let nextIdxs = (1...4).map { idx + $0 }.filter { $0 < list.count }
        for i in nextIdxs {
            let u = list[i]
            let ck = (token + "|" + u) as NSString
            if segmentCache.object(forKey: ck) != nil { continue }
            workQueue.async { [weak self] in
                guard let self = self else { return }
                // light check inflight to avoid duplicate prefetch
                self.lock.lock()
                let busy = self.prefetching.contains(ck as String) || self.inflight[ck as String] != nil
                if busy { self.lock.unlock(); return }
                self.prefetching.insert(ck as String)
                self.lock.unlock()
                self.fetchRemote(u, referer: self.configFor(token)?.referer ?? "", origin: self.configFor(token)?.origin ?? "", userAgent: self.configFor(token)?.userAgent ?? "", rangeHeader: nil) { [weak self] res in
                    guard let self = self else { return }
                    self.lock.lock(); self.prefetching.remove(ck as String); self.lock.unlock()
                    if case .success(let r) = res, (200...299).contains(r.status) {
                        self.segmentCache.setObject(r.data as NSData, forKey: ck, cost: r.data.count)
                    }
                }
            }
        }
    }

    private func fetchRemote(_ urlStr: String, referer: String, origin: String, userAgent: String, rangeHeader: String?, completion: @escaping (Result<RemoteResult, Error>) -> Void) {
        guard let url = URL(string: urlStr) else { completion(.failure(SiteError.badURL)); return }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(userAgent.isEmpty ? "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148" : userAgent, forHTTPHeaderField: "User-Agent")
        if !referer.isEmpty { req.setValue(referer, forHTTPHeaderField: "Referer") }
        if !origin.isEmpty { req.setValue(origin, forHTTPHeaderField: "Origin") }
        if let rg = rangeHeader, !rg.isEmpty { req.setValue(rg, forHTTPHeaderField: "Range") }
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        session.dataTask(with: req) { data, resp, err in
            if let err = err { completion(.failure(err)); return }
            guard let http = resp as? HTTPURLResponse else { completion(.failure(SiteError.emptyData)); return }
            let d = data ?? Data()
            completion(.success(RemoteResult(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), contentRange: http.value(forHTTPHeaderField: "Content-Range"), finalURL: http.url?.absoluteString ?? urlStr, data: d)))
        }.resume()
    }

    private func sendSimple(_ conn: NWConnection, status: Int, contentType: String, body: Data, isHead: Bool) {
        sendResponse(conn, status: status, contentType: contentType, body: body, isHead: isHead, includeRanges: false, extra: [:])
    }

    private func sendResponse(_ conn: NWConnection, status: Int, reason: String? = nil, contentType: String, body: Data, isHead: Bool, includeRanges: Bool, extra: [String: String]) {
        let reasonText: String = reason ?? {
            switch status {
            case 200: return "OK"
            case 206: return "Partial Content"
            case 416: return "Range Not Satisfiable"
            case 400: return "Bad Request"
            case 404: return "Not Found"
            default: return "Bad Gateway"
            }
        }()
        var h = "HTTP/1.1 \(status) \(reasonText)\r\n"
        h += "Content-Type: \(contentType)\r\n"
        h += "Content-Length: \(body.count)\r\n"
        if includeRanges { h += "Accept-Ranges: bytes\r\n" }
        h += "Cache-Control: no-store\r\n"
        h += "Connection: close\r\n"
        h += "Access-Control-Allow-Origin: *\r\n"
        for (k, v) in extra { h += "\(k): \(v)\r\n" }
        h += "\r\n"
        var packet = Data(h.utf8)
        if !isHead { packet.append(body) }
        conn.send(content: packet, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { [weak conn] in conn?.cancel() }
    }
}
