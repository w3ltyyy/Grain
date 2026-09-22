import GrainCore

/// Переходы внутри стека навигации.
enum Route: Hashable {
    case sources(query: String)
    case preparation(TorrentCandidate)
}
