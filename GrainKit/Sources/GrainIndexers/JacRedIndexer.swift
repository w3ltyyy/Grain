import Foundation
import GrainCore
import GrainRelease

/// Клиент JacRed — агрегатора русскоязычных торрент-трекеров.
///
/// Адрес задаётся снаружи и по умолчанию хранится в настройках, а не в
/// коде: такие сервисы переезжают, и смена домена не должна требовать
/// пересборки приложения.
public struct JacRedIndexer: Indexer, Sendable {
    public let id = "jacred"
    public let displayName = "JacRed"

    public let baseURL: URL
    public let apiKey: String?

    private let session: URLSession
    private let parser = ReleaseParser()
    private let deduplicator = Deduplicator()

    /// Сколько ждать ответа и сколько раз пробовать. У одиночного сервера —
    /// терпеливо; у зеркала из списка — коротко: мёртвый сервер не должен
    /// держать поиск минуту, когда рядом есть живой.
    private let timeout: TimeInterval
    private let attempts: Int

    public init(baseURL: URL, apiKey: String? = nil, session: URLSession = .shared,
                timeout: TimeInterval = 30, attempts: Int = 3) {
        self.timeout = timeout
        self.attempts = attempts
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    // MARK: - Поиск

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        // 1. По идентификатору — точно тот тайтл. Первый непустой ответ.
        var byID: [JacRedTorrent] = []
        for term in idTerms(for: query) {
            byID = try await fetch(search: term, exact: true)
            if !byID.isEmpty { break }
        }

        // 2. По названию. К идентификатору привязана лишь часть раздач:
        // у «Южного парка» по IMDb находятся в основном английские серии
        // с The Pirate Bay, а сотни русских с rutracker и kinozal — только
        // по названию. Поэтому у сериала названия ищутся всегда, у фильма —
        // когда по номеру нашлось мало.
        let needsTitles = query.mediaType == .series || byID.count < 10
        var byTitle: [JacRedTorrent] = []
        if needsTitles {
            byTitle = await titleResults(for: query, exact: true)
            if byID.isEmpty, byTitle.isEmpty {
                byTitle = await titleResults(for: query, exact: false)
            }
            byTitle = byTitle.filter { Self.plausible($0, for: query, alone: byID.isEmpty) }
        }

        let raw = byID + byTitle
        guard !raw.isEmpty else { return [] }
        return deduplicator(raw.compactMap { convert($0, query: query) })
    }

    /// Внешние идентификаторы: JacRed резолвит их сам и возвращает ровно
    /// тот тайтл, который нужен.
    private func idTerms(for query: IndexerQuery) -> [String] {
        var terms: [String] = []
        if let imdb = query.imdbID, !imdb.isEmpty { terms.append(imdb) }
        if let kp = query.kinopoiskID { terms.append("kp\(kp)") }
        if let tmdb = query.tmdbID { terms.append("tmdb\(tmdb)") }
        return terms
    }

    /// Русское и оригинальное название — параллельно. Сбой одного запроса
    /// не роняет поиск: раздачи по номеру уже есть.
    private func titleResults(for query: IndexerQuery, exact: Bool) async -> [JacRedTorrent] {
        var titles = [query.title]
        if let original = query.originalTitle, !original.isEmpty,
           original.lowercased() != query.title.lowercased() {
            titles.append(original)
        }
        return await withTaskGroup(of: [JacRedTorrent].self) { group in
            for title in titles {
                group.addTask { (try? await fetch(search: title, exact: exact)) ?? [] }
            }
            var all: [JacRedTorrent] = []
            for await part in group { all += part }
            return all
        }
    }

    /// Не чужой ли это тайтл с тем же названием.
    ///
    /// У сериала год в раздаче — год сезона, поэтому отсекается только то,
    /// что вышло раньше премьеры. У фильма год должен совпасть: «Дюна»
    /// 1984 года — не «Дюна» 2021-го. Если по номеру не нашлось ничего,
    /// фильм без года в раздаче тоже берётся — лучше, чем пустой лист.
    static func plausible(_ raw: JacRedTorrent, for query: IndexerQuery, alone: Bool) -> Bool {
        guard let year = query.year else { return true }
        let released = raw.relased ?? 0
        switch query.mediaType {
        case .series:
            return released == 0 || released >= year - 1
        default:
            if released > 0 { return abs(released - year) <= 1 }
            return raw.title.contains(String(year)) || raw.title.contains(String(year - 1)) || alone
        }
    }

    private func fetch(search: String, exact: Bool) async throws -> [JacRedTorrent] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1.0/torrents"),
            resolvingAgainstBaseURL: false
        )
        var items = [URLQueryItem(name: "search", value: search)]
        if exact { items.append(URLQueryItem(name: "exact", value: "true")) }
        if let apiKey, !apiKey.isEmpty {
            items.append(URLQueryItem(name: "apikey", value: apiKey))
        }
        components?.queryItems = items

        guard let url = components?.url else {
            throw IndexerError.unreachable(String(localized: "некорректный адрес"))
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await load(request)

        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200..<300: break
            case 401, 403: throw IndexerError.unauthorized
            default: throw IndexerError.badResponse(status: http.statusCode)
            }
        }

        return try Self.decodeResults(data)
    }

    /// Запрос с повторами. На телефоне соединение с индексатором часто
    /// рвётся не по вине сервера: iOS пытается переиспользовать соединение,
    /// которое уже умерло, пока приложение было свёрнуто, или сеть на
    /// секунду пропала при смене вышки. Второй попытки обычно хватает.
    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var lastError: Error?
        for attempt in 0..<attempts {
            do {
                return try await session.data(for: request)
            } catch let error as URLError where Self.isRetryable(error) && attempt < attempts - 1 {
                lastError = error
                try await Task.sleep(for: .milliseconds(600 * (attempt + 1)))
            } catch {
                throw IndexerError.unreachable(Self.describe(error))
            }
        }
        throw IndexerError.unreachable(lastError.map(Self.describe) ?? String(localized: "нет ответа"))
    }

    static func isRetryable(_ error: URLError) -> Bool {
        [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed,
         .cannotFindHost, .secureConnectionFailed, .notConnectedToInternet, .dataNotAllowed]
            .contains(error.code)
    }

    /// Причина человеческими словами — чтобы по сообщению было понятно,
    /// что делать: включить сеть, подождать или сменить индексатор.
    static func describe(_ error: Error) -> String {
        guard let error = error as? URLError else { return error.localizedDescription }
        switch error.code {
        case .timedOut: return String(localized: "превышено время ожидания")
        case .notConnectedToInternet, .dataNotAllowed: return String(localized: "нет подключения к интернету")
        case .cannotFindHost, .dnsLookupFailed: return String(localized: "адрес не найден")
        case .cannotConnectToHost: return String(localized: "сервер не принимает соединения")
        case .networkConnectionLost: return String(localized: "соединение прервано")
        case .secureConnectionFailed, .serverCertificateUntrusted: return String(localized: "не удалось установить защищённое соединение")
        default: return error.localizedDescription
        }
    }

    /// Разбирает выдачу.
    ///
    /// Когда раздач нет, JacRed отвечает не пустым массивом, а пустым
    /// объектом `{}`. Строгое декодирование принимало это за сломанный
    /// ответ, и поиск обрывался на первом же варианте запроса, не
    /// попробовав следующий — по названию.
    static func decodeResults(_ data: Data) throws -> [JacRedTorrent] {
        if let results = try? JSONDecoder().decode([JacRedTorrent].self, from: data) {
            return results
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if object.isEmpty { return [] }
            if let message = object["error"] as? String {
                throw IndexerError.decoding(message)
            }
        }
        do {
            return try JSONDecoder().decode([JacRedTorrent].self, from: data)
        } catch {
            throw IndexerError.decoding(String(describing: error))
        }
    }

    // MARK: - Преобразование

    func convert(_ raw: JacRedTorrent, query: IndexerQuery) -> TorrentCandidate? {
        guard let infoHash = InfoHash.fromMagnet(raw.magnet) else { return nil }
        let tracker = Tracker(raw.tracker)

        var parsed = parser.parse(
            title: raw.title,
            tracker: tracker,
            hints: ParseHints(
                sizeBytes: raw.size,
                runtimeMinutes: query.runtimeMinutes,
                episodeCount: episodeCount(title: raw.title, tracker: tracker, query: query)
            )
        )

        // Сезон не понять по названию — берём тот, что вычислил индексатор:
        // иначе раздача считалась «без сезона» и пропадала из листа серии.
        if query.mediaType == .series, parsed.seasons.isEmpty,
           let known = raw.seasons?.filter({ (1...60).contains($0) }), !known.isEmpty {
            parsed.seasons = known.sorted()
        }

        return TorrentCandidate(
            infoHash: infoHash,
            title: raw.title,
            tracker: Tracker(raw.tracker),
            magnet: raw.magnet,
            sizeBytes: raw.size,
            seeders: max(0, raw.sid),
            leechers: max(0, raw.pir),
            publishedAt: JacRedDate.parse(raw.createTime),
            pageURL: raw.url.flatMap(URL.init(string:)),
            parsed: parsed
        )
    }

    /// Сколько серий делят размер раздачи.
    ///
    /// Каталог знает число серий одного сезона, а пак бывает на все пять:
    /// поделив размер только на один сезон, получим впятеро завышенный
    /// битрейт и завышенное разрешение.
    private func episodeCount(title: String, tracker: Tracker, query: IndexerQuery) -> Int? {
        guard query.mediaType == .series else { return 1 }
        guard let perSeason = query.episodesInSeason else { return nil }
        let seasons = parser.parse(title: title, tracker: tracker).seasons.count
        return perSeason * max(1, seasons)
    }

    // MARK: - Доступность

    public func health() async -> IndexerHealth {
        async let version = plainRequest("version")
        async let updated = plainRequest("lastupdatedb")
        async let conf = plainRequest("api/v1.0/conf")

        let (v, u, c) = await (version, updated, conf)
        return IndexerHealth(
            isReachable: v != nil || c != nil,
            requiresAPIKey: c?.contains("\"apikey\":true") ?? false,
            version: v.flatMap { extract("version", from: $0) },
            databaseUpdatedAt: u.flatMap { extract("lastupdatedb", from: $0) }
        )
    }

    private func plainRequest(_ path: String) async -> String? {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.timeoutInterval = 10
        guard let (data, _) = try? await session.data(for: request) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func extract(_ key: String, from json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object[key] as? String
    }
}
