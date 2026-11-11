import Foundation

/// Рейтинги Кинопоиска и IMDb — рядом с оценкой TMDB.
///
/// Без ключей: номер фильма на Кинопоиске берётся из Wikidata по номеру
/// IMDb, а сами оценки — из открытого `rating.kinopoisk.ru/<номер>.xml`,
/// который отдаёт и Кинопоиск, и IMDb разом. Номер не меняется и
/// запоминается навсегда, оценки — на сутки.
public actor ExternalRatings {
    /// Приложение подставляет свою сетевую сессию при запуске.
    nonisolated(unsafe) public static var shared = ExternalRatings()

    public struct Ratings: Codable, Sendable, Hashable {
        public let kinopoisk: Double?
        public let kinopoiskVotes: Int?
        public let imdb: Double?
        public let imdbVotes: Int?
        public let fetchedAt: Date

        public var isEmpty: Bool { kinopoisk == nil && imdb == nil }
    }

    private let session: URLSession
    private var kinopoiskIDs: [String: Int?]
    private var cache: [String: Ratings]
    private static let idsKey = "ratings.kinopoiskIDs"
    private static let cacheKey = "ratings.cache"

    public init(session: URLSession = .shared) {
        self.session = session
        let defaults = UserDefaults.standard
        kinopoiskIDs = (defaults.data(forKey: Self.idsKey))
            .flatMap { try? JSONDecoder().decode([String: Int?].self, from: $0) } ?? [:]
        cache = (defaults.data(forKey: Self.cacheKey))
            .flatMap { try? JSONDecoder().decode([String: Ratings].self, from: $0) } ?? [:]
    }

    /// Оценки по номеру IMDb (`tt0816692`). `nil` — Кинопоиск фильма не знает.
    public func ratings(imdbID: String) async -> Ratings? {
        if let cached = cache[imdbID], Date().timeIntervalSince(cached.fetchedAt) < 86_400 {
            return cached.isEmpty ? nil : cached
        }
        guard let kp = await kinopoiskID(imdbID: imdbID) else { return nil }
        guard let fresh = await fetchRatings(kinopoisk: kp) else { return cache[imdbID] }
        cache[imdbID] = fresh
        save()
        return fresh.isEmpty ? nil : fresh
    }

    private func kinopoiskID(imdbID: String) async -> Int? {
        if let known = kinopoiskIDs[imdbID] { return known }
        let query = "SELECT ?kp WHERE { ?f wdt:P345 \"\(imdbID)\"; wdt:P2603 ?kp } LIMIT 1"
        var components = URLComponents(string: "https://query.wikidata.org/sparql")!
        components.queryItems = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "format", value: "json")]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 12
        // Wikidata просит представляться.
        request.setValue("Grain (personal movie app)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [String: Any],
              let bindings = results["bindings"] as? [[String: Any]] else { return nil }
        let id = (bindings.first?["kp"] as? [String: Any])?["value"] as? String
        let number = id.flatMap(Int.init)
        // «Не знает» тоже запоминается, но не навсегда: Wikidata дополняют.
        if number != nil { kinopoiskIDs[imdbID] = number; save() }
        return number
    }

    private func fetchRatings(kinopoisk: Int) async -> Ratings? {
        var request = URLRequest(url: URL(string: "https://rating.kinopoisk.ru/\(kinopoisk).xml")!)
        request.timeoutInterval = 10
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let text = String(data: data, encoding: .windowsCP1251) ?? String(decoding: data, as: UTF8.self)
        return Self.parse(text)
    }

    /// `<kp_rating num_vote="1213827">8.685</kp_rating><imdb_rating num_vote="2632521">8.7</imdb_rating>`
    static func parse(_ xml: String, now: Date = Date()) -> Ratings {
        func value(_ tag: String) -> (Double?, Int?) {
            guard let range = xml.range(of: "<\(tag)[^>]*>[^<]*</\(tag)>", options: .regularExpression) else { return (nil, nil) }
            let element = String(xml[range])
            let number = element.range(of: ">[0-9.]+<", options: .regularExpression)
                .map { String(element[$0].dropFirst().dropLast()) }.flatMap(Double.init)
            let votes = element.range(of: "num_vote=\"[0-9]+\"", options: .regularExpression)
                .map { element[$0].filter(\.isNumber) }.flatMap { Int($0) }
            // Нулевая оценка — «оценок ещё нет».
            return (number.flatMap { $0 > 0 ? $0 : nil }, votes)
        }
        let kp = value("kp_rating")
        let imdb = value("imdb_rating")
        return Ratings(kinopoisk: kp.0, kinopoiskVotes: kp.1, imdb: imdb.0, imdbVotes: imdb.1, fetchedAt: now)
    }

    private func save() {
        let defaults = UserDefaults.standard
        if let ids = try? JSONEncoder().encode(kinopoiskIDs) { defaults.set(ids, forKey: Self.idsKey) }
        if let cached = try? JSONEncoder().encode(cache) { defaults.set(cached, forKey: Self.cacheKey) }
    }
}
