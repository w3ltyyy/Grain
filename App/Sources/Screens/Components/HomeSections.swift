import SwiftUI
import GrainMetadata
import GrainLibrary

// MARK: - Жанры

/// Жанр для плитки на главной. У фильмов и сериалов в TMDB разные номера
/// жанров, а ужасов у сериалов нет вовсе.
struct GenreChoice: Identifiable {
    let name: String
    let symbol: String
    let movieID: Int?
    let showID: Int?
    /// Свой оттенок жанра.
    let tint: Color

    var id: String { name }

    static let all: [GenreChoice] = [
        GenreChoice(name: String(localized: "Боевики"), symbol: "flame.fill", movieID: 28, showID: 10759, tint: Color(hex: 0xF43F5E)),
        GenreChoice(name: String(localized: "Комедии"), symbol: "face.smiling.inverse", movieID: 35, showID: 35, tint: Color(hex: 0xF59E0B)),
        GenreChoice(name: String(localized: "Фантастика"), symbol: "sparkles", movieID: 878, showID: 10765, tint: Color(hex: 0x8A5CF6)),
        GenreChoice(name: String(localized: "Ужасы"), symbol: "moon.stars.fill", movieID: 27, showID: nil, tint: Color(hex: 0x64748B)),
        GenreChoice(name: String(localized: "Триллеры"), symbol: "eye.fill", movieID: 53, showID: 9648, tint: Color(hex: 0x0EA5E9)),
        GenreChoice(name: String(localized: "Драмы"), symbol: "theatermasks.fill", movieID: 18, showID: 18, tint: Color(hex: 0xEC4899)),
        GenreChoice(name: String(localized: "Мультфильмы"), symbol: "wand.and.stars", movieID: 16, showID: 16, tint: Color(hex: 0x22C55E)),
        GenreChoice(name: String(localized: "Криминал"), symbol: "magnifyingglass", movieID: 80, showID: 80, tint: Color(hex: 0x94A3B8)),
        GenreChoice(name: String(localized: "Мелодрамы"), symbol: "heart.fill", movieID: 10749, showID: nil, tint: Color(hex: 0xFB7185)),
        GenreChoice(name: String(localized: "Приключения"), symbol: "map.fill", movieID: 12, showID: 10759, tint: Color(hex: 0x14B8A6)),
        GenreChoice(name: String(localized: "Документальное"), symbol: "globe.europe.africa.fill", movieID: 99, showID: 99, tint: Color(hex: 0x84CC16)),
    ]

    /// Не для детского профиля: ужасы, триллеры, криминал.
    var isGrim: Bool { [27, 53, 80].contains(movieID ?? 0) }

    /// Номер жанра для вида; если у вида такого жанра нет — у другого.
    func id(for kind: HomeKind) -> (MediaKind, Int)? {
        if kind == .shows, let showID { return (.tv, showID) }
        if let movieID { return (.movie, movieID) }
        return showID.map { (.tv, $0) }
    }
}

/// Плитки жанров на кадрах из самих жанров: у «Фантастики» — кадр из
/// популярной фантастики. Цвет жанра — только лёгкий отсвет.
struct GenreRow: View {
    var kind: HomeKind = .all
    @Environment(AppModel.self) private var model

    var body: some View {
        GShelf(String(localized: "Жанры"), spacing: GSpace.m) {
            ForEach(Array(GenreChoice.all.enumerated()).filter { !model.isChild || !$0.element.isGrim }, id: \.element.id) { index, genre in
                NavigationLink(value: Route.genre(index)) {
                    CategoryTile(title: genre.name, symbol: genre.symbol, tint: genre.tint, artKey: "genre-\(genre.name)-\(kind.rawValue)") {
                        guard let (media, id) = genre.id(for: kind) else { return [] }
                        return try await model.catalog.discover(kind: media, genre: id)
                    }
                }
                .buttonStyle(.pressable(scale: 0.96))
                .shelfTransition()
            }
        }
    }
}

// MARK: - Плитка категории

/// Плитка жанра или подборки: кадр из неё, затемнение, значок и название.
struct CategoryTile: View {
    let title: String
    let symbol: String
    let tint: Color
    /// Ключ кадра в кэше — один и тот же жанр не грузится дважды.
    let artKey: String
    var isSelected = false
    /// Во всю ширину колонки сетки, а не фиксированного размера ленты.
    var fill = false
    let load: @MainActor () async throws -> [MediaSummary]

    @Environment(AppModel.self) private var model
    @State private var art: URL?

    private var width: CGFloat { GPlatform.isMac ? 236 : 172 }

    init(title: String, symbol: String, tint: Color, artKey: String, isSelected: Bool = false, fill: Bool = false,
         load: @escaping @MainActor () async throws -> [MediaSummary]) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.artKey = artKey
        self.isSelected = isSelected
        self.fill = fill
        self.load = load
        _art = State(initialValue: CategoryArt.shared.cached(artKey))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: art)
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                }
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(title)
                    .font(.system(size: GPlatform.isMac ? 15 : 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(GSpace.m)
        }
        .frame(width: fill ? nil : width, height: fill ? nil : width * 0.56)
        .frame(maxWidth: fill ? .infinity : nil)
        .aspectRatio(fill ? 1 / 0.56 : nil, contentMode: .fit)
        .clipShape(.rect(cornerRadius: GRadius.card, style: .continuous))
        // Выбранное — белым кругом с галочкой, без рамки.
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(Color(white: 0.07))
                    .frame(width: 26, height: 26)
                    .background(.white, in: .circle)
                    .padding(8)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(GMotion.snappy, value: isSelected)
        .hoverLift()
        .environment(\.colorScheme, .dark)
        .task(id: artKey) {
            guard art == nil else { return }
            let url = await CategoryArt.shared.backdrop(key: artKey, images: model.images, load: load)
            withAnimation(GMotion.fade) { art = url }
        }
    }
}

/// Кадры для плиток категорий. Один фильм не встаёт на две плитки: у
/// «Боевиков» и «Приключений» часто общий лидер.
@MainActor
final class CategoryArt {
    static let shared = CategoryArt()
    private var urls: [String: URL] = [:]
    private var used: Set<Int> = []
    private var inflight: [String: Task<URL?, Never>] = [:]

    /// Сменился возрастной порог: прежние кадры могут быть не для ребёнка.
    func reset() {
        generation += 1
        urls = [:]
        used = []
        inflight = [:]
    }

    private var generation = 0

    func cached(_ key: String) -> URL? { urls[key] }

    func backdrop(key: String, images: TMDBImages, load: @escaping @MainActor () async throws -> [MediaSummary]) async -> URL? {
        if let url = urls[key] { return url }
        if let task = inflight[key] { return await task.value }
        let task = Task { () -> URL? in
            let items = ((try? await load()) ?? []).filter { $0.backdropPath != nil }
            guard let pick = items.prefix(8).first(where: { !used.contains($0.id) }) ?? items.first else { return nil }
            used.insert(pick.id)
            return images.url(pick.backdropPath, .backdrop)
        }
        inflight[key] = task
        let started = generation
        let url = await task.value
        guard generation == started else { return nil }
        inflight[key] = nil
        if let url { urls[key] = url }
        return url
    }
}

// MARK: - Топ-10

/// «Топ-10 сегодня»: крупная цифра за постером, как на афише.
struct TopTenRow: View {
    let items: [MediaSummary]
    let images: TMDBImages
    let zoom: Namespace.ID
    var onShowAll: (() -> Void)? = nil
    @Environment(AppModel.self) private var model

    var body: some View {
        GShelf(model.isChild ? String(localized: "Новое") : String(localized: "Топ-10 сегодня"), spacing: GSpace.xl, action: onShowAll) {
            ForEach(Array(items.prefix(10).enumerated()), id: \.element.id) { index, item in
                let source = "top-\(item.kind.rawValue)-\(item.id)"
                NavigationLink(value: Route.title(item, zoom: source)) {
                    // На iPhone постер топа меньше: цифра рядом съедает ширину.
                    GRankCard(rank: index + 1, image: images.url(item.posterPath, .poster), title: item.title,
                              subtitle: MediaLabel.meta(item), rating: item.voteAverage,
                              width: GPlatform.isMac ? GSize.poster : GSize.posterSmall + 6)
                        .matchedTransitionSource(id: source, in: zoom)
                }
                .buttonStyle(.pressable)
                .shelfTransition()
            }
        }
    }
}

// MARK: - Широкие карточки

/// Лента широких кадров — «Сейчас в кино», «Сейчас выходят»: разнообразит
/// главную после рядов вертикальных постеров.
struct WideShelf: View {
    let title: String
    var subtitle: String? = nil
    let id: String
    let items: [MediaSummary]
    let images: TMDBImages
    let zoom: Namespace.ID
    var onShowAll: (() -> Void)? = nil

    var body: some View {
        GShelf(title, subtitle: subtitle, action: onShowAll) {
            ForEach(items) { item in
                let source = "\(id)-\(item.kind.rawValue)-\(item.id)"
                NavigationLink(value: Route.title(item, zoom: source)) {
                    GBackdropCard(image: images.url(item.backdropPath ?? item.posterPath, .backdrop), title: item.title,
                                  subtitle: MediaLabel.meta(item, genres: 2), rating: item.voteAverage, showsPlay: false)
                        .matchedTransitionSource(id: source, in: zoom)
                }
                .buttonStyle(.pressable)
                .shelfTransition()
            }
        }
    }
}

// MARK: - Фильм вечера

/// Один фильм крупно, посреди главной: кадр на всю ширину, логотип,
/// описание и кнопки. Меняется раз в день — утром уже другой.
struct SpotlightCard: View {
    let item: MediaSummary
    let images: TMDBImages
    let zoom: Namespace.ID

    @Environment(AppModel.self) private var model
    @State private var logo: URL?
    @State private var drift = false

    private var height: CGFloat { GPlatform.isMac ? 400 : 440 }

    var body: some View {
        let source = "spotlight-\(item.kind.rawValue)-\(item.id)"
        VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "Фильм вечера"))
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: images.url(item.backdropPath, .backdropLarge))
                    .scaleEffect(drift ? 1.08 : 1, anchor: .trailing)
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.25), .black.opacity(0.88)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .overlay {
                        if GPlatform.isMac {
                            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .leading, endPoint: .center)
                        }
                    }
                    .matchedTransitionSource(id: source, in: zoom)
                VStack(alignment: .leading, spacing: GSpace.s + 2) {
                    if let logo {
                        LogoImage(url: logo, fallback: item.title,
                                  size: GPlatform.isMac ? CGSize(width: 340, height: 96) : CGSize(width: 220, height: 70), titleSize: 30)
                    } else {
                        Text(item.title)
                            .font(.system(size: GPlatform.isMac ? 34 : 28, weight: .bold))
                            .tracking(-0.6)
                            .lineLimit(2)
                    }
                    HStack(spacing: 7) {
                        if item.voteAverage > 0 {
                            GRatingLabel(item.voteAverage)
                                .foregroundStyle(item.voteAverage >= 7.5 ? GColor.positive : .white)
                        }
                        Text(MediaLabel.meta(item, genres: 2))
                    }
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    Text(item.overview)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(3)
                        .frame(maxWidth: 520, alignment: .leading)
                    HStack(spacing: GSpace.s) {
                        NavigationLink(value: Route.title(item, autoplay: item.kind == .movie ? EpisodeTarget(season: 0, episode: 0) : nil)) {
                            GButtonLabel(title: String(localized: "Смотреть"), symbol: "play.fill", size: .medium)
                        }
                        .buttonStyle(GButtonStyle(variant: .primary, size: .medium))
                        NavigationLink(value: Route.title(item, zoom: source)) {
                            GButtonLabel(title: String(localized: "Подробнее"), size: .medium)
                        }
                        .buttonStyle(GButtonStyle(variant: .glass, size: .medium))
                    }
                    .padding(.top, GSpace.xs)
                }
                .foregroundStyle(.white)
                .padding(GPlatform.isMac ? GSpace.xxl : GSpace.l + 4)
            }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: GRadius.xl, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GRadius.xl, style: .continuous).strokeBorder(.white.opacity(0.08))
            }
            .environment(\.colorScheme, .dark)
        }
        .padding(.horizontal, GSpace.gutter)
        .task(id: item.id) {
            let path = await LogoCache.shared.path(for: item, catalog: model.catalog)
            if let url = images.url(path, .posterLarge), await RemoteImage.image(for: url) != nil {
                logo = url
            }
        }
        .looping($drift, .easeInOut(duration: 18).repeatForever(autoreverses: true))
    }
}

// MARK: - Для вас

/// «Для вас»: широкие карточки, у каждой — почему она здесь. Долгое
/// нажатие — «Не интересно» или «Буду смотреть».
struct ForYouShelf: View {
    let zoom: Namespace.ID
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.recommendations.forYou
        if !items.isEmpty {
            GShelf(String(localized: "Для вас")) {
                ForEach(items) { recommendation in
                    let item = recommendation.item
                    let source = "foryou-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: source)) {
                        GBackdropCard(image: model.images.url(item.backdropPath ?? item.posterPath, .backdrop),
                                      title: item.title, subtitle: recommendation.reason.label,
                                      rating: item.voteAverage, showsPlay: false)
                            .matchedTransitionSource(id: source, in: zoom)
                    }
                    .buttonStyle(.pressable)
                    .simultaneousGesture(TapGesture().onEnded { model.recommendations.recordOpened(recommendation) })
                    .onAppear { model.recommendations.recordShown(recommendation) }
                    .shelfTransition()
                    .contextMenu {
                        Button("Не интересно", systemImage: "hand.thumbsdown") {
                            model.recommendations.dismiss(recommendation)
                        }
                        Button(model.isInWatchlist(item) ? "Убрать из «Буду смотреть»" : "Буду смотреть",
                               systemImage: model.isInWatchlist(item) ? "heart.slash" : "heart") {
                            withAnimation(Motion.spring) { _ = model.toggleWatchlist(item) }
                        }
                    }
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .appear()
        }
    }
}
