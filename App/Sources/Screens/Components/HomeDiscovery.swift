import SwiftUI
import GrainMetadata

// MARK: - Что показывать

/// Фильмы, сериалы или всё сразу — переключатель под афишей.
enum HomeKind: String, CaseIterable, Identifiable {
    case all, movies, shows

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Всё"
        case .movies: "Фильмы"
        case .shows: "Сериалы"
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
        Mood(name: "Уютный вечер", symbol: "sofa.fill",
             colors: [Color(hex: 0xF97316), Color(hex: 0xEC4899), Color(hex: 0x7C3AED)],
             filter: DiscoverFilter(genres: [.init(movie: 35, show: 35), .init(movie: 10749, show: nil), .init(movie: 10751, show: 10751)], minRating: 6.5)),
        Mood(name: "Адреналин", symbol: "bolt.fill",
             colors: [Color(hex: 0xEF4444), Color(hex: 0xF59E0B), Color(hex: 0x1C1917)],
             filter: DiscoverFilter(genres: [.init(movie: 28, show: 10759), .init(movie: 53, show: nil)], minRating: 6.5)),
        Mood(name: "Мозговынос", symbol: "brain.head.profile",
             colors: [Color(hex: 0x6366F1), Color(hex: 0x06B6D4), Color(hex: 0x1E1B4B)],
             filter: DiscoverFilter(genres: [.init(movie: 878, show: 10765), .init(movie: 9648, show: 9648)], minRating: 7)),
        Mood(name: "Шедевры", symbol: "crown.fill",
             colors: [Color(hex: 0xFACC15), Color(hex: 0xB45309), Color(hex: 0x292524)],
             filter: DiscoverFilter(minRating: 8, sort: .rating, minVotes: 3000)),
        Mood(name: "Страшно", symbol: "moon.haze.fill",
             colors: [Color(hex: 0x334155), Color(hex: 0x16A34A), Color(hex: 0x020617)],
             filter: DiscoverFilter(genres: [.init(movie: 27, show: nil)], minRating: 6)),
        Mood(name: "Корейская волна", symbol: "sparkle",
             colors: [Color(hex: 0xF472B6), Color(hex: 0x2DD4BF), Color(hex: 0x312E81)],
             filter: DiscoverFilter(minRating: 7, country: "KR")),
        Mood(name: "Аниме", symbol: "wand.and.stars",
             colors: [Color(hex: 0xD946EF), Color(hex: 0x3B82F6), Color(hex: 0x0F172A)],
             filter: DiscoverFilter(genres: [.init(movie: 16, show: 16)], minRating: 7.5, country: "JP")),
        Mood(name: "Наше кино", symbol: "film.stack.fill",
             colors: [Color(hex: 0x2563EB), Color(hex: 0xDC2626), Color(hex: 0x172554)],
             filter: DiscoverFilter(minRating: 6.5, country: "RU")),
        Mood(name: "Ностальгия 90-х", symbol: "tv.fill",
             colors: [Color(hex: 0x14B8A6), Color(hex: 0xA855F7), Color(hex: 0x1E293B)],
             filter: DiscoverFilter(years: 1990...1999, minRating: 7)),
    ]
}

// MARK: - Переключатель

/// «Всё · Фильмы · Сериалы» и кнопка фильтров. Подсветка переезжает под
/// выбранный пункт, а не перескакивает.
struct KindSwitcher: View {
    @Binding var kind: HomeKind
    let activeFilters: Int
    let onFilters: () -> Void
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(HomeKind.allCases) { option in
                    Button {
                        withAnimation(Motion.spring) { kind = option }
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(kind == option ? Palette.onAccent : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background {
                                if kind == option {
                                    Capsule()
                                        .fill(Palette.accentGradient)
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                        .shadow(color: Palette.accent.opacity(0.35), radius: 8, y: 3)
                                }
                            }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Palette.surface, in: .capsule)
            .overlay { Capsule().strokeBorder(Palette.line.opacity(0.6)) }

            Spacer(minLength: 0)

            Button(action: onFilters) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Palette.surface, in: .circle)
                    .overlay {
                        Circle().strokeBorder(activeFilters > 0 ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(Palette.line.opacity(0.6)),
                                              lineWidth: activeFilters > 0 ? 1.5 : 1)
                    }
                    .overlay(alignment: .topTrailing) {
                        if activeFilters > 0 {
                            Text("\(activeFilters)")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(Palette.onAccent)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Palette.accentGradient, in: .circle)
                                .offset(x: 4, y: -4)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
            }
            .accessibilityLabel("Фильтры")
            .buttonStyle(.pressable)
            .animation(Motion.spring, value: activeFilters)
        }
        .sensoryFeedback(.selection, trigger: kind)
    }
}

// MARK: - Настроения

/// Плитки настроений на живом переливающемся градиенте.
struct MoodRow: View {
    let selected: String?
    let onSelect: (Mood) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: "Под настроение")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(Mood.all.enumerated()), id: \.element.id) { index, mood in
                        Button { onSelect(mood) } label: {
                            MoodTile(mood: mood, phase: Double(index) * 1.7, isSelected: selected == mood.name)
                        }
                        .buttonStyle(.pressable(scale: 0.94))
                        .shelfTransition()
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

struct MoodTile: View {
    let mood: Mood
    let phase: Double
    var isSelected = false
    @State private var bounce = 0

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LivingGradient(colors: mood.colors, phase: phase)
            // Зерно поверх градиента — чтобы не выглядел пластиком.
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: mood.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .symbolEffect(.bounce, value: bounce)
                Spacer(minLength: 0)
                Text(mood.name)
                    .font(.headline.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .padding(14)
        }
        .frame(width: 150, height: 112)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(isSelected ? 0.9 : 0.12), lineWidth: isSelected ? 2 : 1)
        }
        .shadow(color: mood.colors[0].opacity(0.35), radius: 12, y: 6)
        .onAppear { bounce += 1 }
    }
}

/// Сетка 3×3 из цветов настроения, чьи внутренние точки медленно плывут.
struct LivingGradient: View {
    let colors: [Color]
    var phase: Double = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate * 0.6 + phase
            let wobble = { (speed: Double, offset: Double) in Float(sin(t * speed + offset) * 0.18) }
            let a = colors[0], b = colors[1 % colors.count], c = colors[2 % colors.count]
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5 + wobble(0.9, 0), 0], [1, 0],
                    [0, 0.5 + wobble(0.7, 1)], [0.5 + wobble(1.1, 2), 0.5 + wobble(0.8, 3)], [1, 0.5 + wobble(0.6, 4)],
                    [0, 1], [0.5 + wobble(0.5, 5), 1], [1, 1],
                ],
                colors: [a, b, c, b, a, c, c, a, b]
            )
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
                    Text("ЧТО ПОСМОТРЕТЬ?")
                        .font(.caption2.weight(.heavy))
                        .tracking(1.2)
                        .foregroundStyle(Palette.accentSoft)
                    Group {
                        if let landed {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(landed.title)
                                    .font(.title3.weight(.heavy))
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
                    HStack(spacing: 8) {
                        if let landed {
                            NavigationLink(value: Route.title(landed)) {
                                Label("Открыть", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .foregroundStyle(Palette.onAccent)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Palette.accentGradient, in: .capsule)
                            }
                            .buttonStyle(.pressable)
                            .transition(.scale.combined(with: .opacity))
                        }
                        Button { Task { await spin() } } label: {
                            Label(landed == nil ? "Крутить" : "Ещё", systemImage: "dice.fill")
                                .labelStyle(DiceLabelStyle(compact: landed != nil))
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(landed == nil ? Palette.onAccent : .white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background {
                                    if landed == nil {
                                        Capsule().fill(Palette.accentGradient)
                                    } else {
                                        Capsule().fill(.white.opacity(0.15))
                                    }
                                }
                                .symbolEffect(.rotate, value: spins)
                        }
                        .buttonStyle(.pressable)
                        .disabled(spinning)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(height: 214)
            .background { backdrop(current) }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(landed != nil ? AnyShapeStyle(Palette.accentGradient) : AnyShapeStyle(.white.opacity(0.1)),
                                  lineWidth: landed != nil ? 1.5 : 1)
            }
            .shadow(color: Palette.accent.opacity(landed != nil ? 0.35 : 0.1), radius: 18, y: 8)
            .padding(.horizontal, 16)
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
        .rotation3DEffect(.degrees(spinning ? 8 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        .scaleEffect(landed != nil ? 1.04 : 1)
        .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
    }

    private func backdrop(_ item: MediaSummary) -> some View {
        ZStack {
            Color(hex: 0x0B0A10)
            CatalogImage(url: images.url(item.backdropPath ?? item.posterPath, .backdrop))
                .blur(radius: 30)
                .opacity(0.55)
                .animation(.easeInOut(duration: 0.4), value: item.id)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
    }

    private func meta(_ item: MediaSummary) -> String {
        var parts = [item.kind == .movie ? "Фильм" : "Сериал"]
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

/// После остановки «Ещё» сжимается до значка: рядом нужна «Открыть».
private struct DiceLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}

// MARK: - Лист фильтров

struct FilterSheet: View {
    @Binding var filter: DiscoverFilter
    @Binding var kind: HomeKind
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss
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
            Era(title: "Новинки", years: (now - 1)...now),
            Era(title: "2020-е", years: 2020...2029),
            Era(title: "2010-е", years: 2010...2019),
            Era(title: "2000-е", years: 2000...2009),
            Era(title: "90-е", years: 1990...1999),
            Era(title: "Классика", years: 1920...1989),
        ]
    }()

    static let countries: [(code: String, name: String)] = [
        ("RU", "Россия"), ("US", "США"), ("GB", "Британия"), ("KR", "Корея"), ("JP", "Япония"),
        ("FR", "Франция"), ("ES", "Испания"), ("TR", "Турция"), ("IN", "Индия"), ("DE", "Германия"),
    ]

    static let ratings: [Double] = [6, 7, 8]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    section("Что") {
                        chips(HomeKind.allCases, title: \.title, isOn: { draftKind == $0 }) { draftKind = $0 }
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
                        chips(Self.ratings, title: { "от \(Int($0))" }, symbol: { _ in "star.fill" }, isOn: { draft.minRating == $0 }) { value in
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
                .padding(20)
                .padding(.bottom, 90)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button("Сбросить") {
                        withAnimation(Motion.spring) {
                            draft = DiscoverFilter()
                            draftKind = .all
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 8)
                    Button {
                        filter = draft
                        kind = draftKind
                        onApply()
                        dismiss()
                    } label: {
                        AccentButtonLabel(title: "Показать", systemImage: "sparkles")
                    }
                    .buttonStyle(.pressable(scale: 0.97))
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .background(.ultraThinMaterial)
            }
            .navigationTitle("Фильтры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .onAppear {
            draft = filter
            draftKind = kind
        }
        .sensoryFeedback(.selection, trigger: draft)
    }

    static func sortTitle(_ sort: DiscoverFilter.Sort) -> String {
        switch sort {
        case .popular: "Популярные"
        case .rating: "С высоким рейтингом"
        case .newest: "Новые"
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
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: title)
            content()
        }
    }

    private func chips<Item>(
        _ items: [Item], title: @escaping (Item) -> String, symbol: ((Item) -> String)? = nil,
        isOn: @escaping (Item) -> Bool, toggle: @escaping (Item) -> Void
    ) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let on = isOn(item)
                Button {
                    withAnimation(Motion.snappy) { toggle(item) }
                } label: {
                    HStack(spacing: 6) {
                        if let symbol { Image(systemName: symbol(item)).font(.caption) }
                        Text(title(item))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(on ? Palette.onAccent : .primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background {
                        if on {
                            Capsule().fill(Palette.accentGradient)
                        } else {
                            Capsule().fill(Palette.surface)
                        }
                    }
                    .overlay { Capsule().strokeBorder(on ? .clear : Palette.line.opacity(0.7)) }
                    .scaleEffect(on ? 1.03 : 1)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Раскладка «в строку с переносом» для чипов.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + CGFloat(max(0, rows.count - 1)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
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

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 12, alignment: .top)]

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
                    failed ? "Каталог не ответил" : "Ничего не нашлось",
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
        var parts: [String] = [kind == .all ? "Фильмы и сериалы" : kind.title]
        let genres = filter.genres.compactMap { genre in
            GenreChoice.all.first { $0.movieID == genre.movie && $0.showID == genre.show }?.name.lowercased()
        }
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        if let years = filter.years {
            parts.append(FilterSheet.eras.first { $0.years == years }?.title.lowercased() ?? "\(years.lowerBound)–\(years.upperBound)")
        }
        if let rating = filter.minRating { parts.append("от \(String(format: "%g", rating))★") }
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
        VStack(alignment: .leading, spacing: 6) {
            CatalogImage(url: images.url(item.posterPath, .poster))
                .aspectRatio(2 / 3, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08))
                }
                .overlay(alignment: .topTrailing) {
                    if item.voteAverage > 0 { RatingBadge(value: item.voteAverage).padding(6) }
                }
                .shadow(color: .black.opacity(0.3), radius: 8, y: 5)
            Text(item.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text([item.year.map(String.init), item.kind == .tv ? "сериал" : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(Palette.tertiary)
        }
    }
}
