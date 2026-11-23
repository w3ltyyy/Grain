import Foundation

/// Отрезки серии из общей базы: заставка, краткое содержание, титры.
public struct EpisodeSegments: Sendable, Hashable, Codable {
    public var intro: ClosedRange<TimeInterval>?
    public var recap: ClosedRange<TimeInterval>?
    /// С какой секунды идут титры.
    public var creditsStart: TimeInterval?

    public init(intro: ClosedRange<TimeInterval>? = nil, recap: ClosedRange<TimeInterval>? = nil,
                creditsStart: TimeInterval? = nil) {
        self.intro = intro
        self.recap = recap
        self.creditsStart = creditsStart
    }

    public var isEmpty: Bool { intro == nil && recap == nil && creditsStart == nil }
}

/// TheIntroDB — открытая база меток заставок и титров, которую размечают
/// зрители Jellyfin, Emby и Infuse. Без ключа: 30 запросов за 10 секунд
/// с одного адреса, а приложению нужен один на серию.
///
/// Метки сняты с конкретного издания, у русского рипа заставка может
/// сдвинуться на секунды — поэтому главы файла, если они есть, точнее.
public actor IntroDBClient {
    public static let shared = IntroDBClient()

    private let base = URL(string: "https://api.theintrodb.org/v4/media")!
    private let session: URLSession
    private var cache: [String: EpisodeSegments?] = [:]

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Отрезки серии; `nil` — серии нет в базе или база не ответила.
    public func segments(tmdbID: Int, season: Int, episode: Int, duration: TimeInterval?) async -> EpisodeSegments? {
        let key = "\(tmdbID)-\(season)-\(episode)"
        if let cached = cache[key] { return cached }

        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "tmdb_id", value: String(tmdbID)),
            URLQueryItem(name: "season", value: String(season)),
            URLQueryItem(name: "episode", value: String(episode)),
        ]
        // Длительность помогает базе выбрать подходящее издание.
        if let duration, duration > 0 {
            items.append(URLQueryItem(name: "duration_ms", value: String(Int(duration * 1000))))
        }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        // 404 — серии нет в базе: запоминаем, чтобы не спрашивать снова.
        // Остальные сбои не запоминаем — в следующий раз база может ответить.
        guard status == 200 else {
            if status == 404 { cache[key] = .some(nil) }
            return nil
        }
        let segments = Self.parse(data, duration: duration)
        cache[key] = .some(segments)
        return segments
    }

    struct Raw: Decodable {
        struct Stamp: Decodable {
            let startMs: Double?
            let endMs: Double?
            enum CodingKeys: String, CodingKey { case startMs = "start_ms", endMs = "end_ms" }
        }
        let intro: [Stamp]?
        let recap: [Stamp]?
        let credits: [Stamp]?
    }

    static func parse(_ data: Data, duration: TimeInterval?) -> EpisodeSegments? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        // Начала нет — отрезок с самого начала серии; конца нет — до конца.
        func range(_ stamps: [Raw.Stamp]?) -> ClosedRange<TimeInterval>? {
            guard let stamp = stamps?.first, let end = stamp.endMs else { return nil }
            let lower = (stamp.startMs ?? 0) / 1000
            let upper = end / 1000
            guard upper - lower >= 3 else { return nil }
            return lower...upper
        }
        var segments = EpisodeSegments(intro: range(raw.intro), recap: range(raw.recap))
        if let start = raw.credits?.first?.startMs.map({ $0 / 1000 }), start > 60 {
            // Метка с другого издания длиннее нашего файла — не верим.
            if duration.map({ start < $0 - 5 }) ?? true { segments.creditsStart = start }
        }
        return segments.isEmpty ? nil : segments
    }
}
