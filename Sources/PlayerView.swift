import SwiftUI
import AVKit
import AVFoundation

struct PlaySession: Identifiable {
    let id = UUID()
    let detail: MovieDetail
    let episode: EpisodeItem
}

private final class PlayerObserverBox {
    var statusObs: NSKeyValueObservation? = nil
    var timeObs: Any? = nil
    var playerRef: AVPlayer? = nil
    var endObs: NSObjectProtocol? = nil
    var failObs: NSObjectProtocol? = nil
    func clear() {
        statusObs?.invalidate(); statusObs = nil
        if let t = timeObs { playerRef?.removeTimeObserver(t) }
        timeObs = nil
        playerRef = nil
        if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
        if let f = failObs { NotificationCenter.default.removeObserver(f); failObs = nil }
    }
}

private final class StreamPlayerController: ObservableObject {
    @Published var player: AVPlayer? = nil
    @Published var isLoading: Bool = true
    @Published var errorText: String? = nil
    @Published var currentTitle: String = ""

    private let detail: MovieDetail
    private var episode: EpisodeItem
    private let box = PlayerObserverBox()
    private var triedProxyFallback = false
    private var isUsingProxy = false
    private var generation = 0
    private var pendingSeek: Double? = nil

    init(detail: MovieDetail, episode: EpisodeItem) {
        self.detail = detail
        self.episode = episode
        super.init()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { }
        start()
    }

    private var progressKey: String { "\(detail.id)@@\(episode.id)" }

    func switchEpisode(_ ep: EpisodeItem) {
        saveProgressNow()
        cleanupPlayer(keepAudio: true)
        episode = ep
        triedProxyFallback = false
        pendingSeek = nil
        isUsingProxy = false
        start()
    }

    func retry() {
        triedProxyFallback = false
        pendingSeek = ProgressStore.shared.position(forKey: progressKey)
        start()
    }

    func saveProgressNow() {
        guard let p = player, let item = p.currentItem else { return }
        let t = p.currentTime().seconds
        let d = item.duration.seconds
        if t.isFinite, t >= 1 {
            ProgressStore.shared.recordPosition(forKey: progressKey, position: t, duration: d.isFinite ? d : 0, title: detail.title, cover: detail.poster, episodeId: episode.id, episodeName: episode.name, aspect: detail.aspect)
        }
    }

    func start() {
        cleanupPlayer(keepAudio: true)
        let gen = generation
        isLoading = true
        errorText = nil
        currentTitle = detail.title + (detail.episodes.count > 1 ? " · " + episode.name : "")

        if pendingSeek == nil {
            let pos = ProgressStore.shared.position(forKey: progressKey)
            pendingSeek = pos > 5 ? pos : nil
        }

        if detail.needsProxy || triedProxyFallback {
            isUsingProxy = true
            StreamProxy.shared.makePlaybackURL(remoteURL: episode.url, referer: detail.streamReferer, origin: detail.streamOrigin, userAgent: SiteAPI.shared.ua) { [weak self] localURL in
                guard let self = self, gen == self.generation else { return }
                if let u = localURL { self.buildPlayer(with: AVURLAsset(url: u), gen: gen) }
                else { self.handleFailure("本地播放代理启动失败") }
            }
        } else {
            isUsingProxy = false
            guard let u = URL(string: episode.url) else { handleFailure("播放地址无效"); return }
            let asset = AVURLAsset(url: u, options: ["AVURLAssetPreferPreciseDurationAndTimingKey": true])
            buildPlayer(with: asset, gen: gen)
        }
    }

    private func buildPlayer(with asset: AVURLAsset, gen: Int) {
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 10
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true

        box.playerRef = p
        box.statusObs = item.observe(\.status, options: [.new, .initial]) { [weak self] it, _ in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard gen == self.generation else { return }
                switch it.status {
                case .readyToPlay:
                    self.isLoading = false
                    let ps = it.presentationSize
                    if ps.width > 0, ps.height > 0 {
                        OrientationController.apply(ps.width > ps.height ? .landscape : .portrait)
                    }
                    if let seek = self.pendingSeek, seek > 1 {
                        let dur = it.duration.seconds
                        let target = (dur.isFinite && dur > 0) ? min(seek, max(0, dur - 3)) : seek
                        self.player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
                        self.pendingSeek = nil
                    }
                    self.player?.play()
                case .failed:
                    self.handleFailure(it.error?.localizedDescription ?? "播放加载失败")
                default:
                    break
                }
            }
        }

        box.endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self = self, gen == self.generation else { return }
            self.advanceIfHasNext()
        }
        box.failObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
            guard let self = self, gen == self.generation else { return }
            let err = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "播放中断"
            self.handleFailure(err)
        }

        self.player = p
        box.timeObs = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 2, preferredTimescale: 600), queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isLoading = false
            self.saveProgressNow()
        }
        let savedPos = ProgressStore.shared.position(forKey: progressKey)
        ProgressStore.shared.touchHistory(contentId: detail.id, episodeId: episode.id, episodeName: episode.name, title: detail.title, cover: detail.poster, aspect: detail.aspect, progressKey: progressKey, position: savedPos, duration: 0)
        p.play()
    }

    private func handleFailure(_ message: String) {
        if !isUsingProxy, !triedProxyFallback {
            triedProxyFallback = true
            cleanupPlayer(keepAudio: true)
            let gen = generation
            isLoading = true
            errorText = nil
            StreamProxy.shared.makePlaybackURL(remoteURL: episode.url, referer: detail.streamReferer, origin: detail.streamOrigin, userAgent: SiteAPI.shared.ua) { [weak self] localURL in
                guard let self = self, gen == self.generation else { return }
                if let u = localURL { self.buildPlayer(with: AVURLAsset(url: u), gen: gen) }
                else { self.isLoading = false; self.errorText = message }
            }
            return
        }
        isLoading = false
        errorText = message
    }

    private func advanceIfHasNext() {
        saveProgressNow()
        let list = detail.playableEpisodes
        guard let idx = list.firstIndex(where: { $0.id == episode.id }), idx + 1 < list.count else { return }
        switchEpisode(list[idx + 1])
    }

    func stepEpisode(_ delta: Int) {
        let list = detail.playableEpisodes
        let idx = (list.firstIndex(where: { $0.id == episode.id }) ?? 0) + delta
        guard idx >= 0, idx < list.count else { return }
        switchEpisode(list[idx])
    }

    func cleanupPlayer(keepAudio: Bool = false) {
        generation += 1
        saveProgressNow()
        box.clear()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if !keepAudio {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    deinit { cleanupPlayer() }
}

private struct NativePlayerVC: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.showsPlaybackControls = true
        vc.videoGravity = .resizeAspectFill
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
        vc.videoGravity = .resizeAspectFill
    }
}

struct PlayerScreen: View {
    let detail: MovieDetail
    let initialEpisode: EpisodeItem
    let onClose: () -> Void

    @StateObject private var vm: StreamPlayerController

    init(detail: MovieDetail, initialEpisode: EpisodeItem, onClose: @escaping () -> Void) {
        self.detail = detail
        self.initialEpisode = initialEpisode
        self.onClose = onClose
        _vm = StateObject(wrappedValue: StreamPlayerController(detail: detail, episode: initialEpisode))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let p = vm.player {
                NativePlayerVC(player: p).ignoresSafeArea()
            }

            if vm.isLoading {
                VStack(spacing: 10) {
                    ProgressView().scaleEffect(1.2).tint(.white)
                    Text("正在缓冲…").font(.subheadline).foregroundColor(.white.opacity(0.85))
                }
                .allowsHitTesting(false)
            }

            if let err = vm.errorText {
                VStack(spacing: 14) {
                    Text("播放遇到问题").font(.headline).foregroundColor(.white)
                    Text(err).font(.subheadline).foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center)
                    HStack(spacing: 14) {
                        Button("重试") { vm.retry() }
                            .font(.subheadline.bold()).foregroundColor(.black)
                            .padding(.horizontal, 22).padding(.vertical, 10)
                            .background(Color.white, in: Capsule())
                        Button("返回") { close() }
                            .font(.subheadline.bold()).foregroundColor(.white)
                            .padding(.horizontal, 22).padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(24)
                .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 20))
                .padding(24)
            }

            VStack {
                HStack(spacing: 10) {
                    Button { close() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).foregroundColor(.white.opacity(0.92))
                            .frame(width: 32, height: 32).background(Color.black.opacity(0.32), in: Circle())
                    }
                    Spacer()
                    if detail.playableEpisodes.count > 1 {
                        Button { vm.stepEpisode(-1) } label: {
                            Image(systemName: "backward.end.fill").font(.system(size: 12)).foregroundColor(.white.opacity(0.92))
                                .frame(width: 32, height: 32).background(Color.black.opacity(0.32), in: Circle())
                        }
                        Button { vm.stepEpisode(1) } label: {
                            Image(systemName: "forward.end.fill").font(.system(size: 12)).foregroundColor(.white.opacity(0.92))
                                .frame(width: 32, height: 32).background(Color.black.opacity(0.32), in: Circle())
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                Spacer()
            }
        }
        .statusBarHidden(true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            let mask: UIInterfaceOrientationMask = detail.aspect >= 1.2 ? .landscape : .portrait
            OrientationController.apply(mask)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { OrientationController.apply(mask) }
        }
        .onDisappear {
            OrientationController.apply(.portrait)
            UIApplication.shared.isIdleTimerDisabled = false
            vm.saveProgressNow()
            vm.cleanupPlayer()
        }
    }

    private func close() {
        vm.saveProgressNow()
        vm.cleanupPlayer()
        onClose()
    }
}
