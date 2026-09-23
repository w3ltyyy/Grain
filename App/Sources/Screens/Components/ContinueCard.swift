import SwiftUI
import GrainLibrary
import GrainMetadata

/// Карточка в ленте «Продолжить просмотр»: кадр, поверх — название
/// и сколько осталось, снизу — полоска просмотренного.
struct ContinueCard: View {
    let item: ContinueItem
    let images: TMDBImages

    private var progress: WatchProgress { item.progress }
    private let size = CGSize(width: 260, height: 146)

    var body: some View {
        CatalogImage(url: images.url(progress.item?.backdropPath ?? progress.item?.posterPath, .backdrop))
            .frame(width: size.width, height: size.height)
            .overlay {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.2), .black.opacity(0.85)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Palette.onAccent)
                            .frame(width: 32, height: 32)
                            .background(Palette.accent, in: .circle)
                            .shadow(color: Palette.accent.opacity(0.5), radius: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(progress.item?.title ?? progress.title)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                    if case .resume = item {
                        ProgressBar(fraction: progress.fraction)
                    }
                }
                .foregroundStyle(.white)
                .padding(12)
            }
            .overlay(alignment: .topTrailing) {
                if case .next = item {
                    Text("НОВАЯ СЕРИЯ")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.8)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: .capsule)
                        .environment(\.colorScheme, .dark)
                        .padding(8)
                }
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.08))
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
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
            return "Сезон \(season), серия \(episode)"
        }
    }
}
