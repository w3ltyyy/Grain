import Foundation
import GrainCore
import GrainRelease

/// Клиент дополнений Stremio, отдающих торренты.
///
/// Протокол знает только отдельные серии, а Grain ищет сезон целиком,
/// поэтому серии сезона спрашиваются по несколько разом. Пак сезона
/// приходит в ответе на каждую серию — такие сводятся в одну раздачу.
public struct StremioIndexer: Indexer, Sendable {
    public let id = "stremio"
    public var displayName: String { name }

    /// Адрес дополнения без `manifest.json`.
    public let baseURL: URL
    let name: String

    private let session: URLSession
    private let timeout: TimeInterval
    private let parser = ReleaseParser()
    private let deduplicator = Deduplicator(mergesLookalikes: false)

    /// Сколько серий спрашивать: длинные сезоны иначе превращаются в сотню
    /// запросов к чужому серверу.
    private static let episodeLimit = 30

    public init(baseURL: URL, name: String = "Stremio", session: URLSession = .shared, timeout: TimeInterval = 20) {
        self.baseURL = baseURL
        self.name = name
        self.session = session
        self.timeout = timeout
    }

    struct Reply: Decodable {
        let streams: [Stream]?
    }

    struct Stream: Decodable, Sendable {
        struct Hints: Decodable, Sendable {
            let filename: String?
            let videoSize: Int64?
        }
        let name: String?
        let title: String?
        let description: String?
        let infoHash: String?
        let sources: [String]?
        let behaviorHints: Hints?
    }

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        // Дополнения знают тайтлы по номеру IMDb.
        guard let imdb = query.imdbID, imdb.hasPrefix("tt") else { return [] }
        guard query.mediaType == .series else {
            let streams = try await fetch("stream/movie/\(imdb).json")
            return deduplicator(streams.compactMap { convert($0, season: nil, query: query) })
        }

        let season = query.season ?? 1
        let count = min(Self.episodeLimit, max(1, query.episodesInSeason ?? 10))
        var all: [(Int, Stream)] = []
        var answered = false
        for start in stride(from: 1, through: count, by: 5) {
            try Task.checkCancellation()
            let batch = start...min(start + 4, count)
            let results = await withTaskGroup(of: (Int, Result<[Stream], Error>).self) { group in
                for episode in batch {
                    group.addTask {
                        do {
                            return (episode, .success(try await fetch("stream/series/\(imdb):\(season):\(episode).json")))
                        } catch {
                            return (episode, .failure(error))
                        }
                    }
                }
                var list: [(Int, Result<[Stream], Error>)] = []
                for await result in group { list.append(result) }
                return list
            }
            for (episode, result) in results {
                if case .success(let streams) = result {
                    answered = true
                    all += streams.map { (episode, $0) }
                }
            }
            if !answered {
                for case (_, .failure(let error)) in results { throw error }
            }
        }
        return mergePacks(all, season: season, query: query)
    }

    /// Пак сезона приходит по разу на серию: сводим в одну раздачу с
    /// диапазоном серий, размер — сумма файлов.
    func mergePacks(_ streams: [(Int, Stream)], season: Int, query: IndexerQuery) -> [TorrentCandidate] {
        var order: [InfoHash] = []
        var groups: [InfoHash: (candidate: TorrentCandidate, episodes: Set<Int>, bytes: Int64)] = [:]
        for (episode, stream) in streams.sorted(by: { $0.0 < $1.0 }) {
            guard let candidate = convert(stream, season: season, query: query) else { continue }
            if var known = groups[candidate.infoHash] {
                if known.episodes.insert(episode).inserted { known.bytes += candidate.sizeBytes }
                groups[candidate.infoHash] = known
            } else {
                order.append(candidate.infoHash)
                groups[candidate.infoHash] = (candidate, [episode], candidate.sizeBytes)
            }
        }
        return order.compactMap { hash in
            guard let group = groups[hash], let first = group.episodes.min(), let last = group.episodes.max() else { return nil }
            var candidate = group.candidate
            candidate.sizeBytes = group.bytes
            candidate.parsed.seasons = [season]
            candidate.parsed.episodes = first...last
            return candidate
        }
    }

    private func fetch(_ path: String) async throws -> [Stream] {
        let base = baseURL.absoluteString
        guard let url = URL(string: (base.hasSuffix("/") ? base : base + "/") + path) else {
            throw IndexerError.unreachable("")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw IndexerError.unreachable(JacRedIndexer.describe(error))
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 404: return []
        case 401, 403: throw IndexerError.unauthorized
        case let status: throw IndexerError.badResponse(status: status)
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw IndexerError.decoding("stremio") }
        return reply.streams ?? []
    }

    func convert(_ stream: Stream, season: Int?, query: IndexerQuery) -> TorrentCandidate? {
        guard let hash = stream.infoHash.flatMap(InfoHash.init) else { return nil }
        let text = [stream.title, stream.description].compactMap { $0 }.joined(separator: "\n")
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        // Название раздачи — первая строка; если её нет, имя файла.
        let release = lines.first { !$0.isEmpty && !Self.isDetails($0) }
            ?? stream.behaviorHints?.filename ?? stream.name ?? hash.value
        let size = Self.size(in: text) ?? stream.behaviorHints?.videoSize ?? 0
        let tracker = Tracker(Self.value(after: "⚙️", in: text) ?? name)

        var parsed = parser.parse(
            title: release, tracker: tracker,
            hints: ParseHints(sizeBytes: size, runtimeMinutes: query.runtimeMinutes, episodeCount: 1)
        )
        // Качество дополнение часто пишет не в названии раздачи, а в имени.
        if parsed.resolutionConfidence != .explicit, let label = stream.name {
            let hint = parser.parse(title: label, tracker: tracker)
            if hint.resolutionConfidence == .explicit {
                parsed.resolution = hint.resolution
                parsed.resolutionConfidence = .explicit
            }
        }
        if let season, parsed.seasons.isEmpty { parsed.seasons = [season] }

        let trackers = (stream.sources ?? []).compactMap { source in
            source.hasPrefix("tracker:") ? String(source.dropFirst("tracker:".count)) : nil
        }
        return TorrentCandidate(
            infoHash: hash, title: release, tracker: tracker,
            magnet: MagnetLink.make(hash: hash, name: release, trackers: trackers),
            sizeBytes: size, seeders: Int(Self.value(after: "👤", in: text) ?? "") ?? 0, leechers: 0,
            parsed: parsed
        )
    }

    private static func isDetails(_ line: String) -> Bool {
        line.contains("👤") || line.contains("💾") || line.contains("⚙️")
    }

    /// «👤 120 💾 2.1 GB ⚙️ Имя» — значение после значка до следующего.
    static func value(after mark: String, in text: String) -> String? {
        guard let start = text.range(of: mark)?.upperBound else { return nil }
        var value = ""
        for character in text[start...].prefix(while: { $0 != "\n" }) {
            if character.unicodeScalars.contains(where: { $0.value > 0x1F000 || $0.value == 0x2699 }) { break }
            value.append(character)
        }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func size(in text: String) -> Int64? {
        guard let value = value(after: "💾", in: text) else { return nil }
        let parts = value.split(separator: " ")
        guard let number = parts.first.flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }) else { return nil }
        let unit: Double = switch parts.dropFirst().first?.uppercased() {
        case "TB": 1e12
        case "MB": 1e6
        default: 1e9
        }
        return Int64(number * unit)
    }

    public func ping() async throws {
        _ = try await fetch("stream/movie/\(SourceStatus.sample.imdbID ?? "").json")
    }

    public func health() async -> IndexerHealth {
        let url = baseURL.appendingPathComponent("manifest.json")
        let ok = (try? await session.data(from: url)).flatMap { SourceProbe.stremioName($0.0) } != nil
        return IndexerHealth(isReachable: ok, requiresAPIKey: false, version: nil, databaseUpdatedAt: nil)
    }
}
