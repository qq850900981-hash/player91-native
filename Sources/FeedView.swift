import SwiftUI
import AVFoundation
import UIKit

final class FeedVM: ObservableObject {
    @Published var cards: [MovieCard] = []
    @Published var selectedCategoryId: String = SiteAPI.shared.defaultCategoryId
    @Published var isLoading: Bool = false
    @Published var errorMsg: String? = nil
    @Published var feedGeneration: Int = 1

    private var seenIds: Set<String> = []
    private var nextPage: Int = 1
    private var hasMore: Bool = true
    private var didInitialLoad = false

    var categories: [CatOption] { SiteAPI.shared.categoryBarItems }

    func initialLoadIfNeeded() {
        guard !didInitialLoad else { return }
        didInitialLoad = true
        loadNextPage()
    }

    func selectCategory(_ cat: CatOption) {
        guard cat.id != selectedCategoryId else { return }
        selectedCategoryId = cat.id
        resetFeed()
    }

    func reloadCurrentCategory() {
        resetFeed()
    }

    private func resetFeed() {
        feedGeneration += 1
        cards = []
        seenIds.removeAll()
        nextPage = 1
        hasMore = true
        errorMsg = nil
        loadNextPage()
    }

    func loadMoreIfNeeded(currentIndex: Int) {
        if cards.count - currentIndex <= 4 {
            loadNextPage()
        }
    }

    func loadNextPage(attempt: Int = 0) {
        guard !isLoading, hasMore else { return }
        isLoading = true
        let reqCat = selectedCategoryId
        let reqPage = nextPage
        SiteAPI.shared.loadHomePage(cat: reqCat, page: reqPage, artist: "", tag: "") { [weak self] res in
            DispatchQueue.main.async {
                guard let self = self, reqCat == self.selectedCategoryId else { return }
                self.isLoading = false
                switch res {
                case .success(let r):
                    var fresh: [MovieCard] = []
                    for c in r.cards where !self.seenIds.contains(c.id) {
                        self.seenIds.insert(c.id)
                        fresh.append(c)
                    }
                    self.cards.append(contentsOf: fresh)
                    self.nextPage = reqPage + 1
                    self.hasMore = r.hasMore && reqPage < 100
                    self.errorMsg = nil
                    if fresh.isEmpty && self.hasMore && attempt < 2 {
                        self.loadNextPage(attempt: attempt + 1)
                    }
                case .failure(let e):
                    self.hasMore = true
                    if self.cards.isEmpty { self.errorMsg = e.localizedDescription }
                }
            }
        }
    }
}

// MARK: - Native vertical paging controller wrapper

private struct VerticalFeedPager: UIViewControllerRepresentable {
    let cards: [MovieCard]
    let feedGeneration: Int
    let center: FeedPlaybackCenter
    let onIndexChange: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(cards: cards, feedGeneration: feedGeneration, center: center, onIndexChange: onIndexChange)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pvc = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .vertical, options: nil)
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.view.backgroundColor = .black
        context.coordinator.pager = pvc
        if !cards.isEmpty {
            context.coordinator.currentIndex = 0
            let vc = context.coordinator.pageVC(at: 0)
            pvc.setViewControllers([vc], direction: .forward, animated: false)
        }
        context.coordinator.lastCount = cards.count
        context.coordinator.lastGen = feedGeneration
        return pvc
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        context.coordinator.cards = cards
        context.coordinator.center = center
        context.coordinator.onIndexChange = onIndexChange

        if context.coordinator.lastGen != feedGeneration {
            context.coordinator.lastGen = feedGeneration
            context.coordinator.cache.removeAll()
            context.coordinator.currentIndex = 0
            context.coordinator.lastCount = cards.count
            if !cards.isEmpty {
                pvc.setViewControllers([context.coordinator.pageVC(at: 0)], direction: .forward, animated: false)
            } else {
                pvc.setViewControllers([], direction: .forward, animated: false)
            }
            return
        }

        if context.coordinator.lastCount != cards.count {
            context.coordinator.lastCount = cards.count
            // Refresh dataSource end-of-feed state without interrupting an active swipe
            if !context.coordinator.isTransitioning, let tag = pvc.viewControllers?.first?.view.tag, tag == context.coordinator.currentIndex, cards.indices.contains(tag) {
                pvc.setViewControllers([context.coordinator.pageVC(at: tag)], direction: .forward, animated: false)
            }
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var cards: [MovieCard]
        var feedGeneration: Int
        var center: FeedPlaybackCenter
        var onIndexChange: (Int) -> Void
        weak var pager: UIPageViewController?
        var cache: [Int: UIViewController] = [:]
        var currentIndex: Int = 0
        var lastCount: Int = 0
        var lastGen: Int = 0
        var isTransitioning: Bool = false

        init(cards: [MovieCard], feedGeneration: Int, center: FeedPlaybackCenter, onIndexChange: @escaping (Int) -> Void) {
            self.cards = cards
            self.feedGeneration = feedGeneration
            self.center = center
            self.onIndexChange = onIndexChange
            self.lastCount = cards.count
            self.lastGen = feedGeneration
        }

        func pageVC(at index: Int) -> UIViewController {
            if let vc = cache[index] { return vc }
            guard cards.indices.contains(index) else { return UIViewController() }
            let view = FeedItemView(card: cards[index], index: index, center: center)
            let host = UIHostingController(rootView: view)
            host.view.backgroundColor = .black
            host.view.tag = index
            cache[index] = host
            return host
        }

        func viewControllerBefore(_ pageViewController: UIPageViewController, viewController: UIViewController) -> UIViewController? {
            let tag = viewController.view.tag
            let idx = tag - 1
            guard idx >= 0, cards.indices.contains(idx) else { return nil }
            return pageVC(at: idx)
        }

        func viewControllerAfter(_ pageViewController: UIPageViewController, viewController: UIViewController) -> UIViewController? {
            let tag = viewController.view.tag
            let idx = tag + 1
            guard cards.indices.contains(idx) else { return nil }
            return pageVC(at: idx)
        }

        func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            isTransitioning = true
            center.pauseAll()
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            isTransitioning = false
            let visibleIdx = pageViewController.viewControllers?.first?.view.tag ?? currentIndex
            currentIndex = visibleIdx
            // Prune cached hosting controllers outside [current-2, current+2]
            for k in Array(cache.keys) where abs(k - currentIndex) > 2 { cache.removeValue(forKey: k) }
            onIndexChange(visibleIdx)
            if completed {
                center.resumeActiveIfNeeded()
            } else {
                center.resumeActiveIfNeeded()
            }
        }
    }
}

// MARK: - Player layer UIView

private final class FeedPlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct FeedPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> FeedPlayerLayerUIView {
        let v = FeedPlayerLayerUIView()
        v.backgroundColor = .clear
        v.playerLayer.backgroundColor = UIColor.clear.cgColor
        v.playerLayer.videoGravity = .resizeAspectFill
        v.playerLayer.player = player
        return v
    }

    func updateUIView(_ uiView: FeedPlayerLayerUIView, context: Context) {
        uiView.playerLayer.videoGravity = .resizeAspectFill
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

// MARK: - Single immersive page

private struct FeedItemView: View {
    let card: MovieCard
    let index: Int
    @ObservedObject var center: FeedPlaybackCenter
    @State private var expandedDesc = false
    @State private var showShare = false

    var body: some View {
        ZStack {
            Color.black
            // Cover stays underneath transparent video layer until first frame arrives
            PosterView(url: card.cover, encrypted: SiteAPI.shared.encryptedCovers)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            FeedPlayerLayerView(player: center.playersById[card.id])
                .allowsHitTesting(false)

            // Gradients for legible text
            VStack {
                LinearGradient(colors: [Color.black.opacity(0.48), Color.clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 110)
                Spacer()
                LinearGradient(colors: [Color.clear, Color.black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 210)
            }
            .allowsHitTesting(false)

            // Tap area to pause/play
            Color.clear.contentShape(Rectangle())
                .onTapGesture { center.togglePlayPause(for: card.id) }

            if center.loadingIds.contains(card.id) && center.activeCardId == card.id {
                ProgressView().scaleEffect(1.25).tint(.white).allowsHitTesting(false)
            }

            if !center.isPlaying && center.activeCardId == card.id {
                Image(systemName: "play.fill").font(.system(size: 56)).foregroundColor(.white.opacity(0.85))
                    .padding(26).background(Color.black.opacity(0.32), in: Circle())
                    .allowsHitTesting(false)
            }

            if let err = center.errorById[card.id], center.activeCardId == card.id {
                VStack(spacing: 10) {
                    Text(err).font(.subheadline).foregroundColor(.white).multilineTextAlignment(.center)
                    Button("重试") { center.retry(card: card) }
                        .font(.subheadline.bold()).foregroundColor(.white)
                        .padding(.horizontal, 22).padding(.vertical, 8)
                        .background(Color.white.opacity(0.22), in: Capsule())
                }
                .padding(20).background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, 36)
            }

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    bottomInfo
                    Spacer(minLength: 4)
                    rightActions
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
        }
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Color.white.opacity(0.16).frame(height: 2)
                    Color.white.frame(width: max(0, geo.size.width * (center.activeCardId == card.id ? center.progress : 0)), height: 2)
                }
            }
            .frame(height: 2)
            .allowsHitTesting(false)
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: shareItems())
        }
    }

    private func shareItems() -> [Any] {
        var items: [Any] = [card.title]
        if let d = center.details[card.id], let u = URL(string: d.firstEpisode?.url ?? "") { items.append(u) }
        return items
    }

    private var bottomInfo: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let ep = center.currentEpisode(for: card.id), ep.isPreview {
                Text("试看预览")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.85), in: Capsule())
            }
            Text(card.title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !card.subtitle.isEmpty {
                Text(card.subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.82))
                    .lineLimit(1)
            }
            if let d = center.details[card.id], !d.summary.isEmpty, d.summary != card.title {
                Button { withAnimation(.easeInOut(duration: 0.2)) { expandedDesc.toggle() } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.summary)
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.88))
                            .lineLimit(expandedDesc ? 5 : 1)
                            .multilineTextAlignment(.leading)
                        if d.summary.count > 18 {
                            Text(expandedDesc ? "收起" : "展开").font(.system(size: 11, weight: .semibold)).foregroundColor(.white.opacity(0.65))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rightActions: some View {
        VStack(spacing: 18) {
            Button { center.toggleLike(card.id) } label: {
                Image(systemName: center.isLiked(card.id) ? "heart.fill" : "heart")
                    .font(.system(size: 28))
                    .foregroundColor(center.isLiked(card.id) ? .red : .white)
                    .shadow(color: Color.black.opacity(0.35), radius: 4, y: 2)
            }
            Button { showShare = true } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 26))
                    .foregroundColor(.white)
                    .shadow(color: Color.black.opacity(0.35), radius: 4, y: 2)
            }
            if let d = center.details[card.id], d.episodes.count > 1 {
                Button { center.episodeSheetCard = card } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "rectangle.stack.fill").font(.system(size: 24)).foregroundColor(.white)
                        Text("选集").font(.system(size: 10, weight: .medium)).foregroundColor(.white)
                    }
                    .shadow(color: Color.black.opacity(0.35), radius: 4, y: 2)
                }
            } else {
                Button { center.detailSheetCard = card } label: {
                    Image(systemName: "info.circle").font(.system(size: 26)).foregroundColor(.white)
                        .shadow(color: Color.black.opacity(0.35), radius: 4, y: 2)
                }
            }
        }
        .padding(.bottom, 4)
    }
}

// MARK: - Episode sheet for multi-episode items inside feed

private struct FeedEpisodeSheet: View {
    let card: MovieCard
    let center: FeedPlaybackCenter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                        if let d = center.details[card.id] {
                            ForEach(d.episodes) { ep in
                                let chosen = center.currentEpisode(for: card.id)?.id == ep.id
                                Button {
                                    center.selectEpisode(card: card, episode: ep)
                                    dismiss()
                                } label: {
                                    Text(ep.locked ? "\(ep.name)·锁" : ep.name)
                                        .font(.system(size: 13, weight: chosen ? .bold : .medium))
                                        .foregroundColor(ep.locked ? Color.gray : .white)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(chosen ? Color.red.opacity(0.85) : Color.white.opacity(0.1)))
                                }
                                .disabled(ep.locked || ep.url.isEmpty)
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("选择集数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("关闭") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Top-level feed container

struct FeedView: View {
    let onOpenSearch: () -> Void
    @StateObject private var vm = FeedVM()
    @StateObject private var center = FeedPlaybackCenter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()

                VerticalFeedPager(cards: vm.cards, feedGeneration: vm.feedGeneration, center: center) { idx in
                    center.syncWindow(cards: vm.cards, index: idx, feedGen: vm.feedGeneration)
                    vm.loadMoreIfNeeded(currentIndex: idx)
                }
                .ignoresSafeArea(edges: .top)

                if vm.cards.isEmpty {
                    VStack(spacing: 14) {
                        if vm.isLoading {
                            ProgressView().scaleEffect(1.3).tint(.white)
                            Text("正在加载视频…").font(.subheadline).foregroundColor(.white.opacity(0.8))
                        } else {
                            Text(vm.errorMsg ?? "暂时没有内容").font(.subheadline).foregroundColor(.white.opacity(0.85))
                            Button("重新加载") { vm.reloadCurrentCategory() }
                                .font(.subheadline.bold()).foregroundColor(.white)
                                .padding(.horizontal, 24).padding(.vertical, 10)
                                .background(Color.white.opacity(0.2), in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.85))
                    .allowsHitTesting(vm.cards.isEmpty)
                }

                // Douyin-like transparent top bar over feed
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                ForEach(vm.categories) { cat in
                                    let active = cat.id == vm.selectedCategoryId
                                    Button { vm.selectCategory(cat) } label: {
                                        VStack(spacing: 5) {
                                            Text(cat.title)
                                                .font(.system(size: 16, weight: active ? .bold : .medium))
                                                .foregroundColor(active ? .white : .white.opacity(0.72))
                                            Capsule().fill(active ? Color.white : Color.clear).frame(width: 18, height: 3)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Button(action: onOpenSearch) {
                            Image(systemName: "magnifyingglass").font(.system(size: 20, weight: .semibold)).foregroundColor(.white)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, geo.safeAreaInsets.top + 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .ignoresSafeArea(edges: .top)
        .sheet(item: Binding(get: { center.detailSheetCard }, set: { center.detailSheetCard = $0 })) { card in
            NavigationStack { DetailView(card: card) }
                .preferredColorScheme(.dark)
        }
        .sheet(item: Binding(get: { center.episodeSheetCard }, set: { center.episodeSheetCard = $0 })) { card in
            FeedEpisodeSheet(card: card, center: center)
        }
        .onAppear {
            OrientationController.apply(.portrait)
            vm.initialLoadIfNeeded()
            if !vm.cards.isEmpty {
                center.syncWindow(cards: vm.cards, index: 0, feedGen: vm.feedGeneration)
            } else {
                // trigger initial sync as soon as first batch arrives
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if !vm.cards.isEmpty && center.playersById.isEmpty {
                        center.syncWindow(cards: vm.cards, index: 0, feedGen: vm.feedGeneration)
                    }
                }
            }
        }
        .onChange(of: vm.cards.count) { count in
            if count > 0 && center.activeCardId == nil {
                center.syncWindow(cards: vm.cards, index: 0, feedGen: vm.feedGeneration)
            }
        }
        .onDisappear {
            center.pauseAll()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                center.resumeActiveIfNeeded()
            } else {
                center.pauseAll()
            }
        }
    }
}
