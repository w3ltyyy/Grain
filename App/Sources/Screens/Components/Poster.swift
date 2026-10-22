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
        VStack(alignment: .leading, spacing: 8) {
            PosterArt(item: item, images: images)
                .frame(width: width, height: width * 1.5)
                .hoverLift()
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.cardTitle)
                    .lineLimit(1)
                Text(caption ?? MediaLabel.meta(item))
                    .font(.cardMeta)
                    .foregroundStyle(Palette.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

/// Сам постер: картинка, рамка, оценка. Размер задаёт тот, кто вставляет.
struct PosterArt: View {
    let item: MediaSummary
    let images: TMDBImages

    var body: some View {
        CatalogImage(url: images.url(item.posterPath, .poster))
            .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(Palette.hairline)
            }
            .overlay(alignment: .bottomLeading) {
                if item.voteAverage > 0 {
                    RatingBadge(value: item.voteAverage).padding(7)
                }
            }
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
