import SwiftUI
import GrainMetadata

/// Картинка каталога с заглушкой на время загрузки и при отсутствии.
///
/// Своя загрузка вместо `AsyncImage`: тот ходит мимо сессии приложения
/// и не пользуется её дисковым кэшем.
struct CatalogImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    @State private var image: PlatformImage?

    var body: some View {
        // Картинка лежит в overlay, а не в стеке: заполняющее изображение
        // сообщает родителю свой натуральный размер, и широкий кадр
        // растягивал бы весь экран. `.clipped()` режет только отрисовку,
        // а overlay на раскладку не влияет вовсе.
        Rectangle()
            .fill(Palette.raised)
            .overlay {
                // Картинки нет совсем — тёмный градиент акцента с плёнкой,
                // а не серый прямоугольник.
                if url == nil {
                    ZStack {
                        LinearGradient(
                            colors: [Palette.accent.opacity(0.35), Palette.raised],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        Image(systemName: "film")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.35))
                    }
                }
            }
            .overlay {
                if let image {
                    Image(platformImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { image = nil; return }
        if let cached = ImageMemory.shared.object(forKey: url as NSURL) {
            image = cached
            return
        }
        guard let (data, _) = try? await AppNetwork.session.data(from: url),
              let decoded = PlatformImage(data: data) else { return }
        ImageMemory.shared.setObject(decoded, forKey: url as NSURL)
        withAnimation(.easeOut(duration: 0.2)) { image = decoded }
    }
}

extension CatalogImage {
    /// Загружает картинки заранее — например, постеры барабана, чтобы при
    /// вращении не мелькали пустые кадры.
    static func prefetch(_ urls: [URL]) async {
        await withTaskGroup(of: Void.self) { group in
            for url in urls where ImageMemory.shared.object(forKey: url as NSURL) == nil {
                group.addTask {
                    guard let (data, _) = try? await AppNetwork.session.data(from: url),
                          let decoded = PlatformImage(data: data) else { return }
                    ImageMemory.shared.setObject(decoded, forKey: url as NSURL)
                }
            }
        }
    }
}

/// Уже декодированные картинки: при прокрутке ленты туда-обратно
/// декодировать заново незачем.
private enum ImageMemory {
    nonisolated(unsafe) static let shared: NSCache<NSURL, PlatformImage> = {
        let cache = NSCache<NSURL, PlatformImage>()
        cache.totalCostLimit = 80 << 20
        return cache
    }()
}

/// Постер в ленте: картинка, название, год.
struct PosterCard: View {
    let item: MediaSummary
    let images: TMDBImages
    var width: CGFloat = 124

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CatalogImage(url: images.url(item.posterPath, .poster))
                .frame(width: width, height: width * 1.5)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.white.opacity(0.08))
                }
                .overlay(alignment: .topTrailing) {
                    if item.voteAverage > 0 {
                        RatingBadge(value: item.voteAverage).padding(6)
                    }
                }
                .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
            Text(item.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            Text(item.year.map(String.init) ?? " ")
                .font(.caption2)
                .foregroundStyle(Palette.tertiary)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// Оценка на постере. Высокая подсвечена цветом раздачи, чтобы хорошее
/// кино было видно издалека.
struct RatingBadge: View {
    let value: Double

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(value >= 7.5 ? Palette.accent : .white.opacity(0.8))
            Text(String(format: "%.1f", value))
                .font(.caption2.weight(.bold).monospacedDigit())
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: .capsule)
        .environment(\.colorScheme, .dark)
    }
}

/// Тонкая полоска просмотренного.
struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(Palette.accent)
                    .frame(width: proxy.size.width * max(0, min(1, fraction)))
                    .shadow(color: Palette.accent.opacity(0.6), radius: 4)
            }
        }
        .frame(height: 3)
    }
}
