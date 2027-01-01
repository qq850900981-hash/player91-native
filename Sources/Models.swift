import Foundation

struct SettingField: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let title: String
    let placeholder: String
}

struct CatOption: Identifiable, Hashable {
    let id: String
    let title: String
}

struct MovieCard: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var cover: String
    var subtitle: String
    var badge: String
    var duration: String
    var mediaId: String
    var isSeries: Bool
    var aspect: Double
}

struct EpisodeItem: Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var locked: Bool
    var isPreview: Bool
    var tag: String
}

struct MovieDetail {
    var id: String
    var title: String
    var poster: String
    var summary: String
    var subtitle: String
    var tags: [String]
    var episodes: [EpisodeItem]
    var aspect: Double
    var needsProxy: Bool
    var streamReferer: String
    var streamOrigin: String

    var playableEpisodes: [EpisodeItem] { episodes.filter { !$0.locked && !$0.url.isEmpty } }
    var firstEpisode: EpisodeItem? { playableEpisodes.first }
}

struct HistoryItem: Identifiable, Codable {
    var id: String
    var contentId: String
    var episodeId: String
    var episodeName: String
    var title: String
    var cover: String
    var aspect: Double
    var updatedAt: Date
}

final class ProgressStore {
    static let shared = ProgressStore()
    private let lock = NSLock()
    private let defaults = UserDefaults.standard
    private let itemsKey = "watch_history_v1"
    private let posPrefix = "play_pos_"

    private struct ProgressEntry: Codable {
        var position: Double
        var duration: Double
        var title: String
        var cover: String
        var episodeId: String
        var episodeName: String
        var updatedAt: Date
    }

    private func readAll() -> [String: ProgressEntry] {
        guard let data = defaults.data(forKey: itemsKey),
              let dict = try? JSONDecoder().decode([String: ProgressEntry].self, from: data) else { return [:] }
        return dict
    }

    private func writeAll(_ dict: [String: ProgressEntry]) {
        if let data = try? JSONEncoder().encode(dict) { defaults.set(data, forKey: itemsKey) }
    }

    func recordPosition(forKey contentKey: String, position: Double, duration: Double, title: String, cover: String, episodeId: String, episodeName: String, aspect: Double) {
        guard position.isFinite, position >= 1 else { return }
        lock.lock(); defer { lock.unlock() }
        var dict = readAll()
        dict[contentKey] = ProgressEntry(position: position, duration: duration, title: title, cover: cover, episodeId: episodeId, episodeName: episodeName, updatedAt: Date())
        writeAll(dict)
        // also mirror to legacy simple position key for quick lookup
        defaults.set(position, forKey: posPrefix + contentKey)
    }

    func position(forKey contentKey: String) -> Double {
        lock.lock()
        let dict = readAll()
        lock.unlock()
        if let e = dict[contentKey] { return e.position }
        return defaults.double(forKey: posPrefix + contentKey)
    }

    func touchHistory(contentId: String, episodeId: String, episodeName: String, title: String, cover: String, aspect: Double, progressKey: String, position: Double, duration: Double) {
        lock.lock(); defer { lock.unlock() }
        var dict = readAll()
        dict[progressKey] = ProgressEntry(position: position, duration: duration, title: title, cover: cover, episodeId: episodeId, episodeName: episodeName, updatedAt: Date())
        writeAll(dict)
        defaults.set(position, forKey: posPrefix + progressKey)
        _ = aspect
    }

    func historyItems() -> [HistoryItem] {
        lock.lock()
        let dict = readAll()
        lock.unlock()
        return dict.map { key, e in
            HistoryItem(id: key, contentId: key.components(separatedBy: "@@").first ?? key, episodeId: e.episodeId, episodeName: e.episodeName, title: e.title, cover: e.cover, aspect: 1.4, updatedAt: e.updatedAt)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    func savedEpisodeId(for contentId: String) -> String? {
        lock.lock()
        let dict = readAll()
        lock.unlock()
        let prefix = contentId + "@@"
        let match = dict.filter { $0.key.hasPrefix(prefix) }.max { $0.value.updatedAt < $1.value.updatedAt }
        return match?.value.episodeId
    }

    func remove(ids: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        var dict = readAll()
        for id in ids { dict.removeValue(forKey: id); defaults.removeObject(forKey: posPrefix + id) }
        writeAll(dict)
    }

    func clearAll() {
        lock.lock(); defer { lock.unlock() }
        let dict = readAll()
        for k in dict.keys { defaults.removeObject(forKey: posPrefix + k) }
        defaults.removeObject(forKey: itemsKey)
    }
}
