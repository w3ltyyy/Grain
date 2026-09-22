import SwiftUI
import GrainLibrary
import GrainMetadata

/// Карточка в ленте «Продолжить просмотр».
struct ContinueCard: View {
    let item: ContinueItem
    let images: TMDBImages

    private var progress: WatchProgress { item.progress }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CatalogImage(url: images.url(progress.item?.backdropPath ?? progress.item?.posterPath, .backdrop))
                .frame(width: 220, height: 124)
                .clipShape(.rect(cornerRadius: 10))
                .overlay(alignment: .bottom) {
                    if case .resume = item {
                        ProgressBar(fraction: progress.fraction)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 7)
                    }
                }
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.ultraThinMaterial, in: .circle)
                }

            Text(progress.item?.title ?? progress.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(Palette.tertiary)
                .lineLimit(1)
        }
        .frame(width: 220, alignment: .leading)
    }

    private var subtitle: String {
        switch item {
        case .resume(let progress):
            let left = Int(progress.remaining / 60)
            let remaining = left >= 60 ? "\(left / 60) ч \(left % 60) мин" : "\(max(1, left)) мин"
            if let season = progress.season, let episode = progress.episode {
                return "S\(season)E\(episode) · осталось \(remaining)"
            }
            return "Осталось \(remaining)"
        case .next(_, let season, let episode):
            return "Следующая: S\(season)E\(episode)"
        }
    }
}
