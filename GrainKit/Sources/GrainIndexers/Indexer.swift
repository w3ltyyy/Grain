import Foundation
import GrainCore

public enum MediaType: String, Sendable, Codable, Hashable {
    case movie, series
}

/// Запрос к индексатору.
///
/// Внешние идентификаторы важнее названия: JacRed резолвит `tt…`, `kp…`
/// и `tmdb…` во внутренний точный поиск, и это снимает всю возню с
/// транслитерациями, альтернативными названиями и годами.
public struct IndexerQuery: Sendable, Hashable {
    public var imdbID: String?
    public var tmdbID: Int?
    public var kinopoiskID: Int?
    public var title: String
    public var originalTitle: String?
    public var year: Int?
    public var season: Int?
    public var mediaType: MediaType

    /// Хронометраж из TMDB. Без него разрешение не восстановить у 41%
    /// раздач — в заголовке его просто нет.
    public var runtimeMinutes: Int?
    /// Сколько серий в сезоне, чтобы поделить размер пака.
    public var episodesInSeason: Int?

    public init(
        imdbID: String? = nil,
        tmdbID: Int? = nil,
        kinopoiskID: Int? = nil,
        title: String,
        originalTitle: String? = nil,
        year: Int? = nil,
        season: Int? = nil,
        mediaType: MediaType = .movie,
        runtimeMinutes: Int? = nil,
        episodesInSeason: Int? = nil
    ) {
        self.imdbID = imdbID
        self.tmdbID = tmdbID
        self.kinopoiskID = kinopoiskID
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.season = season
        self.mediaType = mediaType
        self.runtimeMinutes = runtimeMinutes
        self.episodesInSeason = episodesInSeason
    }
}

public enum IndexerError: Error, Sendable, Equatable {
    case unreachable(String)
    case unauthorized
    case badResponse(status: Int)
    case decoding(String)
    /// Пользователь ещё не добавил ни одного источника.
    case noSources

    /// Текст для пользователя. «Индексатор недоступен» и «ничего не
    /// найдено» — разные ситуации, и показывать их одинаково нельзя.
    public var message: String {
        switch self {
        case .unreachable(let reason):
            reason.isEmpty ? String(localized: "Источник не отвечает") : String(localized: "Источник не отвечает: \(reason)")
        case .unauthorized: String(localized: "Источник не принял ключ доступа")
        case .badResponse(let status): String(localized: "Источник ответил ошибкой \(status)")
        case .decoding: String(localized: "Источник вернул ответ в неизвестном формате")
        case .noSources: String(localized: "Источники не добавлены")
        }
    }
}

public struct IndexerHealth: Sendable, Hashable {
    public let isReachable: Bool
    public let requiresAPIKey: Bool
    public let version: String?
    public let databaseUpdatedAt: String?
}

public protocol Indexer: Sendable {
    var id: String { get }
    var displayName: String { get }
    func search(_ query: IndexerQuery) async throws -> [TorrentCandidate]
    func health() async -> IndexerHealth
    /// Один поисковый запрос — для замера, как быстро источник отвечает.
    func ping() async throws
}
