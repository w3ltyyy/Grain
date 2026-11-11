import Foundation
import GrainCore
import GrainMetadata

/// Сколько просмотрено конкретного фильма или серии.
public struct WatchProgress: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    /// Тайтл целиком: `tv:1396` — у всех серий сериала общий.
    public let titleKey: String
    /// Карточка каталога. Нет у магнита, открытого из браузера.
    public var item: MediaSummary?
    public var title: String
    public var season: Int?
    public var episode: Int?
    public var position: TimeInterval
    public var duration: TimeInterval
    public var updatedAt: Date
    /// Та самая раздача: другой рип может отличаться монтажом, и
    /// сохранённая позиция на нём промахнётся.
    public var candidate: TorrentCandidate
    public var voice: String?

    public init(
        titleKey: String, item: MediaSummary?, title: String,
        season: Int?, episode: Int?, position: TimeInterval, duration: TimeInterval,
        updatedAt: Date = Date(), candidate: TorrentCandidate, voice: String?
    ) {
        self.id = Self.id(titleKey: titleKey, season: season, episode: episode)
        self.titleKey = titleKey
        self.item = item
        self.title = title
        self.season = season
        self.episode = episode
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
        self.candidate = candidate
        self.voice = voice
    }

    public static func id(titleKey: String, season: Int?, episode: Int?) -> String {
        guard let season, let episode else { return titleKey }
        return "\(titleKey):s\(season)e\(episode)"
    }

    public var fraction: Double {
        duration > 0 ? min(1, position / duration) : 0
    }

    public var remaining: TimeInterval { max(0, duration - position) }

    /// Досмотрено. Финальные титры досматривают редко, поэтому хватает
    /// 92% или последних двух минут.
    public var isFinished: Bool {
        duration > 0 && (fraction >= 0.92 || remaining < 120)
    }

    /// С какого места продолжить. Первые полминуты — это ещё «только
    /// начал», и прыгать туда незачем; досмотренное начинается сначала.
    public var resumePosition: TimeInterval? {
        guard !isFinished, position >= 30 else { return nil }
        // Пара секунд назад, чтобы не начинать посреди фразы.
        return max(0, position - 3)
    }

    public var isSeries: Bool { season != nil && episode != nil }
}

/// Что показать в ленте «Продолжить просмотр».
public enum ContinueItem: Sendable, Hashable, Identifiable {
    /// Недосмотренный фильм или серия.
    case resume(WatchProgress)
    /// Серия досмотрена — предлагается следующая.
    case next(after: WatchProgress, season: Int, episode: Int)

    public var id: String {
        switch self {
        case .resume(let progress): "resume:\(progress.id)"
        case .next(let progress, let season, let episode): "next:\(progress.titleKey):s\(season)e\(episode)"
        }
    }

    public var progress: WatchProgress {
        switch self {
        case .resume(let progress), .next(let progress, _, _): progress
        }
    }
}

/// История просмотра.
public struct WatchHistory: Sendable, Codable {
    public private(set) var entries: [String: WatchProgress] = [:]

    /// Сколько записей хранить. Старые вытесняются: история нужна для
    /// «продолжить», а не для архива.
    public static let limit = 300

    public init() {}

    public mutating func record(_ progress: WatchProgress) {
        entries[progress.id] = progress
        if entries.count > Self.limit {
            let oldest = entries.values.sorted { $0.updatedAt < $1.updatedAt }
                .prefix(entries.count - Self.limit)
            for entry in oldest { entries[entry.id] = nil }
        }
    }

    public mutating func remove(titleKey: String) {
        entries = entries.filter { $0.value.titleKey != titleKey }
    }

    /// Сливает историю с другого устройства: по каждой серии или фильму
    /// остаётся более свежая запись. `removed` — что и когда удаляли из
    /// истории: удалённое раньше последнего просмотра возвращается,
    /// просмотренное до удаления — нет.
    public mutating func merge(_ other: WatchHistory, removed: [String: Date]) {
        for (id, theirs) in other.entries {
            if let gone = removed[theirs.titleKey], gone >= theirs.updatedAt { continue }
            if let mine = entries[id], mine.updatedAt >= theirs.updatedAt { continue }
            entries[id] = theirs
        }
        entries = entries.filter { _, entry in
            guard let gone = removed[entry.titleKey] else { return true }
            return entry.updatedAt > gone
        }
        if entries.count > Self.limit {
            let oldest = entries.values.sorted { $0.updatedAt < $1.updatedAt }.prefix(entries.count - Self.limit)
            for entry in oldest { entries[entry.id] = nil }
        }
    }

    public func progress(titleKey: String, season: Int? = nil, episode: Int? = nil) -> WatchProgress? {
        entries[WatchProgress.id(titleKey: titleKey, season: season, episode: episode)]
    }

    /// По записи на тайтл — последней, свежие первыми. Для истории в профиле.
    public var recentTitles: [WatchProgress] {
        Dictionary(grouping: entries.values, by: \.titleKey)
            .compactMap { $0.value.max { $0.updatedAt < $1.updatedAt } }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Последний тайтл из каталога — от него строятся рекомендации.
    public var latestItem: MediaSummary? {
        recentTitles.lazy.compactMap(\.item).first
    }

    /// Сколько всего просмотрено, секунды.
    public var totalWatched: TimeInterval {
        entries.values.reduce(0) { $0 + min($1.position, $1.duration) }
    }

    /// Сколько фильмов и серий досмотрено.
    public var finishedCount: (movies: Int, episodes: Int) {
        let finished = entries.values.filter(\.isFinished)
        return (finished.filter { $0.episode == nil }.count, finished.filter { $0.episode != nil }.count)
    }

    /// Последнее, что смотрели в этом тайтле.
    public func latest(titleKey: String) -> WatchProgress? {
        entries.values.filter { $0.titleKey == titleKey }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Лента «Продолжить просмотр»: по одной строке на тайтл, свежие
    /// первыми. Досмотренный фильм из неё уходит, досмотренная серия
    /// превращается в предложение следующей.
    public func continueWatching(limit: Int = 20) -> [ContinueItem] {
        let latestPerTitle = Dictionary(grouping: entries.values, by: \.titleKey)
            .compactMap { $0.value.max { $0.updatedAt < $1.updatedAt } }
            .sorted { $0.updatedAt > $1.updatedAt }

        return latestPerTitle.compactMap { progress -> ContinueItem? in
            if !progress.isFinished {
                return progress.position >= 30 ? .resume(progress) : nil
            }
            guard let season = progress.season, let episode = progress.episode else { return nil }
            return .next(after: progress, season: season, episode: episode + 1)
        }
        .prefix(limit)
        .map { $0 }
    }
}

/// Следующая серия с учётом конца сезона.
///
/// Предложение «S1E8» строится без знания длины сезона; когда каталог её
/// сообщает, несуществующая серия превращается в первую серию следующего
/// сезона, а после последнего сезона предлагать нечего.
public func nextEpisode(
    season: Int, episode: Int,
    episodesInSeason: Int?, lastSeason: Int?
) -> (season: Int, episode: Int)? {
    if let count = episodesInSeason, episode > count {
        if let lastSeason, season >= lastSeason { return nil }
        return (season + 1, 1)
    }
    return (season, episode)
}
