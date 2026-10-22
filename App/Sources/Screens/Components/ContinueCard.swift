import SwiftUI
import GrainLibrary
import GrainMetadata

/// Карточка в ленте «Продолжить просмотр»: кадр с полоской
/// просмотренного, под ним — название и сколько осталось.
struct ContinueCard: View {
    let item: ContinueItem
    let images: TMDBImages

    private var progress: WatchProgress { item.progress }

    var body: some View {
        GBackdropCard(
            image: images.url(progress.item?.backdropPath ?? progress.item?.posterPath, .backdrop),
            title: progress.item?.title ?? progress.title,
            subtitle: subtitle,
            progress: isResume ? progress.fraction : nil,
            badge: isResume ? nil : "Новая серия"
        )
    }

    private var isResume: Bool {
        if case .resume = item { return true }
        return false
    }

    private var subtitle: String {
        switch item {
        case .resume(let progress):
            let left = Int(progress.remaining / 60)
            let remaining = left >= 60 ? "\(left / 60) ч \(left % 60) мин" : "\(max(1, left)) мин"
            if let season = progress.season, let episode = progress.episode {
                return "S\(season) · E\(episode) · осталось \(remaining)"
            }
            return "Осталось \(remaining)"
        case .next(_, let season, let episode):
            return "Сезон \(season), серия \(episode)"
        }
    }
}
