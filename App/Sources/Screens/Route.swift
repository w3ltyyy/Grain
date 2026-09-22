import GrainCore
import GrainMetadata

/// Какую серию смотреть. Для фильма не задаётся.
struct EpisodeTarget: Hashable {
    let season: Int
    let episode: Int
}

/// Переходы внутри стека навигации.
enum Route: Hashable {
    case title(MediaSummary)
    /// Раздача, серия и перевод, выбранный в листе.
    case preparation(TorrentCandidate, EpisodeTarget?, voice: String?)
}
