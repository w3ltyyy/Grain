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

    private func item(_ id: Int, _ kind: MediaKind = .movie, genres: [Int] = [18], vote: Double = 7,
                      votes: Int = 1000, date: String = "2020-01-01") -> MediaSummary {
        MediaSummary(id: id, kind: kind, title: "Т\(id)", originalTitle: "T\(id)", overview: "",
                     posterPath: "/p\(id).jpg", backdropPath: nil, date: date,
                     voteAverage: vote, genreIDs: genres, voteCount: votes)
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

    // MARK: - Отклик, качество, разнообразие

    func testDismissalLowersGenreAndSeed() {
        var history = WatchHistory()
        let seed = item(1, genres: [80, 18])
        history.record(watched(seed, fraction: 1, now: now))
        let before = TasteProfile(history: history, watchlist: Watchlist(), now: now)

        var feedback = TasteFeedback()
        feedback.dismiss("movie:50", genres: [80], seed: "movie:1", now: now)
        feedback.dismiss("movie:51", genres: [80], seed: "movie:1", now: now)
        let after = TasteProfile(history: history, watchlist: Watchlist(), feedback: feedback, now: now)

        XCTAssertLessThan(after.genres[80] ?? 0, before.genres[80] ?? 0)
        XCTAssertGreaterThan(after.penalty(forSeed: "movie:1"), 0)
        // Отвергнутое не возвращается, даже если каталог предлагает его снова.
        let ranked = Recommender().rank(.init(bySeed: [(seed, [item(50), item(52)])]), taste: after, feedback: feedback)
        XCTAssertEqual(ranked.map(\.item.id), [52])
    }

    func testFatigueSinksCardsShownManyTimes() {
        var history = WatchHistory()
        let seed = item(1)
        history.record(watched(seed, fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        var feedback = TasteFeedback()
        for day in 0..<7 {
            feedback.recordShown("movie:10", genres: [18], now: now.addingTimeInterval(Double(day - 7) * 86_400))
        }
        // 10 — первый у зерна, но его пролистали семь раз; 11 — второй.
        let ranked = Recommender().rank(.init(bySeed: [(seed, [item(10), item(11)])]), taste: taste, feedback: feedback)
        XCTAssertEqual(ranked.first?.item.id, 11)
        XCTAssertGreaterThan(feedback.fatigue("movie:10", now: now), 0.5)
    }

    func testShowsAreCountedOncePerSixHours() {
        var feedback = TasteFeedback()
        feedback.recordShown("movie:1", genres: [], now: now)
        feedback.recordShown("movie:1", genres: [], now: now.addingTimeInterval(3600))
        XCTAssertEqual(feedback.exposures["movie:1"]?.shown, 1)
        feedback.recordOpened("movie:1", genres: [], now: now)
        XCTAssertEqual(feedback.fatigue("movie:1", now: now), 0)
    }

    func testFewVotesDoNotBeatManyVotes() {
        let niche = item(1, vote: 9.0, votes: 10)
        let classic = item(2, vote: 8.4, votes: 20_000)
        XCTAssertGreaterThan(Recommender.bayesian(classic), Recommender.bayesian(niche))
    }

    func testSeriesWatcherLeansToSeries() {
        var history = WatchHistory()
        for id in 1...4 { history.record(watched(item(id, .tv), fraction: 1, now: now)) }
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        XCTAssertGreaterThan(taste.kindAffinity(.tv), 0.3)
        XCTAssertLessThan(taste.kindAffinity(.movie), -0.3)
    }

    func testYearAffinityFollowsWhatWasWatched() {
        var history = WatchHistory()
        history.record(watched(item(1, date: "1994-05-01"), fraction: 1, now: now))
        history.record(watched(item(2, date: "1997-05-01"), fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        XCTAssertGreaterThan(taste.yearAffinity(1995), taste.yearAffinity(2024))
    }

    func testStrongUnfamiliarTitleBreaksTheBubble() {
        var history = WatchHistory()
        let seed = item(1, genres: [80])
        history.record(watched(seed, fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        let crime = (100..<112).map { item($0, genres: [80]) }
        let documentary = item(300, genres: [99], vote: 8.3, votes: 9000)
        let ranked = Recommender().rank(.init(bySeed: [(seed, crime)], trending: [documentary]), taste: taste, limit: 8)
        XCTAssertTrue(ranked.prefix(6).contains { $0.item.id == 300 })
    }

    func testSixthPlaceIsSomethingNew() {
        let recs = (0..<10).map { Recommendation(item: item($0, genres: [80 + $0]), score: 10 - Double($0), reason: .trending) }
        let new = Recommendation(item: recs[9].item, score: recs[9].score, reason: .explore)
        let feed = Recommender().diversify(recs, explore: [new], limit: 8)
        XCTAssertEqual(feed[5].item.id, 9)
        XCTAssertEqual(feed[5].reason, .explore)
    }

    func testSeedsRotateDailyButKeepTheStrongest() {
        var history = WatchHistory()
        for id in 1...12 { history.record(watched(item(id), fraction: 1, daysAgo: Double(id), now: now)) }
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        let monday = taste.pickSeeds(5, salt: 1).map(\.item.id)
        XCTAssertEqual(monday, taste.pickSeeds(5, salt: 1).map(\.item.id))
        XCTAssertEqual(Array(monday.prefix(3)), [1, 2, 3])
        let week = Set((1...7).flatMap { taste.pickSeeds(5, salt: UInt64($0)).map(\.item.id) })
        XCTAssertGreaterThan(week.count, 5)
    }

    func testPersonalShelfPushesWatchedDown() {
        var history = WatchHistory()
        let seen = item(1, genres: [80])
        history.record(watched(seen, fraction: 1, now: now))
        let taste = TasteProfile(history: history, watchlist: Watchlist(), now: now)
        let shelf = [seen, item(2, genres: [35]), item(3, genres: [80]), item(4, genres: [35])]
        let sorted = Recommender().personalize(shelf, taste: taste).map(\.id)
        XCTAssertEqual(sorted.last, 1)
        XCTAssertEqual(sorted.first, 3)
    }
}
