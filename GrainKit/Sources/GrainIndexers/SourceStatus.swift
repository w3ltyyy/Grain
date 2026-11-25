import Foundation

/// Как источник отвечает на поиск.
///
/// Проверять страницу сервера мало: перегруженный отдаёт её мгновенно, а
/// поиск при этом идёт двадцать секунд. Поэтому проверка — один настоящий
/// поисковый запрос.
public enum SourceStatus: Sendable, Hashable {
    case responding(TimeInterval)
    case slow(TimeInterval)
    case unauthorized
    case failed

    /// Дольше — уже медленно: столько приходится ждать на карточке.
    public static let slowAfter: TimeInterval = 6

    public init(seconds: TimeInterval) {
        self = seconds < Self.slowAfter ? .responding(seconds) : .slow(seconds)
    }

    /// Фильм для проверки — открытый «Синтел».
    static let sample = IndexerQuery(imdbID: "tt1727587", title: "Sintel", year: 2010)
}

extension Indexer {
    /// Один поисковый запрос. Пустой ответ — тоже ответ: у тематического
    /// источника фильма может и не быть.
    public func ping() async throws { _ = try await search(SourceStatus.sample) }
}

extension SourceConfig {
    /// Настоящий поиск по источнику с замером времени. `nil` — проверку
    /// отменили.
    public func measure(apiKey: String?, session: URLSession) async -> SourceStatus? {
        let key = apiKey.flatMap { $0.isEmpty ? nil : $0 }
        // Мимо кэша: нужен ответ сервера, а не память о прошлом.
        let target: (any Indexer)? = if kind == .jacred, let url = URL(string: address) {
            JacRedIndexer(baseURL: url, apiKey: key, session: session, timeout: 45, attempts: 1, cache: nil)
        } else {
            indexer(apiKey: key, session: session, timeout: 45)
        }
        guard let target else { return .failed }
        let started = ContinuousClock.now
        do {
            try await target.ping()
        } catch is CancellationError {
            return nil
        } catch IndexerError.unauthorized {
            return .unauthorized
        } catch {
            return Task.isCancelled ? nil : .failed
        }
        let spent = started.duration(to: .now)
        return SourceStatus(seconds: Double(spent.components.seconds) + Double(spent.components.attoseconds) / 1e18)
    }
}
