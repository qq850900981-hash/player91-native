import SwiftUI

final class SearchVM: ObservableObject {
    @Published var query: String = ""
    @Published var scope: Int = 0
    @Published var cards: [MovieCard] = []
    @Published var currentPage: Int = 1
    @Published var totalPages: Int? = nil
    @Published var hasMore: Bool = false
    @Published var isLoading: Bool = false
    @Published var errorMsg: String? = nil
    @Published var searchedOnce = false

    private var reqSeq = 0

    var scopes: [String] { SiteAPI.shared.searchScopes }
    var hotWords: [String] { SiteAPI.shared.hotKeywords }

    func submit(resetPage: Bool = true) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return }
        if resetPage { currentPage = 1 }
        loadPage(currentPage)
    }

    func selectScope(_ s: Int) {
        guard s != scope else { return }
        scope = s
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { submit() }
    }

    func selectPage(_ p: Int) {
        guard p >= 1 else { return }
        currentPage = p
        loadPage(p)
    }

    private func loadPage(_ page: Int) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        reqSeq += 1
        let seq = reqSeq
        isLoading = true
        errorMsg = nil
        searchedOnce = true
        SiteAPI.shared.search(keyword: q, scope: scope, page: page) { [weak self] res in
            DispatchQueue.main.async {
                guard let self = self, seq == self.reqSeq else { return }
                self.isLoading = false
                switch res {
                case .success(let r):
                    self.cards = r.cards
                    self.currentPage = page
                    self.totalPages = r.totalPages
                    self.hasMore = r.hasMore
                case .failure(let e):
                    self.errorMsg = e.localizedDescription
                }
            }
        }
    }
}

struct SearchView: View {
    @ObservedObject var vm: SearchVM
    @State private var path = NavigationPath()

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AppTheme.bg.ignoresSafeArea()
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundColor(.gray)
                            TextField("搜索关键词 / 博主 / 标题", text: $vm.query)
                                .foregroundColor(.white)
                                .submitLabel(.search)
                                .onSubmit { vm.submit() }
                                .autocorrectionDisabled(true)
                            if !vm.query.isEmpty {
                                Button { vm.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.gray) }
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                        Button("搜索") { vm.submit() }
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(LinearGradient(colors: [AppTheme.accent, AppTheme.accentDeep], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .padding(.horizontal, 14).padding(.top, 8)

                    if vm.scopes.count > 1 {
                        HStack(spacing: 8) {
                            ForEach(Array(vm.scopes.enumerated()), id: \.offset) { idx, label in
                                Button { vm.selectScope(idx) } label: {
                                    Text(label).font(.system(size: 12, weight: vm.scope == idx ? .bold : .medium))
                                        .glassPill(active: vm.scope == idx)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !vm.hotWords.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("热门搜索 / 推荐标签").font(.caption).foregroundColor(.gray)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 8)], alignment: .leading, spacing: 8) {
                                        ForEach(vm.hotWords, id: \.self) { w in
                                            Button {
                                                vm.query = w
                                                vm.submit()
                                            } label: {
                                                Text(w).font(.system(size: 12)).foregroundColor(.white.opacity(0.9))
                                                    .padding(.horizontal, 11).padding(.vertical, 6)
                                                    .background(Color.white.opacity(0.08), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                            }

                            if vm.isLoading && vm.cards.isEmpty {
                                HStack { Spacer(); ProgressView().tint(AppTheme.accent); Spacer() }.padding(.vertical, 40)
                            }
                            if let err = vm.errorMsg, vm.cards.isEmpty {
                                VStack(spacing: 10) {
                                    Text(err).font(.subheadline).foregroundColor(.white.opacity(0.8))
                                    Button("重试") { vm.submit() }.font(.subheadline.bold()).glassPill(active: true)
                                }
                                .frame(maxWidth: .infinity).padding(.top, 40)
                            }
                            if vm.searchedOnce && !vm.isLoading && vm.cards.isEmpty && vm.errorMsg == nil {
                                Text("没有找到匹配内容，换个关键词试试").font(.subheadline).foregroundColor(.gray)
                                    .frame(maxWidth: .infinity).padding(.top, 40)
                            }

                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(vm.cards) { card in
                                    NavigationLink(value: card) {
                                        coverCard(card, encryptedCover: SiteAPI.shared.encryptedCovers)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)

                            if !vm.cards.isEmpty {
                                PagerBarView(currentPage: vm.currentPage, totalPages: vm.totalPages, hasMore: vm.hasMore, isLoading: vm.isLoading) { p in
                                    vm.selectPage(p)
                                }
                                .padding(.horizontal, 12)
                            }
                            Color.clear.frame(height: 30)
                        }
                        .padding(.top, 4)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: MovieCard.self) { card in
                DetailView(card: card)
            }
        }
        .preferredColorScheme(.dark)
    }
}
