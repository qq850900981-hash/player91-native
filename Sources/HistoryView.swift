import SwiftUI

struct HistoryView: View {
    @State private var items: [HistoryItem] = []
    @State private var showClear = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.bg.ignoresSafeArea()
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 38)).foregroundColor(.gray.opacity(0.6))
                        Text("暂无观看记录").font(.subheadline).foregroundColor(.gray)
                    }
                } else {
                    List {
                        ForEach(items) { item in
                            NavigationLink(value: cardFrom(item)) {
                                HStack(spacing: 12) {
                                    PosterView(url: item.cover, encrypted: SiteAPI.shared.encryptedCovers)
                                        .frame(width: 110, height: 68)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title).font(.system(size: 14, weight: .medium)).foregroundColor(.white).lineLimit(2)
                                        if !item.episodeName.isEmpty {
                                            Text(item.episodeName).font(.caption).foregroundColor(AppTheme.accent).lineLimit(1)
                                        }
                                        Text(shortDate(item.updatedAt)).font(.caption2).foregroundColor(.gray)
                                    }
                                    Spacer()
                                }
                            }
                            .listRowBackground(Color.white.opacity(0.04))
                        }
                        .onDelete { idx in
                            ProgressStore.shared.remove(ids: Set(idx.map { items[$0].id }))
                            load()
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("观看记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                if !items.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("清空") { showClear = true }.foregroundColor(AppTheme.accent)
                    }
                }
            }
            .navigationDestination(for: MovieCard.self) { card in
                DetailView(card: card)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
        .alert("清空全部观看记录与播放进度？", isPresented: $showClear) {
            Button("取消", role: .cancel) { }
            Button("清空", role: .destructive) { ProgressStore.shared.clearAll(); load() }
        }
    }

    private func cardFrom(_ item: HistoryItem) -> MovieCard {
        let isSeries = item.id.contains("drama") || item.episodeName.range(of: "第.+集", options: .regularExpression) != nil
        return MovieCard(id: item.contentId, title: item.title, cover: item.cover, subtitle: item.episodeName, badge: "", duration: "", mediaId: "", isSeries: isSeries, aspect: item.aspect > 0 ? item.aspect : 1.6)
    }

    private func load() { items = ProgressStore.shared.historyItems() }

    private func shortDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: d)
    }
}
