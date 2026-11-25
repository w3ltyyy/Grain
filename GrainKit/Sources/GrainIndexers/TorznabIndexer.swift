import Foundation
import CryptoKit
import GrainCore
import GrainRelease

/// Клиент Torznab — общего протокола Jackett, Prowlarr и совместимых.
public struct TorznabIndexer: Indexer, Sendable {
    public let id = "torznab"
    public var displayName: String { name }

    public let baseURL: URL
    public let apiKey: String?
    let name: String

    private let session: URLSession
    private let timeout: TimeInterval
    private let parser = ReleaseParser()
    private let deduplicator = Deduplicator()

    public init(baseURL: URL, apiKey: String?, name: String = "Torznab", session: URLSession = .shared, timeout: TimeInterval = 20) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.name = name
        self.session = session
        self.timeout = timeout
    }

    /// Какие адреса пробовать: вставить могут и главную страницу Jackett, и
    /// готовый адрес Torznab.
    static func endpoints(for url: URL) -> [URL] {
        let path = url.path
        if path.hasSuffix("/api") { return [url] }
        if path.contains("torznab") { return [url.appendingPathComponent("api"), url] }
        var list = [url.appendingPathComponent("api")]
        if path.isEmpty || path == "/" {
            list.append(url.appendingPathComponent("api/v2.0/indexers/all/results/torznab/api"))
        }
        return list
    }

    // MARK: - Поиск

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        let titles = Self.titles(for: query)
        let results = await withTaskGroup(of: Result<[Item], Error>.self) { group in
            for title in titles {
                group.addTask {
                    do { return .success(try await fetch(parameters(for: query, title: title))) } catch { return .failure(error) }
                }
            }
            var list: [Result<[Item], Error>] = []
            for await result in group { list.append(result) }
            return list
        }
        let items = results.compactMap { try? $0.get() }.flatMap { $0 }
        if items.isEmpty {
            for case .failure(let error) in results { throw error }
        }
        let suitable = items.filter { Self.matches($0.title, query: query, titles: titles) }
        let resolved = await withHashes(suitable)
        return deduplicator(resolved.compactMap { convert($0, query: query) })
    }

    static func titles(for query: IndexerQuery) -> [String] {
        var titles = [query.originalTitle ?? query.title]
        if !query.title.isEmpty, query.title.lowercased() != titles[0].lowercased() { titles.append(query.title) }
        return titles.filter { !$0.isEmpty }
    }

    private func parameters(for query: IndexerQuery, title: String) -> [URLQueryItem] {
        var items: [URLQueryItem]
        switch query.mediaType {
        case .movie:
            items = [
                URLQueryItem(name: "t", value: "search"),
                URLQueryItem(name: "q", value: [title, query.year.map(String.init)].compactMap { $0 }.joined(separator: " ")),
                URLQueryItem(name: "cat", value: "2000"),
            ]
        case .series:
            items = [
                URLQueryItem(name: "t", value: "tvsearch"),
                URLQueryItem(name: "q", value: title),
                URLQueryItem(name: "cat", value: "5000"),
            ]
            if let season = query.season { items.append(URLQueryItem(name: "season", value: String(season))) }
        }
        items.append(URLQueryItem(name: "limit", value: "100"))
        if let apiKey { items.append(URLQueryItem(name: "apikey", value: apiKey)) }
        return items
    }

    /// Раздача того тайтла, который искали: поиск Torznab текстовый, и
    /// вместе с нужным приходит всё, где встретились эти слова.
    static func matches(_ release: String, query: IndexerQuery, titles: [String]) -> Bool {
        let words = normalized(release)
        guard titles.contains(where: { containsRun(words, normalized($0)) }) else { return false }
        guard query.mediaType == .movie, let year = query.year else { return true }
        let years = words.compactMap { Int($0) }.filter { (1900...2100).contains($0) }
        return years.isEmpty || years.contains { abs($0 - year) <= 1 }
    }

    private static func containsRun(_ words: [String], _ wanted: [String]) -> Bool {
        guard !wanted.isEmpty, words.count >= wanted.count else { return false }
        return (0...(words.count - wanted.count)).contains { Array(words[$0..<($0 + wanted.count)]) == wanted }
    }

    private static func normalized(_ text: String) -> [String] {
        text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private func fetch(_ parameters: [URLQueryItem]) async throws -> [Item] {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.queryItems = parameters
        guard let url = components?.url else { throw IndexerError.unreachable("") }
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
        case 401, 403: throw IndexerError.unauthorized
        case let status: throw IndexerError.badResponse(status: status)
        }
        return try TorznabParser.parse(data)
    }

    // MARK: - Хеши

    struct Item: Sendable, Hashable {
        var title = ""
        var size: Int64 = 0
        var seeders = 0
        var peers = 0
        var infoHash: String?
        var magnet: String?
        var download: URL?
        var page: URL?
        var published: Date?
        var indexer: String?
    }

    /// Хеш есть не у всех: часть трекеров отдаёт только `.torrent`. Для
    /// самых живых он скачивается, и хеш считается из него.
    private func withHashes(_ items: [Item]) async -> [Item] {
        var result = items.filter { $0.infoHash != nil || $0.magnet != nil }
        let missing = items
            .filter { $0.infoHash == nil && $0.magnet == nil && $0.download != nil }
            .sorted { $0.seeders > $1.seeders }
            .prefix(15)
        guard !missing.isEmpty else { return result }
        let session = session
        await withTaskGroup(of: Item?.self) { group in
            for item in missing {
                group.addTask {
                    guard let url = item.download else { return nil }
                    var copy = item
                    let catcher = MagnetCatcher()
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 15
                    let reply = try? await session.data(for: request, delegate: catcher)
                    if let magnet = catcher.magnet {
                        copy.magnet = magnet
                    } else if let data = reply?.0, let torrent = TorrentFileInfo(data), let hash = InfoHash(torrent.hash) {
                        copy.infoHash = torrent.hash
                        copy.magnet = MagnetLink.make(hash: hash, name: item.title, trackers: torrent.trackers)
                    }
                    return copy.magnet == nil ? nil : copy
                }
            }
            for await item in group { if let item { result.append(item) } }
        }
        return result
    }

    func convert(_ item: Item, query: IndexerQuery) -> TorrentCandidate? {
        guard let hash = item.infoHash.flatMap(InfoHash.init) ?? item.magnet.flatMap(InfoHash.fromMagnet) else { return nil }
        let tracker = Tracker(item.indexer ?? name)
        let parsed = parser.parse(
            title: item.title, tracker: tracker,
            hints: ParseHints(
                sizeBytes: item.size, runtimeMinutes: query.runtimeMinutes,
                episodeCount: query.mediaType == .movie ? 1 : nil
            )
        )
        return TorrentCandidate(
            infoHash: hash, title: item.title, tracker: tracker,
            magnet: item.magnet ?? MagnetLink.make(hash: hash, name: item.title),
            sizeBytes: item.size, seeders: max(0, item.seeders), leechers: max(0, item.peers - item.seeders),
            publishedAt: item.published, pageURL: item.page, parsed: parsed
        )
    }

    public func ping() async throws {
        let query = SourceStatus.sample
        _ = try await fetch(parameters(for: query, title: query.title))
    }

    public func health() async -> IndexerHealth {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "t", value: "caps")]
            + (apiKey.map { [URLQueryItem(name: "apikey", value: $0)] } ?? [])
        var ok = false
        if let url = components?.url, let (data, _) = try? await session.data(from: url) {
            ok = String(decoding: data.prefix(2000), as: UTF8.self).contains("<caps")
        }
        return IndexerHealth(isReachable: ok, requiresAPIKey: apiKey != nil, version: nil, databaseUpdatedAt: nil)
    }
}

/// Ссылка «скачать» часто перенаправляет на магнит: URLSession по нему
/// перейти не может, и адрес перехватывается.
private final class MagnetCatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var found: String?
    var magnet: String? { lock.withLock { found } }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if request.url?.scheme?.lowercased() == "magnet" {
            lock.withLock { found = request.url?.absoluteString }
            completionHandler(nil)
        } else {
            completionHandler(request)
        }
    }
}

/// Хеш и трекеры из файла `.torrent`.
struct TorrentFileInfo {
    let hash: String
    let trackers: [String]

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.first == UInt8(ascii: "d") else { return nil }
        var index = 1
        var hash: String?
        var trackers: [String] = []
        while index < bytes.count, bytes[index] != UInt8(ascii: "e") {
            guard let key = Self.string(bytes, &index) else { return nil }
            let start = index
            guard Self.skip(bytes, &index) else { return nil }
            switch key {
            case "info":
                hash = Insecure.SHA1.hash(data: bytes[start..<index]).map { String(format: "%02x", $0) }.joined()
            case "announce":
                var cursor = start
                if let tracker = Self.string(bytes, &cursor) { trackers.append(tracker) }
            default: break
            }
        }
        guard let hash else { return nil }
        self.hash = hash
        self.trackers = trackers
    }

    private static func string(_ bytes: [UInt8], _ index: inout Int) -> String? {
        stringRange(bytes, &index).map { String(decoding: bytes[$0], as: UTF8.self) }
    }

    private static func stringRange(_ bytes: [UInt8], _ index: inout Int) -> Range<Int>? {
        var length = 0
        var digits = 0
        while index < bytes.count, (48...57).contains(bytes[index]), digits < 10 {
            length = length * 10 + Int(bytes[index] - 48)
            index += 1
            digits += 1
        }
        guard digits > 0, index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
        index += 1
        guard length <= bytes.count - index else { return nil }
        let range = index..<(index + length)
        index += length
        return range
    }

    /// Пропускает одно значение. Вложенность ограничена: файл чужой.
    private static func skip(_ bytes: [UInt8], _ index: inout Int, depth: Int = 0) -> Bool {
        guard index < bytes.count, depth < 64 else { return false }
        switch bytes[index] {
        case UInt8(ascii: "i"):
            while index < bytes.count, bytes[index] != UInt8(ascii: "e") { index += 1 }
            index += 1
            return index <= bytes.count
        case UInt8(ascii: "l"), UInt8(ascii: "d"):
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "e") {
                guard skip(bytes, &index, depth: depth + 1) else { return false }
            }
            index += 1
            return index <= bytes.count
        default:
            return stringRange(bytes, &index) != nil
        }
    }
}

/// Разбор RSS с дополнениями Torznab.
final class TorznabParser: NSObject, XMLParserDelegate {
    private var items: [TorznabIndexer.Item] = []
    private var current: TorznabIndexer.Item?
    private var text = ""
    private var failure: IndexerError?

    static func parse(_ data: Data) throws -> [TorznabIndexer.Item] {
        let delegate = TorznabParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        let ok = parser.parse()
        if let failure = delegate.failure { throw failure }
        guard ok || !delegate.items.isEmpty else { throw IndexerError.decoding("xml") }
        return delegate.items
    }

    func parser(
        _ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        text = ""
        switch element {
        case "item": current = TorznabIndexer.Item()
        case "error":
            let code = attributes["code"] ?? ""
            failure = ["100", "101", "102"].contains(code) ? .unauthorized : .decoding(attributes["description"] ?? code)
        case "enclosure":
            if let url = attributes["url"] { take(link: url) }
            if current?.size == 0, let length = attributes["length"].flatMap(Int64.init) { current?.size = length }
        case "torznab:attr", "newznab:attr", "attr":
            guard let name = attributes["name"]?.lowercased(), let value = attributes["value"] else { return }
            switch name {
            case "seeders": current?.seeders = Int(value) ?? 0
            case "peers": current?.peers = Int(value) ?? 0
            case "size": if current?.size == 0 { current?.size = Int64(value) ?? 0 }
            case "infohash": current?.infoHash = value
            case "magneturl": current?.magnet = value
            default: break
            }
        case "jackettindexer", "prowlarrindexer":
            current?.indexer = attributes["id"]
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch element {
        case "item":
            if let current, !current.title.isEmpty { items.append(current) }
            current = nil
        case "title": current?.title = value
        case "size": if let size = Int64(value) { current?.size = size }
        case "link": take(link: value)
        case "guid": if value.hasPrefix("magnet:") { take(link: value) }
        case "comments": current?.page = URL(string: value)
        case "pubDate": current?.published = Self.dates.date(from: value)
        case "jackettindexer", "prowlarrindexer": if !value.isEmpty { current?.indexer = value }
        case "indexer": if current?.indexer == nil, !value.isEmpty { current?.indexer = value }
        default: break
        }
        text = ""
    }

    private func take(link: String) {
        if link.lowercased().hasPrefix("magnet:") {
            current?.magnet = link
        } else if current?.download == nil, let url = URL(string: link), url.scheme?.hasPrefix("http") == true {
            current?.download = url
        }
    }

    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter
    }()
}
