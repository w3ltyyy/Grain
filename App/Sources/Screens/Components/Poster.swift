import SwiftUI
import GrainMetadata

/// Картинка каталога с заглушкой на время загрузки и при отсутствии.
struct CatalogImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: contentMode)
            default:
                Rectangle().fill(Palette.raised)
            }
        }
    }
}

/// Постер в ленте: картинка, название, год.
struct PosterCard: View {
    let item: MediaSummary
    let images: TMDBImages
    var width: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CatalogImage(url: images.url(item.posterPath, .poster))
                .frame(width: width, height: width * 1.5)
                .clipShape(.rect(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    if item.voteAverage > 0 {
                        Text(String(format: "%.1f", item.voteAverage))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: .capsule)
                            .padding(6)
                    }
                }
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
