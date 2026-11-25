import SwiftUI
import GrainMetadata
import GrainLibrary

/// Главная.
///
/// Сверху — витрина трендов во всю ширину, под ней — «Продолжить» и
/// «Для вас», ниже — категории: подборки под настроение, жанры, топ-10,
/// широкие кадры и ленты постеров. Блоки разной формы чередуются, чтобы
/// лента не превращалась в стопку одинаковых рядов. У каждой ленты из
/// каталога есть «Все» — подборка целиком.
struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @State private var featured: [MediaSummary] = []
    @State private var topToday: [MediaSummary] = []
    @State private var nowPlaying: [MediaSummary] = []
    @State private var spotlight: MediaSummary?
    @State private var rows: [Row] = []
    @State private var topShows: [MediaSummary] = []
    @State private var airing: [MediaSummary] = []
    /// Фильмы, сериалы или всё — переключатель под афишей.
    @AppStorage("homeKind") private var kind: HomeKind = .all
    /// Условия подборки. Пустые — главная показывает ленты.
    @State private var filter = DiscoverFilter()
    /// Подборка открыта плиткой настроения — её название в заголовке.
    @State private var moodName: String?
    @State private var showsFilters = false
    /// Лента проскроллена ниже афиши — переключатель прилипает сверху.
    @State private var pinned = false
    @State private var error: String?
    @State private var path: [Route] = []
    @Namespace private var zoom

    struct Row: Identifiable {
        let id: String
        let title: String
        var subtitle: String? = nil
        let items: [MediaSummary]
        /// Лента каталога, которую можно открыть целиком.
        var feed: CatalogFeed? = nil
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let error, rows.isEmpty {
                    GEmptyState(String(localized: "Каталог недоступен"), symbol: "wifi.exclamationmark", message: error, art: .offline,
                                actionTitle: String(localized: "Повторить")) { Task { await load() } }
                        .frame(maxHeight: .infinity)
                } else {
                    GeometryReader { proxy in
                    // На Mac окно без заголовка отдаёт нулевой отступ, а
                    // сверху слева — кнопки окна: прилипшие фильтры уезжали
                    // под них. Отступ не меньше высоты заголовка.
                    let topInset = max(proxy.safeAreaInsets.top, GPlatform.isMac ? 40 : 0)
                    ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: GSpace.section) {
                            if featured.isEmpty && rows.isEmpty {
                                HomeSkeleton()
                            } else {
                                let hero = Array(featured.filter { kind.allows($0.kind) }.prefix(6))
                                if !hero.isEmpty {
                                    HomeShowcase(items: hero, images: model.images, zoom: zoom, topInset: topInset)
                                        .id(kind)
                                        .transition(.opacity)
                                }
                                switcher
                                    .padding(.top, hero.isEmpty ? topInset + 56 : (GPlatform.isMac ? -GSpace.xxxl - GSpace.s : -GSpace.l))
                                    .id("switcher")
                                if filter.isEmpty {
                                    shelves
                                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                                } else {
                                    DiscoverResults(
                                        kind: kind, filter: filter, title: moodName ?? String(localized: "Подборка"), zoom: zoom
                                    ) {
                                        withAnimation(Motion.spring) {
                                            filter = DiscoverFilter()
                                            moodName = nil
                                        }
                                    }
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                                }
                            }
                        }
                        .padding(.bottom, GSpace.xxxl)
                        .animation(Motion.spring, value: kind)
                        .animation(Motion.spring, value: filter)
                    }
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top > (GPlatform.isMac ? 600 : 540)
                    } action: { _, past in
                        withAnimation(Motion.spring) { pinned = past }
                    }
                    .overlay(alignment: .top) {
                        if pinned {
                            switcher
                                .padding(.top, topInset + 4)
                                .padding(.bottom, 22)
                                .background {
                                    // Плотная подложка: заголовки ленты под панелью не
                                    // просвечивают, а книзу она мягко растворяется.
                                    Rectangle()
                                        .fill(.ultraThinMaterial)
                                        .overlay { Rectangle().fill(GColor.ground.opacity(0.72)) }
                                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                                             startPoint: .top, endPoint: .bottom))
                                        .ignoresSafeArea()
                                }
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .onChange(of: filter) { _, new in
                        guard !new.isEmpty else { return }
                        Task {
                            // Подборка вставляется в этом же обновлении — якорь
                            // появится кадром позже.
                            try? await Task.sleep(for: .milliseconds(60))
                            // Заголовок подборки встаёт ниже прилипшей панели,
                            // а не под неё.
                            withAnimation(Motion.spring) {
                                reader.scrollTo("resultsHeader", anchor: UnitPoint(x: 0.5, y: 0.18))
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .debugScrollable()
                    .ignoresSafeArea(edges: .top)
                    .refreshable { await load() }
                    }
                    }
                }
            }
            .background(Palette.ground)
            .hiddenNavigationBar()
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route, zoom: zoom)
            }
        }
        .popsOnSwipeBack {
                guard !path.isEmpty else { return }
                withAnimation(Motion.spring) { _ = path.removeLast() }
            }
        .task { if rows.isEmpty { await load() } }
        .growingPanel(isPresented: $showsFilters, source: "filters", width: 620, height: 720) {
            FilterSheet(filter: $filter, kind: $kind) { moodName = nil }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .closableSheet(width: 620, height: 720)
        }
        // Переход из уведомления или виджета.
        .onChange(of: model.pendingRoute, initial: true) { _, route in
            guard let route else { return }
            path.append(route)
            model.pendingRoute = nil
        }
        // Рекомендации пересчитываются, когда меняется то, что зритель
        // смотрит или откладывает.
        .task(id: tasteSignature) { await model.recommendations.refresh(model: model) }
    }

    private var switcher: some View {
        KindSwitcher(kind: $kind, activeFilters: activeFilterCount) { showsFilters = true }
            .panelSource("filters")
            .padding(.horizontal, GSpace.gutter)
    }

    private func showAll(_ feed: CatalogFeed) -> () -> Void {
        { path.append(.feed(feed)) }
    }

    private var activeFilterCount: Int {
        var count = filter.genres.isEmpty ? 0 : 1
        if filter.years != nil { count += 1 }
        if filter.minRating != nil { count += 1 }
        if filter.country != nil { count += 1 }
        if filter.sort != .popular { count += 1 }
        return count
    }

    /// Ленты главной, отфильтрованные по «Фильмы / Сериалы».
    @ViewBuilder
    private var shelves: some View {
        VStack(alignment: .leading, spacing: GSpace.section) {
            continueShelf
            if kind == .all { ForYouShelf(zoom: zoom) }
            watchlistShelf
            MoodRow(selected: moodName) { mood in
                withAnimation(Motion.spring) {
                    moodName = mood.name
                    filter = mood.filter
                }
            }
            .appear(delay: 0.08)
            let top = topToday.filter { kind.allows($0.kind) }
            if !top.isEmpty {
                TopTenRow(items: Array(top.prefix(10)), images: model.images, zoom: zoom,
                          onShowAll: kind == .all ? showAll(.trendingDay) : nil)
                    .appear(delay: 0.12)
            }
            GenreRow(kind: kind)
                .appear(delay: 0.14)
            if kind != .movies {
                if let row = rows.first(where: { $0.id == "shows" }) { shelf(row) }
                if !airing.isEmpty {
                    WideShelf(title: String(localized: "Сейчас выходят"), id: "airing",
                              items: airing.filter { $0.backdropPath != nil },
                              images: model.images, zoom: zoom, onShowAll: showAll(.airing))
                }
            }
            if kind != .shows, let spotlight {
                SpotlightCard(item: spotlight, images: model.images, zoom: zoom)
            }
            if kind != .shows {
                if let row = rows.first(where: { $0.id == "movies" }) { shelf(row) }
                if !nowPlaying.isEmpty {
                    WideShelf(title: String(localized: "Сейчас в кино"), id: "cinema",
                              items: nowPlaying, images: model.images, zoom: zoom, onShowAll: showAll(.nowPlaying))
                }
            }
            if rouletteItems.count > 3 {
                RouletteCard(pool: rouletteItems, images: model.images)
                    .id(kind)
            }
            if kind == .all, let similar = model.recommendations.similar {
                shelf(Row(id: "similar", title: String(localized: "Похоже на «\(similar.seed.title)»"),
                          items: similar.items))
            }
            if kind != .movies, !topShows.isEmpty {
                shelf(Row(id: "topShows", title: String(localized: "Лучшие сериалы"),
                          items: topShows, feed: .topShows))
            }
            if kind != .shows, let row = rows.first(where: { $0.id == "top" }) { shelf(row) }
        }
    }

    /// Барабан «Что посмотреть?»: рекомендации и лучшее, только с оценкой
    /// повыше. Порядок перемешан раз в день, а не при каждом кадре.
    private var rouletteItems: [MediaSummary] {
        var seen = Set<String>()
        let candidates = model.recommendations.forYou.map(\.item)
            + rows.flatMap(\.items) + topShows + topToday
        let pool = candidates.filter {
            kind.allows($0.kind) && $0.posterPath != nil && $0.voteAverage >= 6.8
                && seen.insert("\($0.kind.rawValue)-\($0.id)").inserted
        }
        var generator = SeededGenerator(seed: UInt64(Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 1))
        return Array(pool.shuffled(using: &generator).prefix(40))
    }

    /// «Продолжить просмотр» — первой строкой, над всеми лентами.
    @ViewBuilder
    private var continueShelf: some View {
        let items = model.history.continueWatching().filter { entry in
            entry.progress.item.map { kind.allows($0.kind) } ?? (kind != .movies)
        }
        if !items.isEmpty {
            GShelf(String(localized: "Продолжить просмотр")) {
                ForEach(items) { item in
                    NavigationLink(value: route(for: item)) {
                        ContinueCard(item: item, images: model.images)
                    }
                    .buttonStyle(.pressable)
                    // Кадр — продолжить, значок в углу — карточка фильма.
                    .overlay(alignment: .topTrailing) {
                        if let catalog = item.progress.item {
                            NavigationLink(value: Route.title(catalog)) { CardInfoBadge() }
                                .buttonStyle(.pressable(scale: 0.88))
                                .accessibilityLabel("Открыть «\(catalog.title)»")
                        }
                    }
                    .shelfTransition()
                    .contextMenu {
                        Button("Убрать из списка", systemImage: "eye.slash") {
                            withAnimation(Motion.spring) {
                                model.forget(titleKey: item.progress.titleKey)
                            }
                        }
                    }
                }
            }
            .appear(delay: 0.05)
        }
    }

    /// «Буду смотреть» — сразу под «Продолжить».
    @ViewBuilder
    private var watchlistShelf: some View {
        let items = model.watchlist.items.filter { kind.allows($0.kind) }
        if !items.isEmpty {
            GShelf(String(localized: "Буду смотреть")) {
                ForEach(items) { item in
                    let source = "watchlist-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: source)) {
                        PosterCard(item: item, images: model.images, width: GSize.posterSmall)
                            .matchedTransitionSource(id: source, in: zoom)
                    }
                    .buttonStyle(.pressable)
                    .shelfTransition()
                    .contextMenu {
                        Button("Убрать из списка", systemImage: "heart.slash") {
                            withAnimation(Motion.spring) { _ = model.toggleWatchlist(item) }
                        }
                    }
                }
            }
            .transition(.opacity.combined(with: .move(edge: .leading)))
        }
    }

    private var tasteSignature: String {
        (model.history.recentTitles.prefix(5).map(\.titleKey) + model.watchlist.entries.prefix(5).map(\.id))
            .joined(separator: ",")
    }

    /// Недосмотренное продолжается на той же раздаче. Следующая серия
    /// открывается через карточку: её ещё надо найти, возможно в другой
    /// раздаче, но с тем же переводом.
    private func route(for item: ContinueItem) -> Route {
        switch item {
        case .resume(let progress):
            return .preparation(WatchSession(
                item: progress.item,
                candidate: progress.candidate,
                target: progress.season.flatMap { s in progress.episode.map { EpisodeTarget(season: s, episode: $0) } },
                voice: progress.voice
            ))
        case .next(let progress, let season, let episode):
            let target = EpisodeTarget(season: season, episode: episode)
            if let catalog = progress.item {
                return .title(catalog, autoplay: target)
            }
            // Магнит без карточки: следующая серия ищется в той же раздаче.
            return .preparation(WatchSession(
                item: nil, candidate: progress.candidate, target: target, voice: progress.voice
            ))
        }
    }

    private func shelf(_ row: Row) -> some View {
        GShelf(row.title, subtitle: row.subtitle, action: row.feed.map(showAll)) {
            ForEach(row.items) { item in
                let source = "\(row.id)-\(item.kind.rawValue)-\(item.id)"
                NavigationLink(value: Route.title(item, zoom: source)) {
                    PosterCard(item: item, images: model.images)
                        .matchedTransitionSource(id: source, in: zoom) { $0.clipShape(.rect(cornerRadius: GRadius.card)) }
                }
                .buttonStyle(.pressable)
                .shelfTransition()
            }
        }
    }

    /// Афиша обязательна, остальные блоки — по возможности: упавшая
    /// лента не должна прятать всю главную.
    private func load() async {
        let catalog = model.catalog
        async let trending = catalog.trending()
        async let today = catalog.trendingToday()
        async let cinema = catalog.nowPlayingMovies()
        async let movies = catalog.popularMovies()
        async let shows = catalog.popularShows()
        async let top = catalog.topRatedMovies()
        async let bestShows = catalog.topRatedShows()
        async let onAir = catalog.airingShows()

        do {
            let hot = try await trending
            let best = (try? await top) ?? []
            let loaded = [
                Row(id: "shows", title: String(localized: "Популярные сериалы"),
                    items: (try? await shows) ?? [], feed: .popularShows),
                Row(id: "movies", title: String(localized: "Популярные фильмы"),
                    items: (try? await movies) ?? [], feed: .popularMovies),
                Row(id: "top", title: String(localized: "Лучшие фильмы всех времён"),
                    items: best, feed: .topMovies),
            ].filter { !$0.items.isEmpty }
            let todayItems = (try? await today) ?? []
            let cinemaItems = ((try? await cinema) ?? []).filter { $0.backdropPath != nil }
            // Первая загрузка — без анимации: скелет просто сменяется
            // лентой, и блоки не съезжают на свои места у всех на глазах.
            let animation: Animation? = rows.isEmpty ? nil : Motion.spring
            withAnimation(animation) {
                // Про запас: при «Только фильмы» афише тоже нужно шесть кадров.
                featured = hot.filter { $0.backdropPath != nil && !$0.overview.isEmpty }
                topToday = todayItems
                nowPlaying = cinemaItems
                spotlight = Self.filmOfTheDay(from: best)
                rows = loaded
            }
            let showsTop = (try? await bestShows) ?? []
            let airingNow = (try? await onAir) ?? []
            // Догружаются внизу ленты — без анимации тоже: блоки под
            // экраном не должны сдвигать то, что выше.
            withAnimation(nil) {
                topShows = showsTop
                airing = airingNow
            }
            error = nil
        } catch let failure as TMDBClient.TMDBError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Фильм вечера меняется раз в день, а не при каждом открытии:
    /// иначе рекомендация выглядит случайной.
    private static func filmOfTheDay(from items: [MediaSummary]) -> MediaSummary? {
        let candidates = items.filter { $0.backdropPath != nil && !$0.overview.isEmpty }
        guard !candidates.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return candidates[day % candidates.count]
    }
}

/// Общий разбор маршрутов для всех стеков навигации.
struct RouteView: View {
    let route: Route
    /// Пространство постеров, из которых карточка вырастает при переходе.
    var zoom: Namespace.ID? = nil

    var body: some View {
        content.riseIn()
    }

    @ViewBuilder
    private var content: some View {
        switch route {
        case .title(let item, let autoplay, let source):
            if let source, let zoom {
                TitleScreen(item: item, autoplay: autoplay)
                    .zoomTransition(from: source, in: zoom)
            } else {
                TitleScreen(item: item, autoplay: autoplay)
            }
        case .preparation(let session):
            PreparationScreen(session: session)
        case .genre(let index):
            CollectionScreen(source: .genre(index), zoom: zoom)
        case .feed(let feed):
            CollectionScreen(source: .feed(feed), zoom: zoom)
        case .person(let id):
            PersonScreen(personID: id)
        case .settings:
            SettingsScreen()
        }
    }
}

// MARK: - Заглушка

/// Скелет главной на время первой загрузки — вместо одинокого спиннера.
private struct HomeSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.section) {
            ZStack(alignment: .bottomLeading) {
                SkeletonBlock(cornerRadius: 0)
                VStack(alignment: .leading, spacing: GSpace.m) {
                    SkeletonBlock(cornerRadius: 4).frame(width: 120, height: 10)
                    SkeletonBlock(cornerRadius: 8).frame(width: 260, height: 44)
                    SkeletonBlock(cornerRadius: 4).frame(width: 220, height: 12)
                    HStack(spacing: GSpace.s) {
                        SkeletonBlock(cornerRadius: 22).frame(width: 140, height: 44)
                        SkeletonBlock(cornerRadius: 22).frame(width: 44, height: 44)
                    }
                }
                .padding(GSpace.gutter + 4)
                .padding(.bottom, GSpace.l)
            }
            .frame(height: GPlatform.isMac ? 640 : 580)
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: GSpace.m) {
                    SkeletonBlock(cornerRadius: 6)
                        .frame(width: 180, height: 18)
                        .padding(.horizontal, GSpace.gutter)
                    // В overlay, чтобы лишние заглушки за краем не
                    // расширяли экран.
                    Color.clear
                        .frame(height: GSize.poster * 1.5 + 36)
                        .overlay(alignment: .topLeading) {
                            HStack(alignment: .top, spacing: GSpace.l) {
                                ForEach(0..<8, id: \.self) { _ in
                                    VStack(alignment: .leading, spacing: GSpace.s) {
                                        SkeletonBlock(cornerRadius: GRadius.card)
                                            .frame(width: GSize.poster, height: GSize.poster * 1.5)
                                        SkeletonBlock(cornerRadius: 4).frame(width: GSize.poster * 0.7, height: 9)
                                        SkeletonBlock(cornerRadius: 4).frame(width: GSize.poster * 0.45, height: 8)
                                    }
                                }
                            }
                            .padding(.horizontal, GSpace.gutter)
                        }
                        .clipped()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

/// Детерминированный генератор: барабан перемешан одинаково весь день.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
