import SwiftUI
import GrainLibrary
import GrainMetadata

/// «Итоги года» — карточка под формат сторис, которой можно поделиться.
///
/// Наверху — коллаж постеров того, что смотрели больше всего, под зерном;
/// ниже крупно часы и тихими строками остальное. Делится картинкой: та же
/// карточка, отрисованная в три раза крупнее.
struct YearRecapScreen: View {
    let recap: WatchRecap
    let images: TMDBImages
    let name: String

    @Environment(\.dismiss) private var dismiss
    @State private var rendered: Image?
    @State private var posters: [Int: PlatformImage] = [:]

    var body: some View {
        VStack(spacing: GSpace.l) {
            YearRecapCard(recap: recap, name: name, posters: posters)
                .clipShape(.rect(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 14)
                .scaleEffect(GPlatform.isMac ? 1 : 0.92)
            HStack(spacing: GSpace.m) {
                if let rendered {
                    ShareLink(item: rendered, preview: SharePreview("Мой \(String(recap.year)) в Grain", image: rendered)) {
                        GButtonLabel(title: "Поделиться", symbol: "square.and.arrow.up", size: .large)
                    }
                    .buttonStyle(GButtonStyle(variant: .primary, size: .large))
                } else {
                    GButtonLabel(title: "Готовим картинку", symbol: nil, size: .large, isLoading: true)
                        .padding(.horizontal, GSpace.l)
                }
            }
        }
        .padding(GSpace.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GColor.ground)
        .preferredColorScheme(.dark)
        .task { await prepare() }
    }

    /// Постеры качаются заранее: ImageRenderer рисует один кадр и
    /// дожидаться загрузки не умеет.
    private func prepare() async {
        for title in recap.topTitles {
            if let url = images.url(title.item.posterPath, .poster),
               let image = await RemoteImage.image(for: url) {
                posters[title.item.id] = image
            }
        }
        let renderer = ImageRenderer(content: YearRecapCard(recap: recap, name: name, posters: posters)
            .environment(\.colorScheme, .dark))
        renderer.scale = 3
        #if os(iOS)
        if let image = renderer.uiImage { rendered = Image(uiImage: image) }
        #else
        if let image = renderer.nsImage { rendered = Image(nsImage: image) }
        #endif
    }
}

/// Сама карточка: 360×640, как сторис.
struct YearRecapCard: View {
    let recap: WatchRecap
    let name: String
    let posters: [Int: PlatformImage]

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.04, green: 0.04, blue: 0.05)
            collage
                .frame(height: 330)
                .frame(maxHeight: .infinity, alignment: .top)
                .overlay {
                    LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.04, blue: 0.05)],
                                   startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            FilmGrain(animated: false).opacity(0.5)

            VStack(alignment: .leading, spacing: 14) {
                Text(eyebrow)
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.6)
                    .foregroundStyle(.white.opacity(0.55))
                VStack(alignment: .leading, spacing: 0) {
                    Text(hours)
                        .font(.system(size: 64, weight: .semibold))
                        .tracking(-2)
                        .foregroundStyle(.white)
                    Text("кино в этом году")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }
                HStack(spacing: 18) {
                    number(recap.movies, Plural.form(recap.movies, "фильм", "фильма", "фильмов"))
                    number(recap.episodes, Plural.form(recap.episodes, "серия", "серии", "серий"))
                    number(recap.shows, Plural.form(recap.shows, "сериал", "сериала", "сериалов"))
                }
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                VStack(alignment: .leading, spacing: 9) {
                    if let top = recap.topTitles.first {
                        fact("Больше всего", "\(top.item.title) — \(Self.duration(top.seconds))")
                    }
                    if !genreNames.isEmpty {
                        fact("Любимые жанры", genreNames)
                    }
                    if let marathon = recap.marathon, marathon.seconds > 3600 {
                        fact("Самый длинный вечер", "\(Self.duration(marathon.seconds)) · \(Self.day(marathon.day))")
                    }
                    if recap.streak > 2 {
                        fact("Дней подряд", "\(recap.streak)")
                    }
                }
            }
            .padding(26)
        }
        .frame(width: 360, height: 640)
    }

    /// Постеры веером — то, что смотрели больше всего.
    private var collage: some View {
        GeometryReader { proxy in
            let titles = Array(recap.topTitles.prefix(5))
            ZStack {
                ForEach(Array(titles.enumerated()), id: \.element.id) { index, title in
                    let offset = CGFloat(index) - CGFloat(titles.count - 1) / 2
                    poster(title.item)
                        .frame(width: 128, height: 192)
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.5), radius: 12, y: 8)
                        .rotationEffect(.degrees(Double(offset) * 7))
                        .offset(x: offset * 62, y: abs(offset) * 14 + 40)
                        .zIndex(Double(10 - abs(Int(offset * 2))))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    @ViewBuilder
    private func poster(_ item: MediaSummary) -> some View {
        if let image = posters[item.id] {
            Image(platformImage: image).resizable().scaledToFill()
        } else {
            Rectangle().fill(.white.opacity(0.08))
        }
    }

    /// «GRAIN · ИТОГИ 2026 · МАТВЕЙ» — имя, если его задали.
    private var eyebrow: String {
        var parts = ["GRAIN", "ИТОГИ \(String(recap.year))"]
        if !name.isEmpty, name != "Зритель" { parts.append(name.uppercased()) }
        return parts.joined(separator: " · ")
    }

    private var hours: String {
        let hours = Int(recap.seconds / 3600)
        return hours > 0 ? "\(hours) \(Plural.form(hours, "час", "часа", "часов"))"
            : "\(Int(recap.seconds / 60)) мин"
    }

    private var genreNames: String {
        recap.genres.prefix(3).compactMap(GenreNames.label).joined(separator: ", ")
    }

    private func number(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)")
                .font(.system(size: 26, weight: .light).monospacedDigit())
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes) мин"
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru")
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: date)
    }
}
