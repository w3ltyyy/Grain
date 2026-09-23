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
    let colors: [Color]

    var id: String { name }

    static let all: [GenreChoice] = [
        GenreChoice(name: "Боевики", symbol: "flame.fill", movieID: 28, showID: 10759,
                    colors: [Color(hex: 0xF43F5E), Color(hex: 0x7C2D12)]),
        GenreChoice(name: "Комедии", symbol: "face.smiling.inverse", movieID: 35, showID: 35,
                    colors: [Color(hex: 0xF59E0B), Color(hex: 0xB45309)]),
        GenreChoice(name: "Фантастика", symbol: "sparkles", movieID: 878, showID: 10765,
                    colors: [Color(hex: 0x8A5CF6), Color(hex: 0x312E81)]),
        GenreChoice(name: "Ужасы", symbol: "moon.stars.fill", movieID: 27, showID: nil,
                    colors: [Color(hex: 0x475569), Color(hex: 0x0F172A)]),
        GenreChoice(name: "Триллеры", symbol: "eye.fill", movieID: 53, showID: 9648,
                    colors: [Color(hex: 0x0EA5E9), Color(hex: 0x1E3A8A)]),
        GenreChoice(name: "Драмы", symbol: "theatermasks.fill", movieID: 18, showID: 18,
                    colors: [Color(hex: 0xEC4899), Color(hex: 0x6B21A8)]),
        GenreChoice(name: "Мультфильмы", symbol: "wand.and.stars", movieID: 16, showID: 16,
                    colors: [Color(hex: 0x22C55E), Color(hex: 0x14532D)]),
        GenreChoice(name: "Криминал", symbol: "magnifyingglass", movieID: 80, showID: 80,
                    colors: [Color(hex: 0x64748B), Color(hex: 0x3F1D38)]),
        GenreChoice(name: "Мелодрамы", symbol: "heart.fill", movieID: 10749, showID: nil,
                    colors: [Color(hex: 0xFB7185), Color(hex: 0x9F1239)]),
        GenreChoice(name: "Приключения", symbol: "map.fill", movieID: 12, showID: 10759,
                    colors: [Color(hex: 0x14B8A6), Color(hex: 0x134E4A)]),
        GenreChoice(name: "Документальное", symbol: "globe.europe.africa.fill", movieID: 99, showID: 99,
                    colors: [Color(hex: 0x84CC16), Color(hex: 0x365314)]),
    ]
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Цветные плитки жанров. Разноцветные сознательно: это единственное
/// место на главной, где цвет несёт смысл, а не акцент.
struct GenreRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: "Жанры")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(GenreChoice.all.enumerated()), id: \.element.id) { index, genre in
                        NavigationLink(value: Route.genre(index)) {
                            GenreTile(genre: genre)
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
}

struct GenreTile: View {
    let genre: GenreChoice

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: genre.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: genre.symbol)
                .font(.system(size: 54, weight: .bold))
                .foregroundStyle(.white.opacity(0.22))
                .rotationEffect(.degrees(-12))
                .offset(x: 88, y: -16)
            Text(genre.name)
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(.white)
                .padding(12)
        }
        .frame(width: 150, height: 84)
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: genre.colors[0].opacity(0.3), radius: 10, y: 5)
    }
}

// MARK: - Топ-10

/// «Топ-10 сегодня»: огромная цифра, на которую заходит постер.
struct TopTenRow: View {
    let items: [MediaSummary]
    let images: TMDBImages
    let zoom: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ShelfHeader(title: "Топ-10 сегодня")
                    .padding(.trailing, -16)
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.accentGradient)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(items.prefix(10).enumerated()), id: \.element.id) { index, item in
                        let source = "top-\(item.kind.rawValue)-\(item.id)"
                        NavigationLink(value: Route.title(item, zoom: source)) {
                            ZStack(alignment: .bottomLeading) {
                                CatalogImage(url: images.url(item.posterPath, .poster))
                                    .frame(width: 118, height: 177)
                                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                                    .shadow(color: .black.opacity(0.5), radius: 10, x: -6, y: 6)
                                    .matchedTransitionSource(id: source, in: zoom)
                                    .offset(x: index == 9 ? 78 : 58)
                                RankNumber(rank: index + 1)
                            }
                            .frame(width: index == 9 ? 200 : 180, height: 200, alignment: .bottomLeading)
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
}

/// Цифра места: контурная, с заливкой акцента, уходящей в темноту.
private struct RankNumber: View {
    let rank: Int

    var body: some View {
        let text = Text("\(rank)")
            .font(.system(size: 124, weight: .black, design: .rounded))
            .tracking(-8)
        ZStack {
            // Контур: тот же текст, размытый и сдвинутый во все стороны.
            text.foregroundStyle(.white.opacity(0.9))
                .blur(radius: 0.4)
                .offset(x: 1.5, y: 1.5)
            text.foregroundStyle(.white.opacity(0.9))
                .offset(x: -1.5, y: -1.5)
            text.foregroundStyle(
                LinearGradient(
                    colors: [Palette.accent, Palette.ground],
                    startPoint: .top, endPoint: .bottom
                )
            )
        }
        .offset(y: 22)
        .shadow(color: .black.opacity(0.6), radius: 8)
    }
}

// MARK: - Широкие карточки

/// Лента широких кадров — для «Сейчас в кино»: разнообразит главную
/// после рядов вертикальных постеров.
struct WideShelf: View {
    let title: String
    let id: String
    let items: [MediaSummary]
    let images: TMDBImages
    let zoom: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShelfHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        let source = "\(id)-\(item.kind.rawValue)-\(item.id)"
                        NavigationLink(value: Route.title(item, zoom: source)) {
                            WideCard(item: item, images: images)
                                .matchedTransitionSource(id: source, in: zoom)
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
}

struct WideCard: View {
    let item: MediaSummary
    let images: TMDBImages

    var body: some View {
        CatalogImage(url: images.url(item.backdropPath ?? item.posterPath, .backdrop))
            .frame(width: 290, height: 164)
            .overlay {
                LinearGradient(colors: [.clear, .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if item.voteAverage > 0 {
                            Label(String(format: "%.1f", item.voteAverage), systemImage: "star.fill")
                                .foregroundStyle(item.voteAverage >= 7.5 ? Palette.accentSoft : .white.opacity(0.8))
                        }
                        if let year = item.year { Text(String(year)) }
                    }
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white)
                .padding(12)
            }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.08))
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}

// MARK: - Фильм вечера

/// Один фильм крупно, посреди главной: размытый кадр фоном, постер,
/// описание. Меняется раз в день — утром уже другой.
struct SpotlightCard: View {
    let item: MediaSummary
    let images: TMDBImages
    let zoom: Namespace.ID

    @State private var glow = false

    var body: some View {
        let source = "spotlight-\(item.kind.rawValue)-\(item.id)"
        NavigationLink(value: Route.title(item, zoom: source)) {
            HStack(alignment: .center, spacing: 16) {
                    CatalogImage(url: images.url(item.posterPath, .poster))
                        .frame(width: 118, height: 177)
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.6), radius: 16, y: 8)
                        .matchedTransitionSource(id: source, in: zoom)

                    VStack(alignment: .leading, spacing: 8) {
                        Label("ФИЛЬМ ВЕЧЕРА", systemImage: "moon.stars.fill")
                            .font(.caption2.weight(.heavy))
                            .tracking(1)
                            .foregroundStyle(Palette.accentSoft)
                        Text(item.title)
                            .font(.title3.weight(.heavy))
                            .lineLimit(3)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                        if item.voteAverage > 0 || item.year != nil {
                            HStack(spacing: 6) {
                                if item.voteAverage > 0 {
                                    Label(String(format: "%.1f", item.voteAverage), systemImage: "star.fill")
                                }
                                if let year = item.year { Text("· \(String(year))") }
                            }
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.75))
                        }
                        Text(item.overview)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(3)
                        Label("Подробнее", systemImage: "arrow.right")
                            .labelStyle(TrailingIconLabel())
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Palette.accentGradient, in: .capsule)
                            .padding(.top, 4)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            // Фон подстраивается под текст, а не текст под фон: длинное
            // название не вылезает за карточку.
            .background {
                CatalogImage(url: images.url(item.backdropPath, .backdropLarge))
                    .blur(radius: 26)
                    .scaleEffect(1.3)
                    .overlay { Color.black.opacity(0.5) }
                    .overlay {
                        RadialGradient(
                            colors: [Palette.accent.opacity(glow ? 0.45 : 0.2), .clear],
                            center: .topTrailing, startRadius: 10, endRadius: 320
                        )
                    }
            }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Palette.accent.opacity(0.6), .white.opacity(0.05)],
                            startPoint: .topTrailing, endPoint: .bottomLeading
                        )
                    )
            }
            .shadow(color: Palette.accent.opacity(0.25), radius: 24, y: 10)
        }
        .buttonStyle(.pressable(scale: 0.97))
        .padding(.horizontal, 16)
        .onAppear {
            withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { glow = true }
        }
    }
}

/// Подпись с иконкой справа: «Подробнее →».
struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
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
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Для вас")
                        .font(.title3.weight(.bold))
                    Text("По тому, что вы смотрели и отложили")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { recommendation in
                            let item = recommendation.item
                            let source = "foryou-\(item.kind.rawValue)-\(item.id)"
                            NavigationLink(value: Route.title(item, zoom: source)) {
                                ForYouCard(recommendation: recommendation, images: model.images)
                                    .matchedTransitionSource(id: source, in: zoom)
                            }
                            .buttonStyle(.pressable)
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
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                }
                .scrollTargetBehavior(.viewAligned)
            }
            .appear()
        }
    }
}

struct ForYouCard: View {
    let recommendation: Recommendation
    let images: TMDBImages

    var body: some View {
        let item = recommendation.item
        VStack(alignment: .leading, spacing: 8) {
            CatalogImage(url: images.url(item.backdropPath ?? item.posterPath, .backdrop))
                .frame(width: 272, height: 153)
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if item.voteAverage > 0 {
                            Text(String(format: "%.1f", item.voteAverage))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .padding(12)
                }
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
            Text(recommendation.reason.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .frame(width: 272, alignment: .leading)
        }
    }
}
