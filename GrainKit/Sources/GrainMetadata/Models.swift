import Foundation

public enum MediaKind: String, Sendable, Codable, Hashable {
    case movie, tv
}

/// Фильм или сериал в списках: лента, поиск, похожие.
public struct MediaSummary: Sendable, Hashable, Identifiable, Codable {
    public let id: Int
    public let kind: MediaKind
    public let title: String
    public let originalTitle: String
    public let overview: String
    public let posterPath: String?
    public let backdropPath: String?
    /// Дата выхода фильма или первого эпизода. У TMDB бывает пустой строкой.
    public let date: String?
    public let voteAverage: Double

    public var year: Int? { date.flatMap { Int($0.prefix(4)) } }

    public init(
        id: Int, kind: MediaKind, title: String, originalTitle: String,
        overview: String, posterPath: String?, backdropPath: String?,
        date: String?, voteAverage: Double
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.originalTitle = originalTitle
        self.overview = overview
        self.posterPath = posterPath
        self.backdropPath = backdropPath
        self.date = date
        self.voteAverage = voteAverage
    }
}

public struct Genre: Sendable, Hashable, Codable, Identifiable {
    public let id: Int
    public let name: String
}

public struct CastMember: Sendable, Hashable, Codable, Identifiable {
    public let id: Int
    public let name: String
    public let character: String?
    public let profilePath: String?
}

public struct MovieDetails: Sendable, Hashable {
    public let summary: MediaSummary
    public let tagline: String?
    public let runtime: Int?
    public let genres: [Genre]
    public let imdbID: String?
    public let cast: [CastMember]
}

public struct SeasonSummary: Sendable, Hashable, Codable, Identifiable {
    public let seasonNumber: Int
    public let name: String
    public let episodeCount: Int
    public let posterPath: String?
    public let airDate: String?

    public var id: Int { seasonNumber }
    /// Нулевой сезон у TMDB — спецвыпуски, а не сезон.
    public var isSpecials: Bool { seasonNumber == 0 }
}

public struct ShowDetails: Sendable, Hashable {
    public let summary: MediaSummary
    public let genres: [Genre]
    public let imdbID: String?
    public let seasons: [SeasonSummary]
    public let numberOfEpisodes: Int?
    public let cast: [CastMember]

    public var regularSeasons: [SeasonSummary] { seasons.filter { !$0.isSpecials } }
}

public struct Episode: Sendable, Hashable, Codable, Identifiable {
    public let id: Int
    public let seasonNumber: Int
    public let episodeNumber: Int
    public let name: String
    public let overview: String
    public let runtime: Int?
    public let stillPath: String?
    public let airDate: String?
}

public struct SeasonDetails: Sendable, Hashable {
    public let seasonNumber: Int
    public let episodes: [Episode]

    /// Типичная длительность серии.
    ///
    /// Поле `episode_run_time` у сериала TMDB больше не заполняет — у
    /// «Во все тяжкие» оно пустое, — поэтому хронометраж берётся из
    /// самих серий. Медиана, а не среднее: пилот и финал обычно длиннее.
    public var typicalRuntime: Int? {
        let values = episodes.compactMap(\.runtime).filter { $0 > 0 }.sorted()
        guard !values.isEmpty else { return nil }
        return values[values.count / 2]
    }
}
