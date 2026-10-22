import SwiftUI
import GrainMetadata
import GrainLibrary

/// Главная. Блоки разной формы чередуются, чтобы лента не превращалась
/// в стопку одинаковых рядов: афиша, продолжение, жанры, топ-10 с
/// огромными цифрами, широкие кадры, фильм вечера, постеры.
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
        let items: [MediaSummary]
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let error, rows.isEmpty {
                    ContentUnavailableView {
                        Label("Каталог недоступен", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Повторить") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    GeometryReader { proxy in
                    let topInset = proxy.safeAreaInsets.top
                    ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 30) {
                            if featured.isEmpty && rows.isEmpty {
                                HomeSkeleton()
                            } else {
                                let hero = Array(featured.filter { kind.allows($0.kind) }.prefix(6))
                                if !hero.isEmpty {
                                    HeroCarousel(items: hero, images: model.images, zoom: zoom, topInset: topInset)
                                        .id(kind)
                                        .transition(.opacity)
                                }
                                switcher
                                    .padding(.top, hero.isEmpty ? topInset + 56 : -12)
                                    .id("switcher")
                                if filter.isEmpty {
                                    shelves
                                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                                } else {
                                    DiscoverResults(
                                        kind: kind, filter: filter, title: moodName ?? "Подборка", zoom: zoom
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
                        .padding(.bottom, 24)
                        .animation(Motion.spring, value: kind)
                        .animation(Motion.spring, value: filter)
                    }
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top > 470
                    } action: { _, past in
                        withAnimation(Motion.spring) { pinned = past }
                    }
                    .overlay(alignment: .top) {
                        if pinned {
                            switcher
                                .padding(.top, topInset + 4)
                                .padding(.bottom, 10)
                                .background {
                                    Rectangle()
                                        .fill(.ultraThinMaterial)
                                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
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
        .task { if rows.isEmpty { await load() } }
        .sheet(isPresented: $showsFilters) {
            FilterSheet(filter: $filter, kind: $kind) { moodName = nil }
                .presentationDetents([.large])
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
            .padding(.horizontal, 16)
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
        VStack(alignment: .leading, spacing: 30) {
            continueShelf
                .appear(delay: 0.05)
            if kind == .all { ForYouShelf(zoom: zoom) }
            MoodRow(selected: moodName) { mood in
                withAnimation(Motion.spring) {
                    moodName = mood.name
                    filter = mood.filter
                }
            }
            .appear(delay: 0.08)
            watchlistShelf
            GenreRow()
                .appear(delay: 0.1)
            let top = topToday.filter { kind.allows($0.kind) }
            if !top.isEmpty {
                TopTenRow(items: Array(top.prefix(10)), images: model.images, zoom: zoom)
                    .appear(delay: 0.15)
            }
            if rouletteItems.count > 3 {
                RouletteCard(pool: rouletteItems, images: model.images)
                    .id(kind)
            }
            if kind == .all, let similar = model.recommendations.similar {
                shelf(Row(id: "similar", title: "Ещё похоже на «\(similar.seed.title)»", items: similar.items))
            }
            if kind != .movies {
                if let row = rows.first(where: { $0.id == "shows" }) { shelf(row) }
                if !airing.isEmpty {
                    WideShelf(title: "Сейчас выходят", id: "airing", items: airing.filter { $0.backdropPath != nil },
                              images: model.images, zoom: zoom)
                }
                if !topShows.isEmpty, kind == .shows {
                    shelf(Row(id: "topShows", title: "Лучшие сериалы", items: topShows))
                }
            }
            if kind != .shows {
                if !nowPlaying.isEmpty {
                    WideShelf(title: "Сейчас в кино", id: "cinema", items: nowPlaying,
                              images: model.images, zoom: zoom)
                }
                if let spotlight {
                    SpotlightCard(item: spotlight, images: model.images, zoom: zoom)
                }
                ForEach(rows.filter { $0.id != "shows" }) { row in
                    shelf(row)
                }
            }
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
            VStack(alignment: .leading, spacing: 12) {
                ShelfHeader(title: "Продолжить просмотр")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: route(for: item)) {
                                ContinueCard(item: item, images: model.images)
                            }
                            .buttonStyle(.pressable)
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
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    /// «Буду смотреть» — сразу под «Продолжить».
    @ViewBuilder
    private var watchlistShelf: some View {
        let items = model.watchlist.items.filter { kind.allows($0.kind) }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    ShelfHeader(title: "Буду смотреть")
                        .padding(.trailing, -16)
                    Image(systemName: "heart.fill")
                        .font(.subheadline)
                        .foregroundStyle(Palette.accentGradient)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            let source = "watchlist-\(item.kind.rawValue)-\(item.id)"
                            NavigationLink(value: Route.title(item, zoom: source)) {
                                PosterCard(item: item, images: model.images, width: 112)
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
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                }
                .scrollTargetBehavior(.viewAligned)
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
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: row.title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(row.items) { item in
                        let source = "\(row.id)-\(item.kind.rawValue)-\(item.id)"
                        NavigationLink(value: Route.title(item, zoom: source)) {
                            PosterCard(item: item, images: model.images)
                                .matchedTransitionSource(id: source, in: zoom) { $0.clipShape(.rect(cornerRadius: 12)) }
                        }
                        .buttonStyle(.pressable)
                        .shelfTransition()
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollTargetBehavior(.viewAligned)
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
                Row(id: "shows", title: "Популярные сериалы", items: (try? await shows) ?? []),
                Row(id: "movies", title: "Популярные фильмы", items: (try? await movies) ?? []),
                Row(id: "top", title: "Лучшие фильмы всех времён", items: best),
            ].filter { !$0.items.isEmpty }
            let todayItems = (try? await today) ?? []
            let cinemaItems = ((try? await cinema) ?? []).filter { $0.backdropPath != nil }
            withAnimation(Motion.spring) {
                // Про запас: при «Только фильмы» афише тоже нужно шесть кадров.
                featured = hot.filter { $0.backdropPath != nil && !$0.overview.isEmpty }
                topToday = todayItems
                nowPlaying = cinemaItems
                spotlight = Self.filmOfTheDay(from: best)
                rows = loaded
            }
            let showsTop = (try? await bestShows) ?? []
            let airingNow = (try? await onAir) ?? []
            withAnimation(Motion.spring) {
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
            GenreScreen(genre: GenreChoice.all[index], zoom: zoom)
        case .person(let id):
            PersonScreen(personID: id)
        case .settings:
            SettingsScreen()
        }
    }
}

/// Заголовок ленты.
struct ShelfHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .padding(.horizontal, 16)
    }
}

// MARK: - Афиша

/// Большие кадры сверху главной.
///
/// Листаются постранично; соседний кадр на подходе размыт и чуть
/// уменьшен, поэтому смена кадра выглядит как перевод фокуса, а не как
/// лента фотографий. Сами листаются, пока зритель их не трогает. При
/// оттягивании ленты вниз кадр растягивается, а не отрывается от края.
private struct HeroCarousel: View {
    let items: [MediaSummary]
    let images: TMDBImages
    let zoom: Namespace.ID
    /// Высота строки состояния: лента заходит под неё, а логотип — нет.
    let topInset: CGFloat

    @State private var current: Int?
    @State private var isInteracting = false
    /// Когда зритель последний раз листал сам — после этого автолистание
    /// ждёт полный интервал, а не срабатывает посреди чтения.
    @State private var lastTouch = Date()
    @Environment(AppModel.self) private var model
    @AppStorage("heroTrailers") private var heroTrailers = true
    /// Трейлер текущего кадра: ключ YouTube и пошло ли видео на самом деле.
    @State private var trailer: (itemID: Int, key: String)?
    @State private var trailerPlaying = false
    @State private var visible = false

    private struct TrailerSlot: Hashable {
        let current: Int?
        let visible: Bool
    }

    #if os(iOS)
    private let height: CGFloat = 520
    private static let titleSize: CGFloat = 34
    private static let overviewFont = Font.subheadline
    private static let overviewLines = 2
    private static let captionWidth: CGFloat = .infinity
    private static let captionInset: CGFloat = 20
    #else
    private let height: CGFloat = 600
    private static let titleSize: CGFloat = 52
    private static let overviewFont = Font.body
    private static let overviewLines = 3
    private static let captionWidth: CGFloat = 640
    private static let captionInset: CGFloat = 40
    #endif

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(items) { item in
                    let source = "hero-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: source)) {
                        page(item)
                            .matchedTransitionSource(id: source, in: zoom)
                    }
                    // Без проседания при нажатии: оно срабатывало на
                    // каждом свайпе и дёргало кадр.
                    .buttonStyle(.plain)
                    .containerRelativeFrame(.horizontal)
                    .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .onScrollPhaseChange { _, phase in
            isInteracting = phase == .interacting || phase == .decelerating
            if phase == .interacting { lastTouch = Date() }
        }
        .sensoryFeedback(.selection, trigger: current) { _, _ in isInteracting }
        .frame(height: height)
        .overlay(alignment: .bottom) { dots.padding(.bottom, 14) }
        #if os(iOS)
        // На Mac название приложения — в боковой панели.
        .overlay(alignment: .topLeading) { wordmark }
        #endif
        .visualEffect { content, proxy in
            // Оттягивание вниз: кадр растёт вверх от нижнего края.
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            return content.scaleEffect(1 + pull / 520, anchor: .bottom)
        }
        .onAppear { if current == nil { current = items.first?.id } }
        .task { await autoAdvance() }
        .task(id: TrailerSlot(current: current, visible: visible)) { await loadTrailer() }
        // Ушли с главной — трейлер останавливается, вернулись — снова.
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func page(_ item: MediaSummary) -> some View {
        ZStack(alignment: .bottomLeading) {
            CatalogImage(url: images.url(item.backdropPath, .backdropLarge))
                .frame(height: height)
                .overlay {
                    // Беззвучный трейлер поверх кадра. Невидим, пока YouTube
                    // не сообщит, что видео пошло: недоступный YouTube не
                    // должен заменить кадр чёрным прямоугольником.
                    if let trailer, trailer.itemID == item.id {
                        YouTubePlayer(key: trailer.key, muted: true, controls: false) {
                            // YouTube первые секунды держит поверх видео свои
                            // кнопки и заголовок — показываем, когда уберёт.
                            Task {
                                try? await Task.sleep(for: .seconds(2.5))
                                withAnimation(.easeIn(duration: 1.2)) { trailerPlaying = true }
                            }
                        }
                        .frame(width: height * 16 / 9, height: height)
                        // Чуть крупнее кадра: подписи YouTube по краям уходят за обрез.
                        .scaleEffect(1.25)
                        .opacity(trailerPlaying ? 1 : 0)
                        .allowsHitTesting(false)
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.55), location: 0),
                            .init(color: .clear, location: 0.22),
                            .init(color: .clear, location: 0.45),
                            .init(color: Palette.ground.opacity(0.85), location: 0.8),
                            .init(color: Palette.ground, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                    let distance = abs(phase.value)
                    return content
                        .blur(radius: distance * 18)
                        .scaleEffect(1 - distance * 0.08)
                        .opacity(1 - distance * 0.3)
                }

            caption(item)
                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                    // Подпись уходит быстрее кадра — слои разъезжаются.
                    content
                        .offset(x: phase.value * 80)
                        .opacity(1 - abs(phase.value) * 1.6)
                }
        }
        .frame(height: height)
        .clipped()
        .contentShape(.rect)
    }

    private func caption(_ item: MediaSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(item.kind == .movie ? "ФИЛЬМ" : "СЕРИАЛ")
                    .font(.caption2.weight(.heavy))
                    .tracking(1.2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Palette.accentGradient, in: .capsule)
                    .foregroundStyle(Palette.onAccent)
                if item.voteAverage > 0 {
                    Label(String(format: "%.1f", item.voteAverage), systemImage: "star.fill")
                        .font(.caption.weight(.bold).monospacedDigit())
                }
                if let year = item.year {
                    Text(String(year)).font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(.white.opacity(0.9))

            Text(item.title)
                .font(.system(size: Self.titleSize, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 3)
            Text(item.overview)
                .font(Self.overviewFont)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(Self.overviewLines)
        }
        // На широком окне подпись не тянется во всю ширину кадра.
        .frame(maxWidth: Self.captionWidth, alignment: .leading)
        .padding(.horizontal, Self.captionInset)
        .padding(.bottom, 44)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                Capsule()
                    .fill(item.id == current ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(.white.opacity(0.35)))
                    .frame(width: item.id == current ? 20 : 6, height: 6)
            }
        }
        .animation(Motion.spring, value: current)
    }

    private var wordmark: some View {
        Text("Grain")
            .font(.system(size: 26, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 8)
            .padding(.leading, 20)
            .padding(.top, topInset + 4)
            .allowsHitTesting(false)
    }

    /// Следующий кадр раз в семь секунд, если зритель не листает сам.
    private func autoAdvance() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            // Пока идёт трейлер, кадр держится дольше: его стоит досмотреть.
            let dwell: TimeInterval = trailerPlaying ? 32 : 7
            guard !isInteracting, items.count > 1,
                  Date().timeIntervalSince(lastTouch) > dwell,
                  let index = items.firstIndex(where: { $0.id == current }) else { continue }
            lastTouch = Date()
            withAnimation(.smooth(duration: 0.8)) {
                current = items[(index + 1) % items.count].id
            }
        }
    }

    /// Трейлер подгружается, только если зритель задержался на кадре:
    /// листание не должно запускать по видео на каждую страницу.
    private func loadTrailer() async {
        trailerPlaying = false
        trailer = nil
        guard heroTrailers, visible, let id = current, let item = items.first(where: { $0.id == id }) else { return }
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled,
              let key = try? await model.catalog.trailers(for: item).first?.key,
              !Task.isCancelled else { return }
        trailer = (id, key)
    }
}

// MARK: - Заглушка

/// Скелет главной на время первой загрузки — вместо одинокого спиннера.
private struct HomeSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            SkeletonBlock(cornerRadius: 0)
                .frame(height: 520)
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBlock(cornerRadius: 6)
                        .frame(width: 180, height: 20)
                        .padding(.horizontal, 16)
                    // В overlay, чтобы лишние заглушки за краем не
                    // расширяли экран.
                    Color.clear
                        .frame(height: 186)
                        .overlay(alignment: .leading) {
                            HStack(spacing: 14) {
                                ForEach(0..<4, id: \.self) { _ in
                                    SkeletonBlock(cornerRadius: 12)
                                        .frame(width: 124, height: 186)
                                }
                            }
                            .padding(.horizontal, 16)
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
