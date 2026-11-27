import SwiftUI
import GrainMetadata

/// Подборка целиком — жанр или лента с главной («Все» у заголовка).
///
/// Шапка — на кадре первого фильма подборки, ниже — сетка постеров с
/// оценками, догружается страницами при прокрутке.
struct CollectionScreen: View {
    enum Source: Hashable {
        case feed(CatalogFeed)
        /// Номер в ``GenreChoice/all``.
        case genre(Int)
    }

    let source: Source
    let zoom: Namespace.ID?

    @Environment(AppModel.self) private var model
    @State private var kind: MediaKind
    @State private var items: [MediaSummary] = []
    @State private var page = 1
    @State private var loading = false
    @State private var exhausted = false
    @State private var error: String?

    init(source: Source, zoom: Namespace.ID?) {
        self.source = source
        self.zoom = zoom
        _kind = State(initialValue: Self.kinds(for: source).first ?? .movie)
    }

    private static func kinds(for source: Source) -> [MediaKind] {
        switch source {
        case .feed(let feed):
            return feed.kind.map { [$0] } ?? []
        case .genre(let index):
            let genre = GenreChoice.all[index]
            return [genre.movieID.map { _ in MediaKind.movie }, genre.showID.map { _ in MediaKind.tv }].compactMap { $0 }
        }
    }

    private var title: String {
        switch source {
        case .feed(let feed): feed.title
        case .genre(let index): GenreChoice.all[index].name
        }
    }

    private var eyebrow: String {
        switch source {
        case .feed: String(localized: "Подборка")
        case .genre: String(localized: "Жанр")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.xl) {
                header
                let kinds = Self.kinds(for: source)
                if kinds.count > 1 {
                    GSegmented(kinds, selection: $kind) { $0 == .movie ? String(localized: "Фильмы") : String(localized: "Сериалы") }
                        .padding(.horizontal, GSpace.gutter)
                }
                grid
            }
            .padding(.bottom, GSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .debugScrollable()
        .background(GColor.ground)
        .ignoresSafeArea(edges: .top)
        .clearNavigationBar()
        .inlineNavigationTitle()
        .task(id: kind) { await reload() }
    }

    // MARK: - Шапка

    private var header: some View {
        let lead = items.first { $0.backdropPath != nil }
        return ZStack(alignment: .bottomLeading) {
            RemoteImage(url: model.images.url(lead?.backdropPath, .backdropLarge))
                .id(lead?.id)
                .transition(.opacity)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.5), location: 0),
                            .init(color: .clear, location: 0.3),
                            .init(color: GColor.ground.opacity(0.75), location: 0.75),
                            .init(color: GColor.ground, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }
            VStack(alignment: .leading, spacing: GSpace.s) {
                Text(eyebrow).gEyebrowStyle(GColor.textSecondary)
                Text(title)
                    .font(.system(size: GPlatform.isMac ? 46 : 36, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let lead {
                    Text("Во главе — «\(lead.title)»")
                        .font(.gCallout)
                        .foregroundStyle(GColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, GSpace.gutter)
            .padding(.bottom, GSpace.xs)
        }
        .frame(height: GPlatform.isMac ? 340 : 300)
        .clipped()
        .animation(GMotion.gentle, value: lead?.id)
        .visualEffect { content, proxy in
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            return content.scaleEffect(1 + pull / 300, anchor: .bottom)
        }
    }

    // MARK: - Сетка

    @ViewBuilder
    private var grid: some View {
        if let error, items.isEmpty {
            GEmptyState(String(localized: "Каталог не ответил"), symbol: "wifi.exclamationmark", message: error, art: .offline, actionTitle: String(localized: "Повторить")) {
                Task { await reload() }
            }
        } else if items.isEmpty {
            LazyVGrid(columns: PosterGrid.columns, spacing: GSpace.l) {
                ForEach(0..<12, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: GSpace.s) {
                        SkeletonBlock(cornerRadius: GRadius.card).aspectRatio(2 / 3, contentMode: .fit)
                        SkeletonBlock(cornerRadius: 4).frame(height: 10).padding(.trailing, 20)
                    }
                }
            }
            .padding(.horizontal, GSpace.gutter)
        } else {
            LazyVGrid(columns: PosterGrid.columns, spacing: GSpace.xl) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let source = "collection-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: zoom == nil ? nil : source)) {
                        GridPoster(item: item, images: model.images)
                            .modifier(ZoomSource(id: source, namespace: zoom))
                    }
                    .buttonStyle(.pressable)
                    .scrollDepth()
                    .appear(delay: Double(index % 12) * 0.03)
                    .onAppear {
                        if index >= items.count - 8 { Task { await loadMore() } }
                    }
                }
            }
            .padding(.horizontal, GSpace.gutter)
            if loading {
                GSpinner(size: 20)
                    .foregroundStyle(GColor.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }

    // MARK: - Загрузка

    private func reload() async {
        items = []
        page = 1
        exhausted = false
        error = nil
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, !exhausted else { return }
        loading = true
        defer { loading = false }
        do {
            let loaded: [MediaSummary]
            switch source {
            case .feed(let feed):
                loaded = try await model.catalog.feed(feed, page: page)
            case .genre(let index):
                let genre = GenreChoice.all[index]
                guard let id = kind == .movie ? genre.movieID : genre.showID else { return }
                loaded = try await model.catalog.discover(kind: kind, genre: id, page: page)
            }
            guard !Task.isCancelled else { return }
            let known = Set(items.map { "\($0.kind.rawValue)-\($0.id)" })
            let fresh = loaded.filter { $0.posterPath != nil && !known.contains("\($0.kind.rawValue)-\($0.id)") }
            // Десять страниц — около двухсот тайтлов: дальше TMDB отдаёт
            // уже совсем неизвестное.
            if loaded.isEmpty || page >= 10 { exhausted = true }
            page += 1
            withAnimation(GMotion.spring) { items += fresh }
        } catch let failure as TMDBClient.TMDBError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Источник зум-перехода, если пространство для него есть.
struct ZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}
