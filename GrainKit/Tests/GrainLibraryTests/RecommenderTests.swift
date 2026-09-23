import XCTest
import GrainCore
import GrainMetadata
@testable import GrainLibrary

final class RecommenderTests: XCTestCase {

    private let candidate = TorrentCandidate(
        infoHash: InfoHash("70BDA67CE708384C254F8DD8367672876E0DD756")!,
        title: "Раздача", tracker: .rutracker, magnet: "magnet:?xt=urn:btih:3c4e",
        sizeBytes: 1, seeders: 1, leechers: 0, parsed: ParsedRelease()
    )

    private func item(_ id: Int, _ kind: MediaKind = .movie, genres: [Int] = [18], vote: Double = 7) -> MediaSummary {
        MediaSummary(id: id, kind: kind, title: "Т\(id)", originalTitle: "T\(id)", overview: "",
                     posterPath: "/p\(id).jpg", backdropPath: nil, date: "2020-01-01",
                     voteAverage: vote, genreIDs: genres)
    }

    private func watched(_ item: MediaSummary, fraction: Double, daysAgo: Double = 1, now: Date) -> WatchProgress {
        WatchProgress(
            titleKey: "\(item.kind.rawValue):\(item.id)", item: item, title: item.title,
            season: nil, episode: nil, position: 6000 * fraction, duration: 6000,
            updatedAt: now.addingTimeInterval(-daysAgo * 86_400), candidate: candidate, voice: nil
        )
    }

    private let now = Date()

    func testWatchedAndDismissedAreNeverRecommended() {
        var history = WatchHistory()
        let seen = item(1)
        history.record(watched(seen, fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        let ranked = Recommender().rank(
            .init(bySeed: [(seen, [seen, item(2), item(3)])]),
            taste: taste, dismissed: ["movie:3"]
        )
        XCTAssertEqual(ranked.map(\.item.id), [2])
    }

    func testAgreementBetweenSeedsWins() {
        var history = WatchHistory()
        let a = item(1), b = item(2)
        history.record(watched(a, fraction: 1, now: now))
        history.record(watched(b, fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        // 11 — первый у одного зерна; 12 — второй, но у обоих.
        let ranked = Recommender().rank(
            .init(bySeed: [(a, [item(11), item(12)]), (b, [item(13), item(12)])]),
            taste: taste
        )
        XCTAssertEqual(ranked.first?.item.id, 12)
    }

    func testLovedGenresBeatAbandonedOnes() {
        var history = WatchHistory()
        history.record(watched(item(1, genres: [80]), fraction: 1, now: now))
        history.record(watched(item(2, genres: [35]), fraction: 0.03, daysAgo: 10, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        XCTAssertGreaterThan(taste.genres[80] ?? 0, 0)
        XCTAssertLessThan(taste.genres[35] ?? 0, 0)

        let crime = item(21, genres: [80]), comedy = item(22, genres: [35])
        let ranked = Recommender().rank(.init(trending: [comedy, crime]), taste: taste)
        XCTAssertEqual(ranked.first?.item.id, 21)
        XCTAssertEqual(ranked.first?.reason, .genre(80))
    }

    func testReasonNamesTheSeed() {
        var history = WatchHistory()
        let seed = item(1, .tv)
        history.record(watched(seed, fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        let ranked = Recommender().rank(.init(bySeed: [(seed, [item(5)])]), taste: taste)
        XCTAssertEqual(ranked.first?.reason, .because(seed))
    }

    func testFeedIsDiversified() {
        var history = WatchHistory()
        let a = item(1), b = item(2)
        history.record(watched(a, fraction: 1, now: now))
        history.record(watched(b, fraction: 0.6, daysAgo: 5, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        let ranked = Recommender().rank(
            .init(bySeed: [(a, (100..<106).map { item($0) }), (b, [item(200)])]),
            taste: taste, limit: 4
        )
        // Без разбавления первые четыре были бы все от первого зерна.
        XCTAssertTrue(ranked.map(\.item.id).contains(200))
    }

    func testWatchlistCountsAsInterest() {
        var list = Watchlist()
        list.toggle(item(7, genres: [878]), now: now)
        let taste = TasteProfile(history: WatchHistory(), watchlist: list, now: now)
        XCTAssertEqual(taste.seeds.first?.item.id, 7)
        XCTAssertEqual(taste.favoriteGenres, [878])
        XCTAssertTrue(taste.known.contains("movie:7"))
    }

    func testSummaryWithoutGenresStillDecodes() throws {
        let old = #"{"id":1,"kind":"movie","title":"А","originalTitle":"A","overview":"","voteAverage":7}"#
        let decoded = try JSONDecoder().decode(MediaSummary.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.genreIDs, [])
    }
}
