import Foundation

/// Подборки главной, которые можно открыть целиком: у каждой свой адрес
/// в TMDB и, кроме трендов, один вид.
public enum CatalogFeed: String, Sendable, Hashable, Codable, CaseIterable {
    case trendingWeek, trendingDay
    case popularMovies, popularShows
    case topMovies, topShows
    case nowPlaying, airing

    public var title: String {
        switch self {
        case .trendingWeek: String(localized: "Тренды недели")
        case .trendingDay: String(localized: "Топ сегодня")
        case .popularMovies: String(localized: "Популярные фильмы")
        case .popularShows: String(localized: "Популярные сериалы")
        case .topMovies: String(localized: "Лучшие фильмы всех времён")
        case .topShows: String(localized: "Лучшие сериалы")
        case .nowPlaying: String(localized: "Сейчас в кино")
        case .airing: String(localized: "Сейчас выходят")
        }
    }

    var path: String {
        switch self {
        case .trendingWeek: "trending/all/week"
        case .trendingDay: "trending/all/day"
        case .popularMovies: "movie/popular"
        case .popularShows: "tv/popular"
        case .topMovies: "movie/top_rated"
        case .topShows: "tv/top_rated"
        case .nowPlaying: "movie/now_playing"
        case .airing: "tv/on_the_air"
        }
    }

    public var kind: MediaKind? {
        switch self {
        case .trendingWeek, .trendingDay: nil
        case .popularMovies, .topMovies, .nowPlaying: .movie
        case .popularShows, .topShows, .airing: .tv
        }
    }
}
