import GrainCore
import GrainMetadata

/// Какую серию смотреть. Для фильма не задаётся.
struct EpisodeTarget: Hashable {
    let season: Int
    let episode: Int
}

/// Что именно запускается: тайтл, раздача, серия и выбранный перевод.
struct WatchSession: Hashable {
    /// Карточка каталога. Нет у магнита, открытого из браузера.
    var item: MediaSummary?
    var candidate: TorrentCandidate
    var target: EpisodeTarget? = nil
    /// Перевод из листа «Как смотреть» — плеер включит эту дорожку.
    var voice: String? = nil
    /// Запасные раздачи того же качества и перевода: подготовка открывает
    /// их вместе с основной и берёт ту, что оживёт первой.
    var alternates: [TorrentCandidate] = []

    /// Ключ тайтла в истории просмотра.
    var titleKey: String {
        item.map { "\($0.kind.rawValue):\($0.id)" } ?? "magnet:\(candidate.infoHash.value)"
    }
}

/// Переходы внутри стека навигации.
enum Route: Hashable {
    /// Карточка. С `autoplay` сразу запускает эту серию — так открывается
    /// следующая серия из ленты «Продолжить». `zoom` — постер, из которого
    /// карточка вырастает при переходе.
    case title(MediaSummary, autoplay: EpisodeTarget? = nil, zoom: String? = nil)
    case preparation(WatchSession)
    /// Подборка по жанру — номер в ``GenreChoice/all``.
    case genre(Int)
    /// Актёр или режиссёр.
    case person(Int)
    case settings
}
