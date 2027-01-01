import Foundation
import SwiftUI
import UIKit
import CryptoKit

final class PosterLoader {
    static let shared = PosterLoader()

    private let cache = NSCache<NSString, NSData>()
    private let lock = NSLock()
    private var inflight: [String: [(Result<UIImage, Error>) -> Void]] = [:]
    private let session: URLSession
    private let ioQueue = DispatchQueue(label: "poster.io", qos: .utility)

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
        session = URLSession(configuration: cfg)
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    private func diskURL(_ key: String) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PosterCache", isDirectory: true)
        if let d = dir { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let md5 = Insecure.MD5.hash(data: Data(key.utf8)).map { String(format: "%02x", UInt32($0)) }.joined()
        return dir?.appendingPathComponent(md5 + ".bin")
    }

    func load(_ urlStr: String, encrypted: Bool = false, completion: @escaping (Result<UIImage, Error>) -> Void) {
        let key = (encrypted ? "enc1|" : "raw1|") + urlStr
        if let d = cache.object(forKey: key as NSString) {
            if let img = UIImage(data: d as Data) { completion(.success(img)); return }
            cache.removeObject(forKey: key as NSString)
        }
        lock.lock()
        if inflight[key] != nil {
            inflight[key]?.append(completion)
            lock.unlock()
            return
        }
        inflight[key] = [completion]
        lock.unlock()

        ioQueue.async { [weak self] in
            guard let self = self else { return }
            if let fp = self.diskURL(key), let d = try? Data(contentsOf: fp), let img = UIImage(data: d) {
                self.cache.setObject(d as NSData, forKey: key as NSString, cost: d.count)
                self.finish(key, .success(img))
                return
            }
            self.fetchRemote(key, urlStr: urlStr, encrypted: encrypted)
        }
    }

    private func fetchRemote(_ key: String, urlStr: String, encrypted: Bool, attempt: Int = 0) {
        guard let url = URL(string: urlStr) else {
            finish(key, .failure(SiteError.badURL))
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        req.setValue("image/avif,image/webp,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if url.host?.contains("5gcdn") == true {
            req.setValue("https://tangxinvlog.pro/", forHTTPHeaderField: "Referer")
            req.setValue("https://tangxinvlog.pro", forHTTPHeaderField: "Origin")
        }
        session.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            if let data = data, (resp as? HTTPURLResponse)?.statusCode == 200 {
                if let img = UIImage(data: data) {
                    self.cache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
                    if let fp = self.diskURL(key) { try? data.write(to: fp, options: .atomic) }
                    self.finish(key, .success(img))
                    return
                }
                if encrypted, let plain = CryptoBox.cbcDecryptPKCS7(data, key: Data("f5d965df75336270".utf8), iv: Data("97b60394abc2fbe1".utf8)), let img = UIImage(data: plain) {
                    self.cache.setObject(plain as NSData, forKey: key as NSString, cost: plain.count)
                    if let fp = self.diskURL(key) { try? plain.write(to: fp, options: .atomic) }
                    self.finish(key, .success(img))
                    return
                }
                // raw image with odd header: try jpg/png rewrap not needed; fail through retry
            }
            if attempt < 2 {
                DispatchQueue.global().asyncAfter(deadline: .now() + Double(attempt + 1) * 0.6) { [weak self] in
                    self?.fetchRemote(key, urlStr: urlStr, encrypted: encrypted, attempt: attempt + 1)
                }
            } else {
                self.finish(key, .failure(err ?? SiteError.httpStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)))
            }
        }.resume()
    }

    private func finish(_ key: String, _ result: Result<UIImage, Error>) {
        lock.lock()
        let callbacks = inflight.removeValue(forKey: key) ?? []
        lock.unlock()
        DispatchQueue.main.async {
            for cb in callbacks { cb(result) }
        }
    }
}

struct PosterView: View {
    let url: String
    var encrypted: Bool = false
    var contentMode: ContentMode = .fill
    @State private var image: UIImage? = nil

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(Color.white.opacity(0.04))
                    .overlay(ProgressView().tint(Color.white.opacity(0.45)))
            }
        }
        .clipped()
        .onAppear(perform: loadIfNeeded)
        .onChange(of: url) { _ in
            image = nil
            loadIfNeeded()
        }
    }

    private func loadIfNeeded() {
        guard image == nil, !url.isEmpty else { return }
        PosterLoader.shared.load(url, encrypted: encrypted) { res in
            if case .success(let img) = res { image = img }
        }
    }
}
