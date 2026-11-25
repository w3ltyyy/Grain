import SwiftUI
import GrainLibrary
import GrainMetadata

/// Круглая кнопка в углу кадра: открыть карточку фильма, а не продолжить.
struct CardInfoBadge: View {
    var body: some View {
        Image(systemName: "info")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(.black.opacity(0.5), in: .circle)
            .padding(8)
            .contentShape(.circle)
    }
}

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
            badge: isResume ? nil : String(localized: "Новая серия")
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
            let remaining = left >= 60 ? String(localized: "\(left / 60) ч \(left % 60) мин") : String(localized: "\(max(1, left)) мин")
            if let season = progress.season, let episode = progress.episode {
                return String(localized: "S\(season) · E\(episode) · осталось \(remaining)")
            }
            return String(localized: "Осталось \(remaining)")
        case .next(_, let season, let episode):
            return String(localized: "Сезон \(season), серия \(episode)")
        }
    }
}
