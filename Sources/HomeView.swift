import SwiftUI

final class HomeVM: ObservableObject {
    @Published var cards: [MovieCard] = []
    @Published var currentPage: Int = 1
    @Published var totalPages: Int? = nil
    @Published var hasMore: Bool = true
    @Published var isLoading: Bool = false
    @Published var errorMsg: String? = nil
    @Published var selectedCategoryId: String = SiteAPI.shared.defaultCategoryId
    @Published var artistFilter: String = ""
    @Published var tagFilter: String = ""
    @Published var pickerKind: String? = nil
    @Published var pickerItems: [CatOption] = []
    @Published var pickerLoading: Bool = false
    @Published var showSettings: Bool = false

    private var reqSeq = 0
    private var didInitialLoad = false

    var categoryBarItems: [CatOption] { SiteAPI.shared.categoryBarItems }

    func initialLoadIfNeeded() {
        guard !didInitialLoad else { return }
        didInitialLoad = true
        refresh()
    }

    func refresh() {
        loadPage(currentPage)
    }

    func selectCategory(_ cat: CatOption) {
        if cat.id == "__artists__" { openPicker("artist"); return }
        if cat.id == "__tags__" { openPicker("tag"); return }
        guard cat.id != selectedCategoryId else { return }
        selectedCategoryId = cat.id
        currentPage = 1
        cards = []
        errorMsg = nil
        loadPage(1)
    }

    func selectPage(_ page: Int) {
        let p = max(1, page)
        guard p != currentPage || cards.isEmpty else { return }
        currentPage = p
        loadPage(p)
    }

    func clearArtistFilter() { artistFilter = ""; currentPage = 1; loadPage(1) }
    func clearTagFilter() { tagFilter = ""; currentPage = 1; loadPage(1) }

    func applyPickerItem(_ item: CatOption) {
        if pickerKind == "artist" { artistFilter = item.title }
        if pickerKind == "tag" { tagFilter = item.title }
        pickerKind = nil
        selectedCategoryId = SiteAPI.shared.defaultCategoryId
        currentPage = 1
        cards = []
        loadPage(1)
    }

    func openPicker(_ kind: String) {
        pickerKind = kind
        pickerLoading = true
        pickerItems = []
        SiteAPI.shared.pickerItems(kind: kind) { [weak self] res in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pickerLoading = false
                if case .success(let items) = res { self.pickerItems = items }
            }
        }
    }

    private func loadPage(_ page: Int) {
        reqSeq += 1
        let seq = reqSeq
        isLoading = true
        errorMsg = nil
        SiteAPI.shared.loadHomePage(cat: selectedCategoryId, page: page, artist: artistFilter, tag: tagFilter) { [weak self] res in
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
                    self.hasMore = false
                }
            }
        }
    }
}

struct HomeView: View {
    @ObservedObject var vm: HomeVM
    @State private var path = NavigationPath()

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AppTheme.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    topGlassHeader
                    ZStack {
                        ScrollView {
                            VStack(spacing: 12) {
                                if !vm.artistFilter.isEmpty || !vm.tagFilter.isEmpty {
                                    activeFilterBar.padding(.horizontal, 12)
                                }
                                if vm.cards.isEmpty && !vm.isLoading && vm.errorMsg == nil {
                                    Text("当前条件下暂无内容").font(.subheadline).foregroundColor(.gray).padding(.top, 60)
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

                                if vm.cards.isEmpty && !vm.isLoading && vm.errorMsg == nil {
                                    EmptyView()
                                }

                                if vm.errorMsg != nil && vm.cards.isEmpty {
                                    VStack(spacing: 12) {
                                        Text(vm.errorMsg ?? "").font(.subheadline).foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center)
                                        Button("点击重试") { vm.refresh() }
                                            .font(.subheadline.bold()).foregroundColor(.white).padding(.horizontal, 24).padding(.vertical, 10)
                                            .background(AppTheme.accent, in: Capsule())
                                    }
                                    .padding(20).glassCard(cornerRadius: 24)
                                }

                                if !vm.cards.isEmpty {
                                    PagerBarView(currentPage: vm.currentPage, totalPages: vm.totalPages, hasMore: vm.hasMore, isLoading: vm.isLoading) { p in
                                        vm.selectPage(p)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.top, 4)
                                }
                                Color.clear.frame(height: 24)
                            }
                            .padding(.top, 10)
                        }
                        .refreshable { vm.refresh() }

                        if vm.isLoading && vm.cards.isEmpty {
                            VStack(spacing: 12) {
                                ProgressView().scaleEffect(1.2).tint(AppTheme.accent)
                                Text("正在加载…").font(.subheadline).foregroundColor(.white.opacity(0.85))
                            }
                            .padding(.horizontal, 32).padding(.vertical, 24)
                            .glassCard(cornerRadius: 24)
                        }
                    }
                }
            }
            .navigationDestination(for: MovieCard.self) { card in
                DetailView(card: card)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .onAppear { vm.initialLoadIfNeeded() }
        .sheet(isPresented: Binding(get: { vm.pickerKind != nil }, set: { if !$0 { vm.pickerKind = nil } })) {
            OptionPickerSheet(title: vm.pickerKind == "artist" ? "选择博主" : "选择题材", items: vm.pickerItems, isLoading: vm.pickerLoading) { item in
                vm.applyPickerItem(item)
            }
        }
        .sheet(isPresented: $vm.showSettings) {
            SettingsSheet()
        }
    }

    private var activeFilterBar: some View {
        HStack(spacing: 8) {
            if !vm.artistFilter.isEmpty {
                Button { vm.clearArtistFilter() } label: {
                    HStack(spacing: 4) {
                        Text("博主：\(vm.artistFilter)").font(.system(size: 12))
                        Image(systemName: "xmark").font(.system(size: 10))
                    }
                    .foregroundColor(.white).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(AppTheme.accent.opacity(0.75), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if !vm.tagFilter.isEmpty {
                Button { vm.clearTagFilter() } label: {
                    HStack(spacing: 4) {
                        Text("题材：\(vm.tagFilter)").font(.system(size: 12))
                        Image(systemName: "xmark").font(.system(size: 10))
                    }
                    .foregroundColor(.white).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(AppTheme.accent.opacity(0.75), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private var topGlassHeader: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [AppTheme.accent, AppTheme.accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 28, height: 28)
                    .overlay(Text(SiteAPI.shared.shortBadge).font(.system(size: 13, weight: .black)).foregroundColor(.white))
                Text(SiteAPI.shared.appTitle).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundColor(.white)
                Spacer()
                Button { vm.showSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 16)).foregroundColor(.white.opacity(0.85))
                        .frame(width: 34, height: 34).background(.ultraThinMaterial, in: Circle())
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.categoryBarItems) { cat in
                        let active = (cat.id == vm.selectedCategoryId && vm.artistFilter.isEmpty && vm.tagFilter.isEmpty)
                            || (cat.id == "__artists__" && !vm.artistFilter.isEmpty)
                            || (cat.id == "__tags__" && !vm.tagFilter.isEmpty)
                        Button { vm.selectCategory(cat) } label: {
                            Text(cat.title)
                                .font(.system(size: 13, weight: active ? .bold : .medium))
                                .foregroundColor(active ? .white : Color.white.opacity(0.85))
                                .padding(.horizontal, 13).padding(.vertical, 7)
                                .background(Capsule().fill(active ? AnyShapeStyle(LinearGradient(colors: [AppTheme.accent, AppTheme.accentDeep], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(.ultraThinMaterial)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
            }
        }
        .background(
            ZStack {
                AppTheme.bg
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [AppTheme.accentDeep.opacity(0.30), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .ignoresSafeArea(edges: .top)
        )
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }
    }
}

struct OptionPickerSheet: View {
    let title: String
    let items: [CatOption]
    let isLoading: Bool
    let onPick: (CatOption) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filterText = ""

    private var filtered: [CatOption] {
        let q = filterText.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return items }
        return items.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.bg.ignoresSafeArea()
                VStack(spacing: 10) {
                    TextField("搜索筛选…", text: $filterText)
                        .padding(11)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                    if isLoading {
                        ProgressView().tint(AppTheme.accent).padding(.top, 40)
                    } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 8) {
                                ForEach(filtered) { item in
                                    Button {
                                        onPick(item)
                                        dismiss()
                                    } label: {
                                        Text(item.title)
                                            .font(.system(size: 13))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 14)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("关闭") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var savedToast = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.bg.ignoresSafeArea()
                Form {
                    Section("源与播放设置") {
                        ForEach(SiteAPI.shared.settingsFields()) { f in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(f.title).font(.subheadline)
                                TextField(f.placeholder, text: Binding(get: { values[f.key] ?? "" }, set: { values[f.key] = $0 }))
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                                    .foregroundColor(.primary)
                            }
                        }
                        Button("保存设置") {
                            SiteAPI.shared.saveSettings(values)
                            savedToast = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dismiss() }
                        }
                    }
                    Section("本地数据") {
                        Button("清空观看记录与播放进度", role: .destructive) { showClearConfirm = true }
                        Text("播放失败或长时间未更新时，可先下拉首页刷新，或点此清除缓存后重试。")
                            .font(.caption).foregroundColor(.gray)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("完成") { dismiss() } } }
            .overlay(alignment: .bottom) {
                if savedToast {
                    Text("已保存").font(.subheadline.bold()).padding(.horizontal, 20).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 20)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { values = SiteAPI.shared.currentSettingsValues() }
        .alert("清空观看记录？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) { }
            Button("清空", role: .destructive) { ProgressStore.shared.clearAll() }
        }
    }
}
