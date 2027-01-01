import SwiftUI

struct PagerBarView: View {
    let currentPage: Int
    let totalPages: Int?
    let hasMore: Bool
    let isLoading: Bool
    let onSelect: (Int) -> Void

    @State private var showJump = false
    @State private var jumpText = ""

    private var maxPage: Int { max(1, totalPages ?? (hasMore ? currentPage + 1 : currentPage)) }

    private var visiblePages: [Int] {
        let t = maxPage
        if t <= 5 { return Array(1...t) }
        var start = currentPage - 2
        start = max(1, min(start, t - 4))
        return Array(start...(start + 4))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { onSelect(max(1, currentPage - 1)) } label: {
                    Text("上一页").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                }
                .disabled(currentPage <= 1 || isLoading)
                .foregroundColor(currentPage <= 1 ? Color.gray.opacity(0.5) : Color.white)
                .background(.ultraThinMaterial, in: Capsule())

                Spacer(minLength: 4)

                Button {
                    jumpText = "\(currentPage)"
                    showJump = true
                } label: {
                    HStack(spacing: 4) {
                        if isLoading { ProgressView().scaleEffect(0.7).tint(AppTheme.accent) }
                        Text(totalPages != nil ? "第 \(currentPage) / \(totalPages!) 页" : "第 \(currentPage) 页")
                            .font(.system(size: 12, weight: .medium)).foregroundColor(AppTheme.accent)
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button { onSelect(currentPage + 1) } label: {
                    Text("下一页").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                }
                .disabled(!hasMore || isLoading)
                .foregroundColor(!hasMore ? Color.gray.opacity(0.5) : Color.white)
                .background(.ultraThinMaterial, in: Capsule())
            }

            HStack(spacing: 7) {
                ForEach(visiblePages, id: \.self) { p in
                    Button { onSelect(p) } label: {
                        Text("\(p)")
                            .font(.system(size: 13, weight: p == currentPage ? .bold : .medium))
                            .foregroundColor(p == currentPage ? .white : Color.white.opacity(0.85))
                            .frame(minWidth: 32, minHeight: 30)
                            .padding(.horizontal, 2)
                            .background(Capsule().fill(p == currentPage ? AnyShapeStyle(LinearGradient(colors: [AppTheme.accent, AppTheme.accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(.ultraThinMaterial)))
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)
                }
                Button {
                    jumpText = "\(currentPage)"
                    showJump = true
                } label: {
                    Image(systemName: "arrow.right.to.line").font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85)).frame(width: 32, height: 32).background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 14)
        .glassCard(cornerRadius: 24)
        .alert("跳转页码", isPresented: $showJump) {
            TextField("页码", text: $jumpText).keyboardType(.numberPad)
            Button("取消", role: .cancel) { }
            Button("确定") {
                if let n = Int(jumpText), n >= 1 { onSelect(min(maxPage, n)) }
            }
        }
    }
}

@ViewBuilder
func coverCard(_ card: MovieCard, encryptedCover: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        ZStack(alignment: .topLeading) {
            PosterView(url: card.cover, encrypted: encryptedCover)
                .aspectRatio(card.aspect > 0 ? card.aspect : 1.5, contentMode: .fill)
            if !card.badge.isEmpty {
                Text(card.badge)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.black.opacity(0.62), in: Capsule())
                    .padding(8)
            }
            if !card.duration.isEmpty {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text(card.duration)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6))
                            .padding(8)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        Text(card.title)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        if !card.subtitle.isEmpty {
            Text(card.subtitle)
                .font(.system(size: 11))
                .foregroundColor(.gray)
                .lineLimit(1)
        }
    }
    .padding(7)
    .glassCard(cornerRadius: 18)
}

struct FlowTags<Content: View>: Layout {
    var spacing: CGFloat = 6
    let content: Content

    init(spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x + sz.width > maxWidth && x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxWidth, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
