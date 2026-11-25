import Foundation
import Synchronization

/// Возрастной порог каталога.
///
/// Пока порог задан, клиент отдаёт только то, что до него дозволено: каждый
/// тайтл из любой ленты, поиска или карточки сверяется с возрастным
/// рейтингом TMDB. Чего не узнать — того нет: рейтинга нет и фильм не
/// семейный, запрос не дошёл — тайтл не показывается.
public final class AgeGate: Sendable {

    /// Пороги, которые можно выбрать.
    public static let limits = [0, 6, 12, 16]

    private struct State {
        var limit: Int?
        /// Возраст по ключу `movie:27205`.
        var ages: [String: Int]
        var unsaved = 0
    }

    private let state: Mutex<State>
    private let storageKey: String?

    public init(storageKey: String? = "ageRatings") {
        self.storageKey = storageKey
        let stored = storageKey.flatMap { UserDefaults.standard.dictionary(forKey: $0) as? [String: Int] } ?? [:]
        state = Mutex(State(limit: nil, ages: stored))
    }

    /// До какого возраста можно. `nil` — без ограничений.
    public var limit: Int? {
        get { state.withLock { $0.limit } }
        set { state.withLock { $0.limit = newValue } }
    }

    static func key(_ item: MediaSummary) -> String { "\(item.kind.rawValue):\(item.id)" }

    func age(of item: MediaSummary) -> Int? { state.withLock { $0.ages[Self.key(item)] } }

    /// Что известно без запроса. `nil` — ещё не проверяли.
    public func known(_ item: MediaSummary) -> Bool? {
        state.withLock { state in
            guard let limit = state.limit else { return true }
            return state.ages[Self.key(item)].map { $0 <= limit }
        }
    }

    func remember(_ age: Int, for item: MediaSummary) {
        let dump: [String: Int]? = state.withLock { state in
            state.ages[Self.key(item)] = age
            state.unsaved += 1
            guard state.unsaved >= 20 else { return nil }
            state.unsaved = 0
            // Больше не бывает нужно, а файл настроек не резиновый.
            if state.ages.count > 4000 { state.ages = Dictionary(uniqueKeysWithValues: state.ages.prefix(3000).map { ($0.key, $0.value) }) }
            return state.ages
        }
        if let dump, let storageKey { UserDefaults.standard.set(dump, forKey: storageKey) }
    }

    // MARK: - Рейтинги

    /// Возраст по рейтингам стран: российский — первым, он точнее всего
    /// отвечает на вопрос «со скольких лет», потом остальные. `nil` — по
    /// рейтингам не понять.
    static func age(ratings: [String: [String]], genres: [Int]) -> Int? {
        for country in ["RU", "US", "GB", "DE", "FR", "NL", "ES"] {
            // Строже из нескольких: у проката и ТВ-версии они бывают разные.
            let ages = (ratings[country] ?? []).compactMap { age(rating: $0, country: country, genres: genres) }
            if let strictest = ages.max() { return strictest }
        }
        // У остальных стран буквы у каждой свои, а числа понятны.
        return ratings.values.joined().compactMap { number(in: $0) }.max()
    }

    private static func number(in rating: String) -> Int? {
        let digits = rating.drop { !$0.isNumber }.prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits).flatMap { (0...21).contains($0) ? $0 : nil }
    }

    static func age(rating raw: String, country: String, genres: [Int]) -> Int? {
        let rating = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard !rating.isEmpty else { return nil }
        if country == "US" {
            switch rating {
            case "G", "TV-Y", "TV-G": return 0
            case "TV-Y7": return 6
            // «С родителями» — и мультфильм Pixar, и страшилка: различает жанр.
            case "PG", "TV-PG": return isFamily(genres) && !isGrim(genres) ? 6 : 12
            case "PG-13": return isGrim(genres) ? 16 : 12
            case "TV-14": return 16
            case "R", "NC-17", "TV-MA": return 18
            default: return nil
            }
        }
        switch rating {
        case "U", "UC", "TP", "T", "AL", "A", "APTA", "INFANTIL": return country == "GB" && rating == "A" ? 6 : 0
        case "PG": return 6
        case "R18", "X": return 18
        default: break
        }
        let digits = rating.prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    /// Без рейтинга пропускается только детское и семейное. Семейная драма —
    /// нет: так подписаны и сериалы для взрослых.
    static func ageWithoutRating(genres: [Int]) -> Int {
        let suitable = genres.contains { [16, 10762].contains($0) } || !genres.contains(18)
        return isFamily(genres) && !isGrim(genres) && suitable ? 6 : 18
    }

    /// Семейное и детское. Мультипликация сама по себе — нет: у неё свои
    /// «Гриффины».
    private static func isFamily(_ genres: [Int]) -> Bool { genres.contains { [10751, 10762].contains($0) } }
    /// Ужасы, триллеры, криминал, война.
    private static func isGrim(_ genres: [Int]) -> Bool { genres.contains { [27, 53, 80, 10752, 10768].contains($0) } }

    // MARK: - Ленты под порог

    struct Request {
        var path: String
        var kind: MediaKind?
        var query: [URLQueryItem]
    }

    /// Ленты трендов и популярного почти целиком взрослые: после проверки от
    /// них осталось бы по два тайтла. Под порогом они заменяются подборками,
    /// где подходящее — с самого начала. Два запроса — фильмы и сериалы
    /// вперемешку.
    static func rewrite(_ path: String, kind: MediaKind?, query: [URLQueryItem], limit: Int, today: Date = Date()) -> [Request] {
        let page = query.filter { $0.name == "page" }
        func movies(_ extra: [String: String]) -> Request {
            var items = extra.map { URLQueryItem(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name }
            items += certification(limit)
            return Request(path: "discover/movie", kind: .movie, query: items + page)
        }
        func shows(_ extra: [String: String]) -> Request {
            var extra = extra
            // У сериалов TMDB по рейтингу не отбирает — только по жанру.
            if limit <= 6 { extra["with_genres"] = "10762|10751" } else if limit <= 12 { extra["with_genres"] = "10762|10751|16|10765" }
            let items = extra.map { URLQueryItem(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name }
            return Request(path: "discover/tv", kind: .tv, query: items + page)
        }
        let popular = ["sort_by": "popularity.desc", "vote_count.gte": "100"]
        switch path {
        case "trending/all/week": return [movies(popular), shows(["sort_by": "popularity.desc", "vote_count.gte": "50"])]
        case "trending/all/day":
            let recent = day(today.addingTimeInterval(-4 * 365 * 86_400))
            return [movies(["sort_by": "popularity.desc", "vote_count.gte": "50", "primary_release_date.gte": recent]),
                    shows(["sort_by": "popularity.desc", "vote_count.gte": "20", "first_air_date.gte": recent])]
        case "movie/popular": return [movies(popular)]
        case "movie/top_rated": return [movies(["sort_by": "vote_average.desc", "vote_count.gte": "500"])]
        case "movie/now_playing":
            return [movies(["sort_by": "popularity.desc", "primary_release_date.gte": day(today.addingTimeInterval(-120 * 86_400)),
                            "primary_release_date.lte": day(today)])]
        case "tv/popular": return [shows(["sort_by": "popularity.desc", "vote_count.gte": "50"])]
        case "tv/top_rated": return [shows(["sort_by": "vote_average.desc", "vote_count.gte": "150"])]
        case "tv/on_the_air":
            return [shows(["sort_by": "popularity.desc", "air_date.gte": day(today.addingTimeInterval(-7 * 86_400)),
                           "air_date.lte": day(today.addingTimeInterval(7 * 86_400))])]
        case "discover/movie":
            return [Request(path: path, kind: kind, query: query + certification(limit))]
        default:
            return [Request(path: path, kind: kind, query: query)]
        }
    }

    /// Нижняя граница — `G`: без неё подборка TMDB начинается с фильмов без
    /// рейтинга, а среди них бывает что угодно.
    private static func certification(_ limit: Int) -> [URLQueryItem] {
        let top = switch limit {
        case ..<6: "G"
        case ..<12: "PG"
        case ..<16: "PG-13"
        default: "R"
        }
        return [
            URLQueryItem(name: "certification_country", value: "US"),
            URLQueryItem(name: "certification.gte", value: "G"),
            URLQueryItem(name: "certification.lte", value: top),
        ]
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }

    /// Списки вперемешку, без повторов.
    static func interleave(_ lists: [[MediaSummary]]) -> [MediaSummary] {
        var seen: Set<String> = []
        var result: [MediaSummary] = []
        for index in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count && seen.insert(key(list[index])).inserted { result.append(list[index]) }
        }
        return result
    }
}

extension TMDBClient {
    /// Можно ли это при нынешнем пороге.
    public func allows(_ item: MediaSummary) async -> Bool {
        guard let limit = age.limit else { return true }
        return await resolveAge(item).map { $0 <= limit } ?? false
    }

    /// Только дозволенное, в том же порядке.
    public func allowed(_ items: [MediaSummary]) async -> [MediaSummary] {
        guard age.limit != nil else { return items }
        let unknown = items.filter { age.age(of: $0) == nil }
        // Не больше восьми запросов разом: лент на главной — восемь.
        await withTaskGroup(of: Void.self) { group in
            var queue = unknown.makeIterator()
            for _ in 0..<8 {
                guard let next = queue.next() else { break }
                group.addTask { _ = await resolveAge(next) }
            }
            while await group.next() != nil {
                if let next = queue.next() { group.addTask { _ = await resolveAge(next) } }
            }
        }
        return items.filter { age.known($0) == true }
    }

    /// Возраст тайтла. `nil` — узнать не удалось.
    private func resolveAge(_ item: MediaSummary) async -> Int? {
        if let known = age.age(of: item) { return known }
        guard let ratings = try? await certifications(item) else { return nil }
        var genres = item.genreIDs
        if genres.isEmpty { genres = await self.genres(of: item) }
        let found = AgeGate.age(ratings: ratings, genres: genres) ?? AgeGate.ageWithoutRating(genres: genres)
        age.remember(found, for: item)
        return found
    }

    private func certifications(_ item: MediaSummary) async throws -> [String: [String]] {
        switch item.kind {
        case .movie:
            let raw: RawReleaseDates = try await get("movie/\(item.id)/release_dates")
            return Dictionary(raw.results.map { ($0.iso31661, $0.releaseDates.compactMap(\.certification)) }, uniquingKeysWith: +)
        case .tv:
            let raw: RawContentRatings = try await get("tv/\(item.id)/content_ratings")
            return Dictionary(raw.results.map { ($0.iso31661, [$0.rating].compactMap { $0 }) }, uniquingKeysWith: +)
        }
    }

    private func genres(of item: MediaSummary) async -> [Int] {
        struct Reply: Decodable { struct Genre: Decodable { let id: Int }; let genres: [Genre]? }
        let reply: Reply? = try? await get("\(item.kind == .movie ? "movie" : "tv")/\(item.id)")
        return reply?.genres?.map(\.id) ?? []
    }
}

struct RawReleaseDates: Decodable {
    struct Country: Decodable {
        struct Release: Decodable { let certification: String? }
        let iso31661: String
        let releaseDates: [Release]
    }
    let results: [Country]
}

struct RawContentRatings: Decodable {
    struct Country: Decodable {
        let iso31661: String
        let rating: String?
    }
    let results: [Country]
}
