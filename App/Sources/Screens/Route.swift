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
    /// Тот же перевод в другом качестве — на случай, если раздача
    /// застрянет посреди просмотра, а запасных того же качества нет.
    var reserves: [TorrentCandidate] = []
    /// Хронометраж в минутах — из него и размера файла выводится битрейт,
    /// а из битрейта — сколько набрать перед стартом.
    var runtime: Int? = nil

    /// Куда переключиться, если эта раздача застрянет: сначала то же
    /// качество, потом другое.
    var spares: [TorrentCandidate] {
        var seen: Set<String> = [candidate.infoHash.value]
        return (alternates + reserves).filter { seen.insert($0.infoHash.value).inserted }
    }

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
    /// Лента с главной целиком — «Все» у заголовка.
    case feed(CatalogFeed)
    /// Актёр или режиссёр.
    case person(Int)
    case settings
}
