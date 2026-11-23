import XCTest
import Synchronization
import GrainCore
@testable import GrainIndexers

/// Публичный JacRed пропадает на минуты — поиск должен уйти на зеркало
/// и дальше начинать с него.
final class MirroredIndexerTests: XCTestCase {
    private final class Stub: Indexer, @unchecked Sendable {
        let id: String
        let displayName: String
        var fails: Bool
        var results: [TorrentCandidate]
        private(set) var calls = 0
        init(_ id: String, fails: Bool, results: [TorrentCandidate] = []) {
            self.id = id; self.displayName = id; self.fails = fails; self.results = results
        }
        func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
            calls += 1
            if fails { throw IndexerError.unreachable("нет ответа") }
            return results
        }
        func health() async -> IndexerHealth {
            IndexerHealth(isReachable: !fails, requiresAPIKey: false, version: nil, databaseUpdatedAt: nil)
        }
    }

    private let one = TorrentCandidate(
        infoHash: InfoHash(String(repeating: "A", count: 40))!, title: "x", tracker: .rutracker,
        magnet: "magnet:?xt=urn:btih:" + String(repeating: "A", count: 40), sizeBytes: 1, seeders: 1, leechers: 0,
        parsed: ParsedRelease()
    )
    private let query = IndexerQuery(title: "Фильм", mediaType: .movie)

    func testDeadPrimaryFallsToMirrorAndRemembersIt() async throws {
        let dead = Stub("dead", fails: true)
        let alive = Stub("alive", fails: false, results: [one])
        let route = IndexerRoute(storageKey: nil)
        let indexer = MirroredIndexer([dead, alive], route: route)

        let first = try await indexer.search(query)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(route.preferred, 1)

        _ = try await indexer.search(query)
        XCTAssertEqual(dead.calls, 1, "второй поиск не должен снова ждать мёртвый сервер")
        XCTAssertEqual(alive.calls, 2)
    }

    func testAllDeadReportsError() async {
        let indexer = MirroredIndexer([Stub("a", fails: true), Stub("b", fails: true)], route: IndexerRoute(storageKey: nil))
        do {
            _ = try await indexer.search(query)
            XCTFail("ожидалась ошибка")
        } catch {}
    }

    func testAliveButEmptyIsNotAnError() async throws {
        let empty = Stub("empty", fails: false)
        let indexer = MirroredIndexer([Stub("dead", fails: true), empty], route: IndexerRoute(storageKey: nil))
        let found = try await indexer.search(query)
        XCTAssertEqual(found.count, 0)
    }
}
