import SwiftUI

struct DetailView: View {
    let card: MovieCard
    @State private var detail: MovieDetail? = nil
    @State private var loading = true
    @State private var errorMsg: String? = nil
    @State private var selectedEpisode: EpisodeItem? = nil
    @State private var session: PlaySession? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AppTheme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard
                    if let d = detail, d.episodes.count > 1 || d.episodes.contains(where: { $0.locked || $0.isPreview }) {
                        episodeSection(d)
                    }
                    if let d = detail {
                        if !d.tags.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("标签").font(.headline).foregroundColor(.white)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 8)], alignment: .leading, spacing: 8) {
                                    ForEach(d.tags.prefix(24), id: \.self) { t in
                                        Text(t).font(.caption).foregroundColor(.white.opacity(0.85))
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(Color.white.opacity(0.08), in: Capsule())
                                    }
                                }
                            }
                        }
                        if !d.summary.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("简介").font(.headline).foregroundColor(.white)
                                Text(d.summary).font(.subheadline).foregroundColor(.white.opacity(0.78)).lineSpacing(4)
                            }
                        }
                    }
                }
                .padding(14)
                .padding(.bottom, 40)
            }

        }
        .navigationTitle("详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(AppTheme.bg.opacity(0.95), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $session) { s in
            PlayerScreen(detail: s.detail, initialEpisode: s.episode) {
                session = nil
            }
        }
        .onAppear(perform: loadDetail)
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                PosterView(url: detail?.poster ?? card.cover, encrypted: SiteAPI.shared.encryptedCovers)
                    .aspectRatio(detail?.aspect ?? card.aspect, contentMode: .fill)
                    .frame(width: 118)
                    .frame(height: 152)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 8) {
                    Text(detail?.title ?? card.title).font(.system(size: 17, weight: .bold)).foregroundColor(.white).lineLimit(4)
                    Text(detail?.subtitle ?? card.subtitle).font(.caption).foregroundColor(.gray).lineLimit(2)
                    Spacer(minLength: 2)
                    if let d = detail, let ep = selectedEpisode ?? d.firstEpisode {
                        Button { play(ep) } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text(ep.isPreview ? "立即试看" : "立即播放")
                            }
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(LinearGradient(colors: [AppTheme.accent, AppTheme.accentDeep], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    } else if loading {
                        ProgressView().tint(AppTheme.accent)
                    } else if errorMsg != nil {
                        Button("重试加载") { loadDetail() }
                            .font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(AppTheme.accent, in: Capsule())
                    }
                }
            }
            if let err = errorMsg, detail == nil {
                Text(err).font(.caption).foregroundColor(.orange)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private func episodeSection(_ d: MovieDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选集 / 线路（\(d.playableEpisodes.count) 个可播）").font(.headline).foregroundColor(.white)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                ForEach(d.episodes) { ep in
                    let chosen = (selectedEpisode?.id ?? d.firstEpisode?.id) == ep.id
                    Button {
                        if !ep.locked && !ep.url.isEmpty {
                            selectedEpisode = ep
                            play(ep)
                        }
                    } label: {
                        Text(ep.locked ? "\(ep.name)（锁）" : (ep.isPreview ? "\(ep.name)·试看" : ep.name))
                            .font(.system(size: 12, weight: chosen ? .bold : .medium))
                            .foregroundColor(ep.locked ? Color.gray.opacity(0.6) : (chosen ? .white : Color.white.opacity(0.88)))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(chosen ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(Color.white.opacity(0.08))))
                    }
                    .buttonStyle(.plain)
                    .disabled(ep.locked || ep.url.isEmpty)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private func loadDetail() {
        guard !card.id.isEmpty else { return }
        loading = true
        errorMsg = nil
        SiteAPI.shared.detail(card: card) { res in
            DispatchQueue.main.async {
                self.loading = false
                switch res {
                case .success(let d):
                    self.detail = d
                    let savedEpId = ProgressStore.shared.savedEpisodeId(for: d.id)
                    if let sid = savedEpId, let found = d.playableEpisodes.first(where: { $0.id == sid }) {
                        self.selectedEpisode = found
                    } else {
                        self.selectedEpisode = d.firstEpisode
                    }
                case .failure(let e):
                    self.errorMsg = e.localizedDescription
                }
            }
        }
    }

    private func play(_ ep: EpisodeItem) {
        guard let d = detail else { return }
        session = PlaySession(detail: d, episode: ep)
    }
}
