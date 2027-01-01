import SwiftUI
import AVFoundation

final class FeedPlaybackCenter: ObservableObject {
    @Published private(set) var playersById: [String: AVPlayer] = [:]
    @Published private(set) var loadingIds: Set<String> = []
    @Published private(set) var errorById: [String: String] = [:]
    @Published private(set) var activeCardId: String? = nil
    @Published private(set) var isPlaying: Bool = true
    @Published private(set) var progress: Double = 0
    @Published private(set) var details: [String: MovieDetail] = [:]
    @Published private(set) var likedIds: Set<String> = []

    @Published var detailSheetCard: MovieCard? = nil
    @Published var episodeSheetCard: MovieCard? = nil

    private final class TrackHandle {
        var statusObs: NSKeyValueObservation? = nil
        var timeObs: Any? = nil
        var endObs: NSObjectProtocol? = nil
        var player: AVPlayer? = nil
        var episode: EpisodeItem? = nil
        var lastSaved: Date = Date.distantPast
        func clear() {
            statusObs?.invalidate(); statusObs = nil
            if let t = timeObs, let p = player { p.removeTimeObserver(t); timeObs = nil }
            if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
            player?.pause()
            player?.replaceCurrentItem(with: nil)
        }
    }

    private var handles: [String: TrackHandle] = [:]
    private var chosenEpisodeIds: [String: String] = [:]
    private var proxyFallbackIds: Set<String> = []
    private var currentCards: [MovieCard] = []
    private var currentIndex: Int = 0
    private var feedGeneration: Int = -1

    private let likeKey = "u91_feed_likes_v1"

    init() {
        likedIds = Set(UserDefaults.standard.stringArray(forKey: likeKey) ?? [])
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { }
    }

    func isLiked(_ id: String) -> Bool { likedIds.contains(id) }

    func toggleLike(_ id: String) {
        if likedIds.contains(id) { likedIds.remove(id) } else { likedIds.insert(id) }
        UserDefaults.standard.set(Array(likedIds), forKey: likeKey)
    }

    func isActive(_ cardId: String) -> Bool { activeCardId == cardId }

    func currentEpisode(for cardId: String) -> EpisodeItem? {
        guard let d = details[cardId] else { return nil }
        if let eid = chosenEpisodeIds[cardId], let ep = d.episodes.first(where: { $0.id == eid }) { return ep }
        return d.firstEpisode
    }

    // Called whenever page changes or cards list refreshes
    func syncWindow(cards: [MovieCard], index: Int, feedGen: Int, forceReload: Bool = false) {
        guard index >= 0, index < cards.count else { return }
        if feedGeneration != feedGen {
            feedGeneration = feedGen
            clearAllTracks()
            chosenEpisodeIds.removeAll()
            details.removeAll()
        }
        currentCards = cards
        currentIndex = index
        let card = cards[index]
        activeCardId = card.id
        isPlaying = true

        // Keep only [index-1, index+1] window
        let keepIds = Set((max(0, index - 1)...min(cards.count - 1, index + 1)).map { cards[$0].id })
        for id in Array(handles.keys) where !keepIds.contains(id) {
            removeTrack(id)
        }

        ensureTrack(for: card, isPreload: false)
        if index + 1 < cards.count {
            ensureTrack(for: cards[index + 1], isPreload: true)
        }
        if index - 1 >= 0, handles[cards[index - 1].id] != nil {
            // Already alive previous player stays paused at current position
        }
        for (id, h) in handles where id != card.id { h.player?.pause() }
        if forceReload { retry(card: card) }
    }

    private func ensureTrack(for card: MovieCard, isPreload: Bool) {
        if let h = handles[card.id], h.player != nil { return }
        if loadingIds.contains(card.id) { return }
        loadingIds.insert(card.id)
        errorById.removeValue(forKey: card.id)
        proxyFallbackIds.remove(card.id)

        if let detail = details[card.id] {
            buildTrack(for: card, detail: detail, useProxy: detail.needsProxy || proxyFallbackIds.contains(card.id))
        } else {
            SiteAPI.shared.detail(card: card) { [weak self] res in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    // Cards list might have reset while resolving
                    guard self.currentCards.contains(where: { $0.id == card.id }) else {
                        self.loadingIds.remove(card.id)
                        return
                    }
                    switch res {
                    case .success(let d):
                        self.details[card.id] = d
                        if d.firstEpisode == nil {
                            self.loadingIds.remove(card.id)
                            self.errorById[card.id] = "该视频暂无可用播放源"
                            return
                        }
                        self.buildTrack(for: card, detail: d, useProxy: d.needsProxy || self.proxyFallbackIds.contains(card.id))
                    case .failure(let e):
                        self.loadingIds.remove(card.id)
                        if card.id == self.activeCardId { self.errorById[card.id] = e.localizedDescription }
                    }
                }
            }
        }
    }

    private func buildTrack(for card: MovieCard, detail: MovieDetail, useProxy: Bool) {
        removeTrack(card.id)
        loadingIds.insert(card.id)

        let ep = currentEpisode(for: card.id) ?? detail.firstEpisode
        guard let episode = ep, !episode.url.isEmpty else {
            loadingIds.remove(card.id)
            errorById[card.id] = "该视频暂无可用播放源"
            return
        }

        if useProxy {
            StreamProxy.shared.makePlaybackURL(remoteURL: episode.url, referer: detail.streamReferer, origin: detail.streamOrigin, userAgent: SiteAPI.ua) { [weak self] localURL in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    guard self.currentCards.contains(where: { $0.id == card.id }) else { return }
                    if let u = localURL {
                        self.installPlayer(card: card, detail: detail, episode: episode, url: u)
                    } else {
                        self.loadingIds.remove(card.id)
                        self.errorById[card.id] = "播放代理启动失败"
                    }
                }
            }
        } else if let u = URL(string: episode.url) {
            installPlayer(card: card, detail: detail, episode: episode, url: u)
        } else {
            loadingIds.remove(card.id)
            errorById[card.id] = "播放地址无效"
        }
    }

    private func installPlayer(card: MovieCard, detail: MovieDetail, episode: EpisodeItem, url: URL) {
        let h = TrackHandle()
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        item.preferredForwardBufferDuration = 8
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        p.isMuted = false
        h.player = p
        h.episode = episode
        handles[card.id] = h
        playersById[card.id] = p

        let cardId = card.id
        h.statusObs = item.observe(\.status, options: [.new, .initial]) { [weak self] it, _ in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard let handle = self.handles[cardId], handle.player === p else { return }
                switch it.status {
                case .readyToPlay:
                    self.loadingIds.remove(cardId)
                    self.errorById.removeValue(forKey: cardId)
                    if cardId == self.activeCardId && self.isPlaying {
                        p.play()
                    } else {
                        p.pause()
                    }
                case .failed:
                    self.loadingIds.remove(cardId)
                    let msg = it.error?.localizedDescription ?? "播放失败"
                    self.handleTrackFailure(card: card, message: msg)
                default:
                    break
                }
            }
        }

        h.timeObs = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            guard let self = self else { return }
            guard cardId == self.activeCardId else { return }
            let cur = time.seconds
            let dur = item.duration.seconds
            if cur.isFinite, dur.isFinite, dur > 0 {
                self.progress = max(0, min(1, cur / dur))
            }
            let now = Date()
            if now.timeIntervalSince(h.lastSaved) >= 3 {
                h.lastSaved = now
                ProgressStore.shared.touchHistory(contentId: card.id, episodeId: episode.id, episodeName: episode.name, title: card.title, cover: card.cover, aspect: card.aspect, progressKey: "\(card.id)@@\(episode.id)", position: cur.isFinite ? cur : 0, duration: dur.isFinite ? dur : 0)
            }
        }

        h.endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self = self, cardId == self.activeCardId else { return }
            // Short-video Douyin loop
            self.progress = 0
            p.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                p.play()
            }
        }

        ProgressStore.shared.touchHistory(contentId: card.id, episodeId: episode.id, episodeName: episode.name, title: card.title, cover: card.cover, aspect: card.aspect, progressKey: "\(card.id)@@\(episode.id)", position: 0, duration: 0)

        if cardId == activeCardId && isPlaying {
            p.play()
        } else {
            p.pause()
        }
    }

    private func handleTrackFailure(card: MovieCard, message: String) {
        // First failure: try local stream proxy fallback once (useful if CDN needs referer / range handling)
        if !proxyFallbackIds.contains(card.id), let d = details[card.id] {
            proxyFallbackIds.insert(card.id)
            buildTrack(for: card, detail: d, useProxy: true)
            return
        }
        if card.id == activeCardId { errorById[card.id] = message }
    }

    func retry(card: MovieCard) {
        loadingIds.remove(card.id)
        errorById.removeValue(forKey: card.id)
        proxyFallbackIds.remove(card.id)
        removeTrack(card.id)
        isPlaying = true
        if activeCardId == card.id {
            if let d = details[card.id] {
                buildTrack(for: card, detail: d, useProxy: d.needsProxy)
            } else {
                ensureTrack(for: card, isPreload: false)
            }
        }
    }

    func selectEpisode(card: MovieCard, episode: EpisodeItem) {
        chosenEpisodeIds[card.id] = episode.id
        detailSheetCard = nil
        episodeSheetCard = nil
        if activeCardId == card.id, let d = details[card.id] {
            removeTrack(card.id)
            buildTrack(for: card, detail: d, useProxy: d.needsProxy || proxyFallbackIds.contains(card.id))
            isPlaying = true
        }
    }

    func togglePlayPause(for cardId: String) {
        guard cardId == activeCardId, let p = handles[cardId]?.player else { return }
        if isPlaying {
            p.pause()
            isPlaying = false
        } else {
            p.play()
            isPlaying = true
        }
    }

    func pauseAll() {
        for (_, h) in handles { h.player?.pause() }
    }

    func resumeActiveIfNeeded() {
        guard let id = activeCardId, isPlaying, let p = handles[id]?.player else { return }
        p.play()
    }

    private func removeTrack(_ id: String) {
        if let h = handles.removeValue(forKey: id) {
            h.clear()
        }
        playersById.removeValue(forKey: id)
        loadingIds.remove(id)
    }

    private func clearAllTracks() {
        for (id, _) in handles { removeTrack(id) }
        handles.removeAll()
        playersById.removeAll()
        loadingIds.removeAll()
    }

    deinit { clearAllTracks() }
}
