import XCTest
import GrainCore
@testable import GrainIndexers

/// Перегруженный источник: поиск дожидается ответа и не спрашивает дважды.
final class SlowSourceTests: XCTestCase {

    /// Отвечает по-своему на каждый поисковый запрос.
    final class StubProtocol: URLProtocol {
        struct Answer { var delay: TimeInterval = 0; var body = "{}"; var failure: URLError.Code? }
        nonisolated(unsafe) static var answers: [String: Answer] = [:]
        nonisolated(unsafe) static var calls: [String] = []
        static let lock = NSLock()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let term = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "search" }?.value ?? ""
            Self.lock.lock()
            Self.calls.append(term)
            let answer = Self.answers[term] ?? Answer()
            Self.lock.unlock()
            nonisolated(unsafe) let me = self
            DispatchQueue.global().asyncAfter(deadline: .now() + answer.delay) {
                if let code = answer.failure {
                    me.client?.urlProtocol(me, didFailWithError: URLError(code))
                    return
                }
                let response = HTTPURLResponse(url: me.request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                me.client?.urlProtocol(me, didReceive: response, cacheStoragePolicy: .notAllowed)
                me.client?.urlProtocol(me, didLoad: Data(answer.body.utf8))
                me.client?.urlProtocolDidFinishLoading(me)
            }
        }

        override func stopLoading() {}
    }

    override func setUp() {
        StubProtocol.answers = [:]
        StubProtocol.calls = []
    }

    private func indexer(cache: JacRedCache? = nil, hedge: Duration = .milliseconds(100)) -> JacRedIndexer {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return JacRedIndexer(baseURL: URL(string: "https://example.org")!, session: URLSession(configuration: configuration),
                             attempts: 2, cache: cache, hedge: hedge)
    }

    private let query = IndexerQuery(imdbID: "tt1375666", title: "Начало", originalTitle: "Inception", year: 2010)

    private func torrents(_ count: Int, from start: Int = 0) -> String {
        let list = (start..<(start + count)).map { n in
            let hash = String(format: "%040X", n + 1)
            return #"{"tracker":"rutor","title":"Начало / Inception (2010) BDRip 1080p \#(n)","size":\#(8_000_000_000 + n * 50_000_000),"sid":5,"pir":1,"relased":2010,"magnet":"magnet:?xt=urn:btih:\#(hash)"}"#
        }
        return "[" + list.joined(separator: ",") + "]"
    }

    func testTitlesAnswerWhenIdentifierFails() async throws {
        StubProtocol.answers["tt1375666"] = .init(failure: .timedOut)
        StubProtocol.answers["Начало"] = .init(body: torrents(3))
        let found = try await indexer().search(query)
        XCTAssertEqual(found.count, 3)
    }

    func testTimeoutIsNotRepeated() async {
        StubProtocol.answers["tt1375666"] = .init(failure: .timedOut)
        StubProtocol.answers["Начало"] = .init(failure: .timedOut)
        StubProtocol.answers["Inception"] = .init(failure: .timedOut)
        do {
            _ = try await indexer().search(query)
            XCTFail("должна быть ошибка")
        } catch {
            XCTAssertEqual(StubProtocol.calls.filter { $0 == "tt1375666" }.count, 1)
        }
    }

    func testSlowIdentifierDoesNotDelayTitles() async throws {
        StubProtocol.answers["tt1375666"] = .init(delay: 0.8, body: torrents(2))
        StubProtocol.answers["Начало"] = .init(delay: 0.6, body: torrents(3, from: 10))
        let started = Date()
        let found = try await indexer().search(query)
        XCTAssertEqual(found.count, 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.2)
    }

    func testEnoughByIdentifierSkipsTitles() async throws {
        StubProtocol.answers["tt1375666"] = .init(body: torrents(12))
        _ = try await indexer(hedge: .seconds(5)).search(query)
        XCTAssertEqual(StubProtocol.calls, ["tt1375666"])
    }

    func testRepeatedSearchUsesCache() async throws {
        StubProtocol.answers["tt1375666"] = .init(delay: 0.1, body: torrents(12))
        let indexer = indexer(cache: JacRedCache(), hedge: .seconds(5))
        let query = self.query
        async let first = indexer.search(query)
        async let second = indexer.search(query)
        _ = try await (first, second)
        _ = try await indexer.search(query)
        XCTAssertEqual(StubProtocol.calls.count, 1)
    }

    func testStaleAnswerCoversOutage() async throws {
        StubProtocol.answers["tt1375666"] = .init(body: torrents(12))
        let indexer = indexer(cache: JacRedCache(freshness: 0), hedge: .seconds(5))
        _ = try await indexer.search(query)
        StubProtocol.answers["tt1375666"] = .init(failure: .timedOut)
        let found = try await indexer.search(query)
        XCTAssertEqual(found.count, 12)
    }

    /// Уход с карточки ждать ответа не заставляет, но ответ не пропадает.
    func testCancelledSearchLeavesQuickly() async throws {
        StubProtocol.answers["tt1375666"] = .init(delay: 1, body: torrents(12))
        let indexer = indexer(cache: JacRedCache(), hedge: .seconds(5))
        let query = self.query
        let task = Task { try await indexer.search(query) }
        try await Task.sleep(for: .milliseconds(200))
        let started = Date()
        task.cancel()
        _ = try? await task.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        try await Task.sleep(for: .milliseconds(1200))
        let found = try await indexer.search(query)
        XCTAssertEqual(found.count, 12)
        XCTAssertEqual(StubProtocol.calls.count, 1)
    }

    func testFastSourceDoesNotWaitForSlowOne() async throws {
        struct Fixed: Indexer {
            let id: String
            let delay: Duration
            let found: [TorrentCandidate]
            var displayName: String { id }
            func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
                try await Task.sleep(for: delay)
                return found
            }
            func health() async -> IndexerHealth {
                IndexerHealth(isReachable: true, requiresAPIKey: false, version: nil, databaseUpdatedAt: nil)
            }
        }
        let candidate = TorrentCandidate(
            infoHash: InfoHash(String(repeating: "A", count: 40))!, title: "Начало", tracker: .rutor,
            magnet: "magnet:?xt=urn:btih:" + String(repeating: "A", count: 40),
            sizeBytes: 1, seeders: 1, leechers: 0, parsed: .init()
        )
        let all = AggregateIndexer([Fixed(id: "fast", delay: .zero, found: [candidate]),
                                    Fixed(id: "slow", delay: .seconds(30), found: [])], grace: .milliseconds(200))
        let started = Date()
        let found = try await all.search(query)
        XCTAssertEqual(found.count, 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    // MARK: - Статус источника

    private var stubbed: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    private let source = SourceConfig(kind: .jacred, name: "test", address: "https://example.org")

    /// Меряется поиск, и ровно одним запросом.
    func testStatusMeasuresSearch() async throws {
        StubProtocol.answers["tt1727587"] = .init(delay: 0.3, body: torrents(1))
        let status = await source.measure(apiKey: nil, session: stubbed)
        guard case .responding(let seconds) = status else { return XCTFail("\(String(describing: status))") }
        XCTAssertGreaterThan(seconds, 0.25)
        XCTAssertEqual(StubProtocol.calls, ["tt1727587"])
    }

    func testStatusFailsWhenSearchFails() async {
        StubProtocol.answers["tt1727587"] = .init(failure: .timedOut)
        let status = await source.measure(apiKey: nil, session: stubbed)
        XCTAssertEqual(status, .failed)
    }

    func testEmptyAnswerIsStillAnAnswer() async {
        StubProtocol.answers["tt1727587"] = .init(body: "[]")
        guard case .responding = await source.measure(apiKey: nil, session: stubbed) else { return XCTFail() }
    }

    func testSlowThreshold() {
        XCTAssertEqual(SourceStatus(seconds: 12), .slow(12))
        XCTAssertEqual(SourceStatus(seconds: 2), .responding(2))
    }
}
