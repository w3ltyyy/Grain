import Foundation

/// Подборка по условиям: жанры, годы, рейтинг, страна, порядок.
///
/// Номера жанров у фильмов и сериалов в TMDB разные, поэтому жанр задаётся
/// парой. Жанра без пары (ужасов у сериалов нет) для этого вида просто нет
/// в запросе — а если нет ни одного, вид не запрашивается вовсе.
public struct DiscoverFilter: Sendable, Hashable, Codable {

    public struct Genre: Sendable, Hashable, Codable {
        public let movie: Int?
        public let show: Int?

        public init(movie: Int?, show: Int?) {
            self.movie = movie
            self.show = show
        }
    }

    public enum Sort: String, Sendable, Hashable, Codable, CaseIterable {
        case popular, rating, newest
    }

    public var genres: [Genre] = []
    /// Годы выхода, включительно.
    public var years: ClosedRange<Int>?
    /// Средняя оценка не ниже.
    public var minRating: Double?
    /// Страна производства, ISO 3166-1: `RU`, `KR`.
    public var country: String?
    public var sort: Sort = .popular
    /// Сколько оценок нужно, чтобы попасть в подборку. Без порога
    /// сортировка по рейтингу поднимает фильмы с тремя оценками по 10.
    public var minVotes: Int?

    public init(
        genres: [Genre] = [], years: ClosedRange<Int>? = nil, minRating: Double? = nil,
        country: String? = nil, sort: Sort = .popular, minVotes: Int? = nil
    ) {
        self.genres = genres
        self.years = years
        self.minRating = minRating
        self.country = country
        self.sort = sort
        self.minVotes = minVotes
    }

    /// Ничего не выбрано — подборка не нужна, хватает лент главной.
    public var isEmpty: Bool {
        genres.isEmpty && years == nil && minRating == nil && country == nil && sort == .popular
    }

    /// Есть ли что искать среди этого вида.
    public func applies(to kind: MediaKind) -> Bool {
        genres.isEmpty || !ids(for: kind).isEmpty
    }

    func ids(for kind: MediaKind) -> [Int] {
        genres.compactMap { kind == .movie ? $0.movie : $0.show }
    }

    /// Параметры запроса `discover/movie` или `discover/tv`.
    public func query(for kind: MediaKind, page: Int = 1) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        let genreIDs = Array(Set(ids(for: kind))).sorted()
        // Через «|» — любой из жанров: «комедии или мелодрамы», а не
        // редкое пересечение обоих.
        if !genreIDs.isEmpty {
            items.append(URLQueryItem(name: "with_genres", value: genreIDs.map(String.init).joined(separator: "|")))
        }
        let dateKey = kind == .movie ? "primary_release_date" : "first_air_date"
        if let years {
            items.append(URLQueryItem(name: "\(dateKey).gte", value: "\(years.lowerBound)-01-01"))
        }
        // Свежие — только уже вышедшее: иначе наверху анонсы без оценок.
        var latest = years.map { "\($0.upperBound)-12-31" }
        if sort == .newest {
            let today = Self.day.string(from: Date())
            latest = min(latest ?? today, today)
        }
        if let latest {
            items.append(URLQueryItem(name: "\(dateKey).lte", value: latest))
        }
        if let minRating {
            items.append(URLQueryItem(name: "vote_average.gte", value: String(format: "%.1f", minRating)))
        }
        if let country {
            items.append(URLQueryItem(name: "with_origin_country", value: country))
        }
        let sortValue: String
        switch sort {
        case .popular: sortValue = "popularity.desc"
        case .rating: sortValue = "vote_average.desc"
        case .newest: sortValue = "\(dateKey).desc"
        }
        items.append(URLQueryItem(name: "sort_by", value: sortValue))
        items.append(URLQueryItem(name: "vote_count.gte", value: String(votesThreshold)))
        items.append(URLQueryItem(name: "page", value: String(page)))
        return items
    }

    /// Порог оценок: для рейтинга — строже, для небольших стран — мягче.
    var votesThreshold: Int {
        if let minVotes { return minVotes }
        let base = sort == .rating ? 500 : sort == .newest ? 30 : 100
        return country == nil ? base : base / 4
    }

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

extension TMDBClient {
    /// Подборка одного вида по условиям.
    public func discover(_ kind: MediaKind, filter: DiscoverFilter, page: Int = 1) async throws -> [MediaSummary] {
        guard filter.applies(to: kind) else { return [] }
        return try await discoverList(kind: kind, query: filter.query(for: kind, page: page))
    }
}
