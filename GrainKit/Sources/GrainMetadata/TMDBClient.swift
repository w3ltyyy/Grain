import Foundation

/// Клиент каталога TMDB.
///
/// Каталог нужен не только ради постеров: он даёт IMDb-ID для точного
/// поиска раздач и хронометраж, без которого у 41% раздач не восстановить
/// разрешение.
public struct TMDBClient: Sendable {

    public enum TMDBError: Error, Sendable, Equatable {
        case missingToken
        case unauthorized
        case http(Int)
        case decoding(String)
        case transport(String)
        /// Не для возраста этого зрителя.
        case restricted

        public var message: String {
            switch self {
            case .missingToken: String(localized: "Не задан ключ каталога")
            case .unauthorized: String(localized: "Каталог не принял ключ")
            case .http(let status): String(localized: "Каталог ответил ошибкой \(status)")
            case .decoding: String(localized: "Каталог вернул ответ в неизвестном формате")
            case .transport: String(localized: "Не удалось связаться с каталогом")
            case .restricted: String(localized: "Недоступно в детском профиле")
            }
        }
    }

    private let token: String
    /// Пути до каталога: напрямую, через свой прокси, через зеркало.
    public let route: CatalogRoute
    /// Возрастной порог зрителя.
    public let age: AgeGate
    private let language: String
    /// Двухбуквенный код языка: логотипы и трейлеры — сначала на нём.
    private var languageCode: String { String(language.prefix(2)) }
    private var imageLanguages: String {
        ([languageCode, "en"] as [String]).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .joined(separator: ",") + ",null"
    }
    private let session: URLSession

    public init(
        token: String,
        route: CatalogRoute = CatalogRoute(storageKey: nil),
        language: String = "ru-RU",
        session: URLSession = .shared,
        age: AgeGate = AgeGate(storageKey: nil)
    ) {
        self.age = age
        self.token = token
        self.route = route
        self.language = language
        self.session = session
    }

    // MARK: - Ленты

    public func trending() async throws -> [MediaSummary] {
        try await list("trending/all/week")
    }

    public func popularMovies() async throws -> [MediaSummary] {
        try await list("movie/popular", kind: .movie)
    }

    public func popularShows() async throws -> [MediaSummary] {
        try await list("tv/popular", kind: .tv)
    }

    public func topRatedMovies() async throws -> [MediaSummary] {
        try await list("movie/top_rated", kind: .movie)
    }

    /// Тренды дня — для «Топ-10 сегодня». Недельные тренды живут в афише.
    public func trendingToday() async throws -> [MediaSummary] {
        try await list("trending/all/day")
    }

    public func nowPlayingMovies() async throws -> [MediaSummary] {
        try await list("movie/now_playing", kind: .movie)
    }

    /// Подборка по жанру: популярное, но не случайное — фильмы с горсткой
    /// оценок наверх не пробиваются.
    public func discover(kind: MediaKind, genre: Int, page: Int = 1) async throws -> [MediaSummary] {
        try await list(
            kind == .movie ? "discover/movie" : "discover/tv",
            kind: kind,
            query: [
                URLQueryItem(name: "with_genres", value: String(genre)),
                URLQueryItem(name: "sort_by", value: "popularity.desc"),
                URLQueryItem(name: "vote_count.gte", value: "150"),
                URLQueryItem(name: "page", value: String(page)),
            ]
        )
    }

    func discoverList(kind: MediaKind, query: [URLQueryItem]) async throws -> [MediaSummary] {
        try await list(kind == .movie ? "discover/movie" : "discover/tv", kind: kind, query: query)
    }

    public func topRatedShows() async throws -> [MediaSummary] {
        try await list("tv/top_rated", kind: .tv)
    }

    /// Сериалы, у которых сейчас выходят серии.
    public func airingShows() async throws -> [MediaSummary] {
        try await list("tv/on_the_air", kind: .tv)
    }

    /// Поиск фильмов и сериалов. Люди из выдачи убираются.
    ///
    /// Год в конце запроса («Интерстеллар 2014») мультипоиск TMDB не
    /// понимает и возвращает пустоту. Поэтому год отрезается, а тайтлы
    /// этого года поднимаются наверх.
    public func search(_ query: String) async throws -> [MediaSummary] {
        let (text, year) = Self.splitYear(query)
        let results = try await list("search/multi", query: [URLQueryItem(name: "query", value: text)])
        guard let year else { return results }
        return results.filter { $0.year == year } + results.filter { $0.year != year }
    }

    /// Поиск тайтлов и людей разом. Люди — отдельно и только заметные:
    /// в мультипоиске полно однофамильцев с парой эпизодических ролей.
    public func searchAll(_ query: String) async throws -> SearchResults {
        let (text, year) = Self.splitYear(query)
        let page: RawPage = try await get("search/multi", query: [URLQueryItem(name: "query", value: text)])
        var media = await allowed(page.results.compactMap { $0.summary(defaultKind: nil) })
        if let year {
            media = media.filter { $0.year == year } + media.filter { $0.year != year }
        }
        // У людей в ролях — фильмы не по возрасту: детям только тайтлы.
        let people = age.limit != nil ? [] : page.results.compactMap(\.person)
            .filter { $0.profilePath != nil || $0.popularity > 2 }
        return SearchResults(media: media, people: people)
    }

    /// «Интерстеллар 2014» -> («Интерстеллар», 2014). Одинокий год без
    /// названия не отрезается: «1917» — это фильм.
    static func splitYear(_ query: String) -> (text: String, year: Int?) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: " ")
        guard parts.count >= 2, let last = parts.last,
              last.count == 4, let year = Int(last), (1900...2100).contains(year)
        else { return (trimmed, nil) }
        return (parts.dropLast().joined(separator: " "), year)
    }

    /// Подборка целиком, страница за страницей — для экрана «Все».
    public func feed(_ feed: CatalogFeed, page: Int = 1) async throws -> [MediaSummary] {
        try await list(feed.path, kind: feed.kind, query: [URLQueryItem(name: "page", value: String(page))])
    }

    // MARK: - Рядом с карточкой

    /// Логотип-надпись тайтла для афиши: русский, иначе английский, иначе
    /// без языка. Векторные пропускаются — их не нарисовать как картинку.
    public func logo(for item: MediaSummary) async throws -> String? {
        let raw: RawImages = try await get("\(item.kind == .movie ? "movie" : "tv")/\(item.id)/images")
        return Self.pickLogo(raw.logos ?? [], language: languageCode)
    }

    static func pickLogo(_ logos: [RawImage], language preferred: String = "ru") -> String? {
        func rank(_ language: String?) -> Int {
            if language == preferred { return 0 }
            switch language {
            case "en": return 1
            case nil: return 2
            default: return 3
            }
        }
        return logos
            .filter { !$0.filePath.lowercased().hasSuffix(".svg") && rank($0.iso6391) < 3 }
            // Слишком узкие и высокие логотипы в афише не читаются.
            .filter { ($0.aspectRatio ?? 2) >= 1.2 }
            .sorted {
                rank($0.iso6391) != rank($1.iso6391)
                    ? rank($0.iso6391) < rank($1.iso6391)
                    : ($0.voteAverage ?? 0) > ($1.voteAverage ?? 0)
            }
            .first?.filePath
    }

    /// Трейлеры: сначала на языке каталога, потом официальные английские.
    public func trailers(for item: MediaSummary) async throws -> [Trailer] {
        let path = "\(item.kind == .movie ? "movie" : "tv")/\(item.id)/videos"
        let raw: RawVideos = try await get(path, query: [
            URLQueryItem(name: "include_video_language", value: imageLanguages),
        ])
        let usable = raw.results.filter {
            $0.site == "YouTube" && ($0.type == "Trailer" || $0.type == "Teaser")
        }
        let ranked = usable.sorted { lhs, rhs in
            func rank(_ video: RawVideo) -> Int {
                (video.iso6391 == languageCode ? 0 : 10) + (video.type == "Trailer" ? 0 : 3) + (video.official == true ? 0 : 1)
            }
            return rank(lhs) < rank(rhs)
        }
        return ranked.map { Trailer(key: $0.key, name: $0.name ?? String(localized: "Трейлер"), language: $0.iso6391) }
    }

    /// Легальные сервисы, где тайтл доступен в этой стране. Данные JustWatch.
    public func watchProviders(for item: MediaSummary, region: String) async throws -> WatchProviders? {
        let raw: RawWatchProviders = try await get("\(item.kind == .movie ? "movie" : "tv")/\(item.id)/watch/providers")
        return raw.results[region.uppercased()]?.providers
    }

    /// «Похожее» — рекомендации TMDB к тайтлу.
    public func recommendations(for item: MediaSummary) async throws -> [MediaSummary] {
        try await list("\(item.kind == .movie ? "movie" : "tv")/\(item.id)/recommendations", kind: item.kind)
    }

    public func person(id: Int) async throws -> PersonDetails {
        let raw: RawPerson = try await get("person/\(id)", query: [
            URLQueryItem(name: "append_to_response", value: "combined_credits"),
        ])
        var seen = Set<String>()
        let credits = (raw.combinedCredits?.cast ?? []) + (raw.combinedCredits?.crew ?? [])
        let known = credits
            .filter { $0.posterPath != nil }
            .sorted { ($0.voteCount ?? 0) > ($1.voteCount ?? 0) }
            .compactMap { $0.summary(defaultKind: nil) }
            .filter { seen.insert("\($0.kind.rawValue):\($0.id)").inserted }
        let suitable = await allowed(Array(known.prefix(age.limit == nil ? known.count : 40)))
        var biography = raw.biography ?? ""
        // Русской биографии часто нет — тогда английская.
        if biography.isEmpty, language != "en-US" {
            let english: RawPerson? = try? await get("person/\(id)", language: "en-US")
            biography = english?.biography ?? ""
        }
        return PersonDetails(
            id: raw.id, name: raw.name, biography: biography, profilePath: raw.profilePath,
            birthday: raw.birthday, deathday: raw.deathday, placeOfBirth: raw.placeOfBirth,
            department: raw.knownForDepartment, knownFor: suitable
        )
    }

    // MARK: - Карточки

    public func movie(id: Int) async throws -> MovieDetails {
        let raw: RawMovie = try await get("movie/\(id)", query: [
            URLQueryItem(name: "append_to_response", value: "credits,external_ids,images"),
        ])
        var details = raw.details
        guard await allows(details.summary) else { throw TMDBError.restricted }
        // Русского описания нет примерно у каждого двадцатого тайтла —
        // пустое место хуже английского текста.
        if details.summary.overview.isEmpty,
           let english: RawMovie = try? await get("movie/\(id)", language: "en-US") {
            details = details.withOverview(english.overview ?? "")
        }
        return details
    }

    public func show(id: Int) async throws -> ShowDetails {
        let raw: RawShow = try await get("tv/\(id)", query: [
            URLQueryItem(name: "append_to_response", value: "credits,external_ids,images"),
        ])
        var details = raw.details
        guard await allows(details.summary) else { throw TMDBError.restricted }
        if details.summary.overview.isEmpty,
           let english: RawShow = try? await get("tv/\(id)", language: "en-US") {
            details = details.withOverview(english.overview ?? "")
        }
        return details
    }

    public func season(showID: Int, number: Int) async throws -> SeasonDetails {
        let raw: RawSeason = try await get("tv/\(showID)/season/\(number)")
        return SeasonDetails(seasonNumber: raw.seasonNumber, episodes: raw.episodes ?? [])
    }

    // MARK: - Транспорт

    private func list(
        _ path: String,
        kind: MediaKind? = nil,
        query: [URLQueryItem] = []
    ) async throws -> [MediaSummary] {
        guard let limit = age.limit else {
            let page: RawPage = try await get(path, query: query)
            return page.results.compactMap { $0.summary(defaultKind: kind) }
        }
        let requests = AgeGate.rewrite(path, kind: kind, query: query, limit: limit)
        var lists: [[MediaSummary]] = []
        for request in requests {
            let page: RawPage = try await get(request.path, query: request.query)
            lists.append(page.results.compactMap { $0.summary(defaultKind: request.kind) })
        }
        return await allowed(AgeGate.interleave(lists))
    }

    func get<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        language: String? = nil
    ) async throws -> T {
        guard !token.isEmpty else { throw TMDBError.missingToken }

        let items = query + [
            URLQueryItem(name: "language", value: language ?? self.language),
            URLQueryItem(name: "include_image_language", value: imageLanguages),
        ]

        // Пути по очереди: тот, что работал, потом остальные. Не ответил,
        // оборвался или прокси вернул ошибку сервера — следующий. Пока путь
        // не подтверждён, ждём недолго: из России без VPN запрос к TMDB
        // часто просто висит.
        var data = Data()
        var response: URLResponse?
        var lastError = String(localized: "нет ответа")
        for attempt in route.attempts() {
            var components = URLComponents(
                url: attempt.mirror.api.appendingPathComponent(path),
                resolvingAgainstBaseURL: false
            )!
            components.queryItems = items
            var request = URLRequest(url: components.url!)
            request.timeoutInterval = attempt.confirmed ? 20 : 8
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (body, reply) = try await session.data(for: request)
                let status = (reply as? HTTPURLResponse)?.statusCode ?? 200
                // 401 и 404 — ответ самого каталога, тот же на любом пути.
                if status == 403 || status == 429 || status >= 500 {
                    lastError = String(localized: "путь \(attempt.mirror.id) ответил \(status)")
                    continue
                }
                data = body
                response = reply
                route.succeeded(attempt.index)
                break
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastError = error.localizedDescription
            }
        }
        guard let response else { throw TMDBError.transport(lastError) }

        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200..<300: break
            case 401: throw TMDBError.unauthorized
            default: throw TMDBError.http(http.statusCode)
            }
        }
        return try Self.decode(data)
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw TMDBError.decoding(String(describing: error))
        }
    }
}
