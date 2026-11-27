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
    /// Номера жанров TMDB. Основа вкусов в рекомендациях. В истории,
    /// записанной до их появления, их нет — поэтому необязательные.
    public let genreIDs: [Int]
    /// Сколько зрителей оценили. Нужно, чтобы 9,0 от десяти голосов не
    /// обгоняла 8,4 от двадцати тысяч. У старых записей — 0.
    public let voteCount: Int

    public var year: Int? { date.flatMap { Int($0.prefix(4)) } }

    public init(
        id: Int, kind: MediaKind, title: String, originalTitle: String,
        overview: String, posterPath: String?, backdropPath: String?,
        date: String?, voteAverage: Double, genreIDs: [Int] = [], voteCount: Int = 0
    ) {
        self.genreIDs = genreIDs
        self.voteCount = voteCount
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

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, originalTitle, overview, posterPath, backdropPath, date, voteAverage, genreIDs, voteCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        kind = try c.decode(MediaKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        originalTitle = try c.decode(String.self, forKey: .originalTitle)
        overview = try c.decode(String.self, forKey: .overview)
        posterPath = try c.decodeIfPresent(String.self, forKey: .posterPath)
        backdropPath = try c.decodeIfPresent(String.self, forKey: .backdropPath)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        voteAverage = try c.decode(Double.self, forKey: .voteAverage)
        genreIDs = try c.decodeIfPresent([Int].self, forKey: .genreIDs) ?? []
        voteCount = try c.decodeIfPresent(Int.self, forKey: .voteCount) ?? 0
    }

    /// Тот же тайтл с жанрами из подробной карточки.
    public func withGenres(_ ids: [Int]) -> MediaSummary {
        guard genreIDs.isEmpty, !ids.isEmpty else { return self }
        return MediaSummary(
            id: id, kind: kind, title: title, originalTitle: originalTitle, overview: overview,
            posterPath: posterPath, backdropPath: backdropPath, date: date,
            voteAverage: voteAverage, genreIDs: ids, voteCount: voteCount
        )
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
    /// Бюджет и сборы в долларах; 0 у TMDB — «неизвестно», здесь `nil`.
    public var budget: Int? = nil
    public var revenue: Int? = nil
    /// «Released», «Post Production», «In Production», «Planned»…
    public var status: String? = nil
    /// Кадры без надписей — для галереи.
    public var stills: [String] = []

    /// Окупаемость: сборы к бюджету, если известны оба.
    public var returnMultiple: Double? {
        guard let budget, let revenue, budget > 0, revenue > 0 else { return nil }
        return Double(revenue) / Double(budget)
    }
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
    /// Последняя вышедшая серия и ближайшая объявленная — для уведомлений.
    public var lastEpisode: EpisodeRef? = nil
    public var nextEpisode: EpisodeRef? = nil
    /// «Returning Series», «Ended», «Canceled», «In Production»…
    public var status: String? = nil
    public var stills: [String] = []

    /// Сериал ещё снимается или выходит.
    public var isOngoing: Bool {
        guard let status else { return nextEpisode != nil }
        return status == "Returning Series" || status == "In Production" || status == "Planned"
    }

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

    public init(seasonNumber: Int, episodes: [Episode]) {
        self.seasonNumber = seasonNumber
        self.episodes = episodes
    }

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

/// Где тайтл доступен легально.
public struct WatchProviders: Sendable, Hashable {
    public enum Access: Sendable, Hashable {
        case subscription, free, rent, buy
    }

    public struct Service: Sendable, Hashable, Identifiable {
        public let id: Int
        public let name: String
        public let logoPath: String?
        public let access: Access
    }

    /// Страница тайтла со ссылками на сервисы.
    public let link: URL?
    public let services: [Service]
}

/// Трейлер на YouTube.
public struct Trailer: Sendable, Hashable, Identifiable {
    public let key: String
    public let name: String
    public let language: String?

    public var id: String { key }
    public var watchURL: URL { URL(string: "https://www.youtube.com/watch?v=\(key)")! }
}

/// Актёр или режиссёр с фильмографией.
public struct PersonDetails: Sendable, Hashable {
    public let id: Int
    public let name: String
    public let biography: String
    public let profilePath: String?
    public let birthday: String?
    public let deathday: String?
    public let placeOfBirth: String?
    public let department: String?
    /// Самое заметное — по числу оценок, а не по дате: иначе наверху
    /// окажутся эпизодические роли в сериалах.
    public let knownFor: [MediaSummary]

    public var age: Int? {
        guard let birthday, let born = Int(birthday.prefix(4)) else { return nil }
        let end = deathday.flatMap { Int($0.prefix(4)) } ?? Calendar.current.component(.year, from: Date())
        return end - born
    }
}

/// Ссылка на серию без подробностей.
public struct EpisodeRef: Sendable, Hashable, Codable {
    public let seasonNumber: Int
    public let episodeNumber: Int
    public let name: String?
    public let airDate: String?

    public init(seasonNumber: Int, episodeNumber: Int, name: String?, airDate: String?) {
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.name = name
        self.airDate = airDate
    }

    /// «S2E6» — ключ, по которому видно, что вышло новое.
    public var code: String { "S\(seasonNumber)E\(episodeNumber)" }
}

/// Человек в выдаче поиска.
public struct PersonSummary: Sendable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    public let profilePath: String?
    public let department: String?
    /// Названия, по которым его знают: «Во все тяжкие, Бегущий человек».
    public let knownFor: [String]
    public let popularity: Double
}

/// Выдача поиска: тайтлы и люди.
public struct SearchResults: Sendable, Hashable {
    public var media: [MediaSummary]
    public var people: [PersonSummary]

    public init(media: [MediaSummary] = [], people: [PersonSummary] = []) {
        self.media = media
        self.people = people
    }

    public var isEmpty: Bool { media.isEmpty && people.isEmpty }
}
