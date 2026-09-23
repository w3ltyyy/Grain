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

    public init(baseURL: URL, apiKey: String? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    // MARK: - Поиск

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        for term in searchTerms(for: query) {
            let raw = try await fetch(search: term.value, exact: term.exact)
            guard !raw.isEmpty else { continue }
            return deduplicator(raw.compactMap { convert($0, query: query) })
        }
        return []
    }

    /// Попытки по убыванию точности.
    ///
    /// Первым идёт внешний идентификатор: JacRed резолвит его сам и
    /// возвращает ровно тот тайтл, который нужен. Поиск по названию —
    /// запасной путь, где уже возможны чужие фильмы в выдаче.
    private func searchTerms(for query: IndexerQuery) -> [(value: String, exact: Bool)] {
        var terms: [(String, Bool)] = []
        if let imdb = query.imdbID, !imdb.isEmpty { terms.append((imdb, true)) }
        if let kp = query.kinopoiskID { terms.append(("kp\(kp)", true)) }
        if let tmdb = query.tmdbID { terms.append(("tmdb\(tmdb)", true)) }
        if let original = query.originalTitle, !original.isEmpty {
            terms.append((original, true))
        }
        terms.append((query.title, true))
        terms.append((query.title, false))
        return terms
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
            throw IndexerError.unreachable("некорректный адрес индексатора")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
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
    private func load(_ request: URLRequest, attempts: Int = 3) async throws -> (Data, URLResponse) {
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
        throw IndexerError.unreachable(lastError.map(Self.describe) ?? "нет ответа")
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
        case .timedOut: return "индексатор долго не отвечает"
        case .notConnectedToInternet, .dataNotAllowed: return "нет интернета"
        case .cannotFindHost, .dnsLookupFailed: return "адрес индексатора не находится — возможно, он заблокирован"
        case .cannotConnectToHost: return "индексатор не принимает соединения"
        case .networkConnectionLost: return "соединение оборвалось"
        case .secureConnectionFailed, .serverCertificateUntrusted: return "не удалось установить защищённое соединение"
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

        let parsed = parser.parse(
            title: raw.title,
            tracker: tracker,
            hints: ParseHints(
                sizeBytes: raw.size,
                runtimeMinutes: query.runtimeMinutes,
                episodeCount: episodeCount(title: raw.title, tracker: tracker, query: query)
            )
        )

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
