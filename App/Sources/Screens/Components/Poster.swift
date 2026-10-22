import SwiftUI
import GrainMetadata

/// Картинка каталога — общая из GrainUI, со своей сессией приложения.
typealias CatalogImage = RemoteImage

/// Постер в ленте: картинка с тонкой рамкой и оценкой в углу, под ней —
/// название и «2024 · Фантастика». На Mac приподнимается под курсором.
struct PosterCard: View {
    let item: MediaSummary
    let images: TMDBImages
    var width: CGFloat = Metrics.posterWidth
    /// Подпись под постером. Без неё — год и жанр.
    var caption: String? = nil

    var body: some View {
        GPosterCard(image: images.url(item.posterPath, .poster), title: item.title,
                    subtitle: caption ?? MediaLabel.meta(item), rating: item.voteAverage, width: width)
    }
}

/// Сам постер: картинка, рамка, оценка. Размер задаёт тот, кто вставляет.
struct PosterArt: View {
    let item: MediaSummary
    let images: TMDBImages

    var body: some View {
        GPosterArt(image: images.url(item.posterPath, .poster), rating: item.voteAverage)
    }
}

/// Оценка на постере.
struct RatingBadge: View {
    let value: Double
    var body: some View { GRatingBadge(value) }
}

/// Тонкая полоска просмотренного.
struct ProgressBar: View {
    let fraction: Double
    var body: some View { GProgressBar(fraction, track: .white.opacity(0.22)) }
}
