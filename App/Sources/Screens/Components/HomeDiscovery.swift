import SwiftUI
import GrainMetadata

// MARK: - Что показывать

/// Фильмы, сериалы или всё сразу — переключатель под афишей.
enum HomeKind: String, CaseIterable, Identifiable {
    case all, movies, shows

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "Всё")
        case .movies: String(localized: "Фильмы")
        case .shows: String(localized: "Сериалы")
        }
    }

    var kinds: [MediaKind] {
        switch self {
        case .all: [.movie, .tv]
        case .movies: [.movie]
        case .shows: [.tv]
        }
    }

    func allows(_ kind: MediaKind) -> Bool { kinds.contains(kind) }
}

/// Готовая подборка одним нажатием: «Уютный вечер», «Адреналин».
struct Mood: Identifiable, Hashable {
    let name: String
    let symbol: String
    let colors: [Color]
    let filter: DiscoverFilter

    var id: String { name }

    static let all: [Mood] = [
        Mood(name: String(localized: "Уютный вечер"), symbol: "sofa.fill",
             colors: [Color(hex: 0xF97316), Color(hex: 0xEC4899), Color(hex: 0x7C3AED)],
             filter: DiscoverFilter(genres: [.init(movie: 35, show: 35), .init(movie: 10749, show: nil), .init(movie: 10751, show: 10751)], minRating: 6.5)),
        Mood(name: String(localized: "Адреналин"), symbol: "bolt.fill",
             colors: [Color(hex: 0xEF4444), Color(hex: 0xF59E0B), Color(hex: 0x1C1917)],
             filter: DiscoverFilter(genres: [.init(movie: 28, show: 10759), .init(movie: 53, show: nil)], minRating: 6.5)),
        Mood(name: String(localized: "Мозговынос"), symbol: "brain.head.profile",
             colors: [Color(hex: 0x6366F1), Color(hex: 0x06B6D4), Color(hex: 0x1E1B4B)],
             filter: DiscoverFilter(genres: [.init(movie: 878, show: 10765), .init(movie: 9648, show: 9648)], minRating: 7)),
        Mood(name: String(localized: "Шедевры"), symbol: "crown.fill",
             colors: [Color(hex: 0xFACC15), Color(hex: 0xB45309), Color(hex: 0x292524)],
             filter: DiscoverFilter(minRating: 8, sort: .rating, minVotes: 3000)),
        Mood(name: String(localized: "Страшно"), symbol: "moon.haze.fill",
             colors: [Color(hex: 0x334155), Color(hex: 0x16A34A), Color(hex: 0x020617)],
             filter: DiscoverFilter(genres: [.init(movie: 27, show: nil)], minRating: 6)),
        Mood(name: String(localized: "Корейская волна"), symbol: "sparkle",
             colors: [Color(hex: 0xF472B6), Color(hex: 0x2DD4BF), Color(hex: 0x312E81)],
             filter: DiscoverFilter(minRating: 7, country: "KR")),
        Mood(name: String(localized: "Аниме"), symbol: "wand.and.stars",
             colors: [Color(hex: 0xD946EF), Color(hex: 0x3B82F6), Color(hex: 0x0F172A)],
             filter: DiscoverFilter(genres: [.init(movie: 16, show: 16)], minRating: 7.5, country: "JP")),
        Mood(name: String(localized: "Наше кино"), symbol: "film.stack.fill",
             colors: [Color(hex: 0x2563EB), Color(hex: 0xDC2626), Color(hex: 0x172554)],
             filter: DiscoverFilter(minRating: 6.5, country: "RU")),
        Mood(name: String(localized: "Ностальгия 90-х"), symbol: "tv.fill",
             colors: [Color(hex: 0x14B8A6), Color(hex: 0xA855F7), Color(hex: 0x1E293B)],
             filter: DiscoverFilter(years: 1990...1999, minRating: 7)),
    ]
}

// MARK: - Переключатель

/// «Всё · Фильмы · Сериалы» и кнопка фильтров.
struct KindSwitcher: View {
    @Binding var kind: HomeKind
    let activeFilters: Int
    let onFilters: () -> Void

    var body: some View {
        HStack(spacing: GSpace.s) {
            GSegmented(HomeKind.allCases, selection: $kind) { $0.title }
            Spacer(minLength: 0)
            // Не помещается с подписью (телефон) — остаётся значок с числом.
            ViewThatFits(in: .horizontal) {
                GChip(String(localized: "Фильтры"), symbol: "slider.horizontal.3", isSelected: activeFilters > 0,
                      count: activeFilters > 0 ? activeFilters : nil, action: onFilters)
                GIconButton("slider.horizontal.3", variant: activeFilters > 0 ? .primary : .secondary,
                            help: String(localized: "Фильтры"), action: onFilters)
                    .overlay(alignment: .topTrailing) {
                        if activeFilters > 0 {
                            Text("\(activeFilters)")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(GColor.onPrimary)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(GColor.primaryFill, in: .circle)
                                .offset(x: 4, y: -4)
                        }
                    }
            }
            .accessibilityLabel("Фильтры")
        }
        .animation(GMotion.spring, value: activeFilters)
    }
}

// MARK: - Настроения

/// Готовые подборки — плитки на кадрах из них самих.
struct MoodRow: View {
    let selected: String?
    let onSelect: (Mood) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        GShelf(String(localized: "Под настроение"), spacing: GSpace.m) {
            ForEach(Mood.all) { mood in
                Button { onSelect(mood) } label: {
                    CategoryTile(title: mood.name, symbol: mood.symbol, tint: mood.colors[0],
                                 artKey: "mood-\(mood.name)", isSelected: selected == mood.name) {
                        try await model.catalog.discover(.movie, filter: mood.filter)
                    }
                }
                .buttonStyle(.pressable(scale: 0.96))
                .shelfTransition()
            }
        }
    }
}

// MARK: - Рулетка

/// «Что посмотреть?»: постеры крутятся, как барабан, замедляются и
/// останавливаются на одном. Выбор — из хорошего: рекомендаций и топов.
struct RouletteCard: View {
    let pool: [MediaSummary]
    let images: TMDBImages
    @State private var index = 0
    @State private var spinning = false
    @State private var landed: MediaSummary?
    @State private var spins = 0

    private var current: MediaSummary? { pool.isEmpty ? nil : pool[index % pool.count] }

    var body: some View {
        if let current {
            HStack(spacing: 16) {
                poster(current)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Что посмотреть?")
                        .gEyebrowStyle(.white.opacity(0.7))
                    Group {
                        if let landed {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(landed.title)
                                    .font(.system(size: 22, weight: .bold))
                                    .tracking(-0.4)
                                    .lineLimit(2)
                                Text(meta(landed))
                                    .font(.footnote)
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else {
                            Text(spinning ? "Крутим барабан…" : "Не можете выбрать — доверьтесь барабану.")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .contentTransition(.opacity)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: GSpace.s) {
                        if let landed {
                            NavigationLink(value: Route.title(landed)) {
                                GButtonLabel(title: String(localized: "Открыть"), symbol: "play.fill", size: .medium)
                            }
                            .buttonStyle(GButtonStyle(variant: .primary, size: .medium))
                            .transition(.scale.combined(with: .opacity))
                        }
                        Button { Task { await spin() } } label: {
                            GButtonLabel(title: landed == nil ? String(localized: "Крутить") : String(localized: "Ещё"), symbol: "dice.fill", size: .medium)
                                .symbolEffect(.rotate, value: spins)
                        }
                        .buttonStyle(GButtonStyle(variant: landed == nil ? .primary : .glass, size: .medium))
                        .disabled(spinning)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(GSpace.l + 2)
            .frame(height: 220)
            .frame(maxWidth: GPlatform.isMac ? 720 : .infinity, alignment: .leading)
            .background { backdrop(current) }
            .clipShape(.rect(cornerRadius: GRadius.xl, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GRadius.xl, style: .continuous)
                    .strokeBorder(.white.opacity(landed != nil ? 0.22 : 0.08))
            }
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, GSpace.gutter)
            .sensoryFeedback(.selection, trigger: index) { _, _ in spinning }
            // Постеры барабана — заранее, иначе при вращении мелькают пустые.
            .task(id: pool.first?.id) {
                await CatalogImage.prefetch(pool.prefix(24).compactMap { images.url($0.posterPath, .poster) })
            }
            .sensoryFeedback(.success, trigger: landed)
            .animation(Motion.spring, value: landed)
        }
    }

    private func poster(_ item: MediaSummary) -> some View {
        ZStack {
            CatalogImage(url: images.url(item.posterPath, .poster))
                .frame(width: 122, height: 182)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .id(index)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
        }
        .frame(width: 122, height: 182)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .scaleEffect(landed != nil ? 1.04 : 1)
        .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
    }

    private func backdrop(_ item: MediaSummary) -> some View {
        ZStack {
            Color(hex: 0x0B0B0C)
            CatalogImage(url: images.url(item.backdropPath ?? item.posterPath, .backdrop))
                .blur(radius: 30)
                .opacity(0.55)
                .animation(.easeInOut(duration: 0.4), value: item.id)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
    }

    private func meta(_ item: MediaSummary) -> String {
        var parts = [item.kind == .movie ? String(localized: "Фильм") : String(localized: "Сериал")]
        if let year = item.year { parts.append(String(year)) }
        if item.voteAverage > 0 { parts.append("★ " + String(format: "%.1f", item.voteAverage)) }
        return parts.joined(separator: " · ")
    }

    /// Барабан: быстро, потом всё медленнее — и остановка.
    private func spin() async {
        guard pool.count > 1, !spinning else { return }
        spins += 1
        withAnimation(Motion.spring) {
            landed = nil
            spinning = true
        }
        let steps = 16 + Int.random(in: 0...8)
        for step in 0..<steps {
            let progress = Double(step) / Double(steps)
            let delay = 0.05 + pow(progress, 3) * 0.35
            withAnimation(.snappy(duration: max(0.12, delay))) { index += 1 }
            try? await Task.sleep(for: .seconds(delay))
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) {
            spinning = false
            landed = current
        }
    }
}


// MARK: - Лист фильтров

struct FilterSheet: View {
    @Binding var filter: DiscoverFilter
    @Binding var kind: HomeKind
    let onApply: () -> Void
    private var dismiss = DismissSurface()
    @State private var draft = DiscoverFilter()
    @State private var draftKind = HomeKind.all

    struct Era: Identifiable {
        let title: String
        let years: ClosedRange<Int>
        var id: String { title }
    }

    static let eras: [Era] = {
        let now = Calendar.current.component(.year, from: Date())
        return [
            Era(title: String(localized: "Новинки"), years: (now - 1)...now),
            Era(title: String(localized: "2020-е"), years: 2020...2029),
            Era(title: String(localized: "2010-е"), years: 2010...2019),
            Era(title: String(localized: "2000-е"), years: 2000...2009),
            Era(title: String(localized: "90-е"), years: 1990...1999),
            Era(title: String(localized: "Классика"), years: 1920...1989),
        ]
    }()

    static let countries: [(code: String, name: String)] = [
        ("RU", String(localized: "Россия")), ("US", String(localized: "США")), ("GB", String(localized: "Британия")), ("KR", String(localized: "Корея")), ("JP", String(localized: "Япония")),
        ("FR", String(localized: "Франция")), ("ES", String(localized: "Испания")), ("TR", String(localized: "Турция")), ("IN", String(localized: "Индия")), ("DE", String(localized: "Германия")),
    ]

    static let ratings: [Double] = [6, 7, 8]

    /// Сколько условий выбрано — в шапке и на кнопке.
    private var activeCount: Int {
        var count = draft.genres.count
        if draft.years != nil { count += 1 }
        if draft.minRating != nil { count += 1 }
        if draft.country != nil { count += 1 }
        if draft.sort != .popular { count += 1 }
        if draftKind != .all { count += 1 }
        return count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GSpace.xl + 2) {
                GSheetHeader(String(localized: "Фильтры"), subtitle: activeCount == 0 ? String(localized: "Ничего не выбрано") : String(localized: "Выбрано условий: \(activeCount)")) {
                    dismiss()
                }
                .contentTransition(.numericText())
                section("Что") {
                    GSegmented(HomeKind.allCases, selection: $draftKind) { $0.title }
                }
                section("Жанры") {
                    chips(GenreChoice.all, title: \.name, symbol: \.symbol, isOn: isGenreOn) { toggleGenre($0) }
                }
                section("Годы") {
                    chips(Self.eras, title: \.title, isOn: { draft.years == $0.years }) { era in
                        draft.years = draft.years == era.years ? nil : era.years
                    }
                }
                section("Рейтинг") {
                    chips(Self.ratings, title: { String(localized: "от \(Int($0))") }, symbol: { _ in "star.fill" }, isOn: { draft.minRating == $0 }) { value in
                        draft.minRating = draft.minRating == value ? nil : value
                    }
                }
                section("Страна") {
                    chips(Self.countries.map(\.code), title: { code in Self.countries.first { $0.code == code }?.name ?? code },
                          isOn: { draft.country == $0 }) { code in
                        draft.country = draft.country == code ? nil : code
                    }
                }
                section("Сначала") {
                    chips(DiscoverFilter.Sort.allCases, title: Self.sortTitle, isOn: { draft.sort == $0 }) { draft.sort = $0 }
                }
            }
            .padding(GSpace.l + 4)
            .padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .background(GColor.elevated)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: GSpace.m) {
                GButton(String(localized: "Сбросить"), variant: .ghost, size: .large) {
                    withAnimation(Motion.spring) {
                        draft = DiscoverFilter()
                        draftKind = .all
                    }
                }
                .disabled(activeCount == 0)
                GButton(activeCount == 0 ? String(localized: "Показать всё") : String(localized: "Показать"), symbol: "sparkles", variant: .primary,
                        size: .large, fullWidth: true) {
                    filter = draft
                    kind = draftKind
                    onApply()
                    dismiss()
                }
            }
            .padding(.horizontal, GSpace.l + 4)
            .padding(.top, GSpace.m)
            .padding(.bottom, GSpace.s)
            .background {
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(alignment: .top) { Rectangle().fill(GColor.hairline).frame(height: 1) }
                    .ignoresSafeArea()
            }
        }
        .onAppear {
            draft = filter
            draftKind = kind
        }
        .animation(GMotion.spring, value: activeCount)
        .sensoryFeedback(.selection, trigger: draft)
    }

    static func sortTitle(_ sort: DiscoverFilter.Sort) -> String {
        switch sort {
        case .popular: String(localized: "Популярные")
        case .rating: String(localized: "С высоким рейтингом")
        case .newest: String(localized: "Новые")
        }
    }

    private func isGenreOn(_ genre: GenreChoice) -> Bool {
        draft.genres.contains(.init(movie: genre.movieID, show: genre.showID))
    }

    private func toggleGenre(_ genre: GenreChoice) {
        let value = DiscoverFilter.Genre(movie: genre.movieID, show: genre.showID)
        if let index = draft.genres.firstIndex(of: value) {
            draft.genres.remove(at: index)
        } else {
            draft.genres.append(value)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            Text(title).gEyebrowStyle()
            content()
        }
    }

    private func chips<Item>(
        _ items: [Item], title: @escaping (Item) -> String, symbol: ((Item) -> String)? = nil,
        isOn: @escaping (Item) -> Bool, toggle: @escaping (Item) -> Void
    ) -> some View {
        FlowLayout(spacing: GSpace.s) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                GChip(title(item), symbol: symbol?(item), isSelected: isOn(item)) {
                    withAnimation(Motion.snappy) { toggle(item) }
                }
            }
        }
    }
}

// MARK: - Подборка

/// Сетка по фильтрам вместо лент. Догружается страницами при прокрутке.
struct DiscoverResults: View {
    let kind: HomeKind
    let filter: DiscoverFilter
    let title: String
    let zoom: Namespace.ID
    let onReset: () -> Void

    @Environment(AppModel.self) private var model
    @State private var items: [MediaSummary] = []
    @State private var page = 1
    @State private var loading = false
    @State private var exhausted = false
    @State private var failed = false

    private struct Key: Hashable {
        let kind: HomeKind
        let filter: DiscoverFilter
    }

    private let columns = PosterGrid.columns

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.heavy))
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button {
                    onReset()
                } label: {
                    Label("Сбросить", systemImage: "xmark")
                        .font(.footnote.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Palette.surface, in: .capsule)
                }
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, 16)
            .id("resultsHeader")

            if items.isEmpty, loading {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(0..<9, id: \.self) { _ in
                        SkeletonBlock(cornerRadius: 12).aspectRatio(2 / 3, contentMode: .fit)
                    }
                }
                .padding(.horizontal, 16)
            } else if items.isEmpty, !loading {
                ContentUnavailableView(
                    failed ? String(localized: "Каталог не ответил") : String(localized: "Ничего не нашлось"),
                    systemImage: failed ? "wifi.exclamationmark" : "sparkle.magnifyingglass",
                    description: Text(failed ? "Потяните вниз, чтобы повторить." : "Попробуйте ослабить условия.")
                )
                .padding(.top, 30)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let source = "discover-\(item.kind.rawValue)-\(item.id)"
                        NavigationLink(value: Route.title(item, zoom: source)) {
                            GridPoster(item: item, images: model.images)
                                .matchedTransitionSource(id: source, in: zoom) { $0.clipShape(.rect(cornerRadius: 12)) }
                        }
                        .buttonStyle(.pressable)
                        .scrollDepth()
                        .appear(delay: Double(index % 12) * 0.035)
                        .onAppear {
                            if index >= items.count - 6 { Task { await loadMore() } }
                        }
                    }
                }
                .padding(.horizontal, 16)
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .task(id: Key(kind: kind, filter: filter)) { await reload() }
    }

    private var summary: String {
        var parts: [String] = [kind == .all ? String(localized: "Фильмы и сериалы") : kind.title]
        let genres = filter.genres.compactMap { genre in
            GenreChoice.all.first { $0.movieID == genre.movie && $0.showID == genre.show }?.name.lowercased()
        }
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        if let years = filter.years {
            parts.append(FilterSheet.eras.first { $0.years == years }?.title.lowercased() ?? "\(years.lowerBound)–\(years.upperBound)")
        }
        if let rating = filter.minRating { parts.append(String(localized: "от \(String(format: "%g", rating))★")) }
        if let country = filter.country, let name = FilterSheet.countries.first(where: { $0.code == country })?.name {
            parts.append(name)
        }
        if filter.sort != .popular { parts.append(FilterSheet.sortTitle(filter.sort).lowercased()) }
        return parts.joined(separator: " · ")
    }

    private func reload() async {
        withAnimation(Motion.spring) {
            items = []
            page = 1
            exhausted = false
            failed = false
        }
        await loadMore()
    }

    /// Фильмы и сериалы идут вперемешку: по одному через раз.
    private func loadMore() async {
        guard !loading, !exhausted else { return }
        loading = true
        defer { loading = false }
        var lists: [[MediaSummary]] = []
        var errors = 0
        for kind in kind.kinds {
            do {
                lists.append(try await model.catalog.discover(kind, filter: filter, page: page))
            } catch {
                errors += 1
            }
        }
        guard !Task.isCancelled else { return }
        var merged: [MediaSummary] = []
        for index in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count { merged.append(list[index]) }
        }
        let known = Set(items.map { "\($0.kind.rawValue)-\($0.id)" })
        let fresh = merged.filter { $0.posterPath != nil && !known.contains("\($0.kind.rawValue)-\($0.id)") }
        if errors == kind.kinds.count { failed = true }
        if merged.isEmpty || page >= 8 { exhausted = true }
        page += 1
        withAnimation(Motion.spring) { items += fresh }
    }
}

/// Постер в сетке: ширина — от колонки.
struct GridPoster: View {
    let item: MediaSummary
    let images: TMDBImages

    var body: some View {
        VStack(alignment: .leading, spacing: GSpace.s) {
            GPosterArt(image: images.url(item.posterPath, .poster), rating: item.voteAverage)
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .gTilt()
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.gCardTitle)
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(1)
                Text(MediaLabel.meta(item))
                    .font(.gCaption)
                    .foregroundStyle(GColor.textTertiary)
                    .lineLimit(1)
            }
        }
    }
}
