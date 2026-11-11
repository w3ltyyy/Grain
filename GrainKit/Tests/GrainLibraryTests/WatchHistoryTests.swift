import XCTest
import GrainCore
import GrainMetadata
@testable import GrainLibrary

final class WatchHistoryTests: XCTestCase {

    private let candidate = TorrentCandidate(
        infoHash: InfoHash("70BDA67CE708384C254F8DD8367672876E0DD756")!,
        title: "Раздача", tracker: .rutracker, magnet: "magnet:?xt=urn:btih:3c4e",
        sizeBytes: 1, seeders: 1, leechers: 0, parsed: ParsedRelease()
    )

    private func progress(
        _ key: String, s: Int? = nil, e: Int? = nil,
        at position: Double, of duration: Double = 3000, minutesAgo: Double = 0
    ) -> WatchProgress {
        WatchProgress(
            titleKey: key, item: nil, title: key, season: s, episode: e,
            position: position, duration: duration,
            updatedAt: Date(timeIntervalSinceNow: -minutesAgo * 60),
            candidate: candidate, voice: "LostFilm"
        )
    }

    // MARK: - Досмотрено и откуда продолжать

    func testFinishedThreshold() {
        XCTAssertTrue(progress("m", at: 2800).isFinished)          // 93%
        XCTAssertTrue(progress("m", at: 2890).isFinished)          // последние две минуты
        XCTAssertFalse(progress("m", at: 1500).isFinished)
    }

    /// Первые полминуты — ещё не начал; досмотренное — сначала.
    func testResumePosition() {
        XCTAssertNil(progress("m", at: 20).resumePosition)
        XCTAssertEqual(progress("m", at: 1500).resumePosition, 1497)
        XCTAssertNil(progress("m", at: 2900).resumePosition)
    }

    // MARK: - Лента «Продолжить»

    func testOneRowPerTitleNewestFirst() {
        var history = WatchHistory()
        history.record(progress("tv:1", s: 1, e: 2, at: 600, minutesAgo: 30))
        history.record(progress("tv:1", s: 1, e: 3, at: 900, minutesAgo: 5))
        history.record(progress("movie:2", at: 1200, minutesAgo: 10))

        let items = history.continueWatching()
        XCTAssertEqual(items.map(\.progress.titleKey), ["tv:1", "movie:2"])
        XCTAssertEqual(items.first?.progress.episode, 3, "берётся последняя серия тайтла")
    }

    /// Досмотренная серия превращается в следующую, досмотренный фильм уходит.
    func testFinishedEpisodeSuggestsNextAndFinishedMovieDisappears() {
        var history = WatchHistory()
        history.record(progress("tv:1", s: 2, e: 5, at: 2950))
        history.record(progress("movie:2", at: 2950))

        let items = history.continueWatching()
        XCTAssertEqual(items.count, 1)
        guard case .next(_, let season, let episode) = items.first else {
            return XCTFail("ожидалась следующая серия")
        }
        XCTAssertEqual(season, 2)
        XCTAssertEqual(episode, 6)
    }

    /// Открыл и сразу закрыл — это не «продолжить».
    func testBarelyStartedIsNotListed() {
        var history = WatchHistory()
        history.record(progress("movie:3", at: 10))
        XCTAssertTrue(history.continueWatching().isEmpty)
    }

    func testRecordingReplacesSameEpisode() {
        var history = WatchHistory()
        history.record(progress("tv:1", s: 1, e: 1, at: 100))
        history.record(progress("tv:1", s: 1, e: 1, at: 900))
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.progress(titleKey: "tv:1", season: 1, episode: 1)?.position, 900)
    }

    func testHistoryIsBounded() {
        var history = WatchHistory()
        for index in 0..<(WatchHistory.limit + 25) {
            history.record(progress("movie:\(index)", at: 600, minutesAgo: Double(1000 - index)))
        }
        XCTAssertEqual(history.entries.count, WatchHistory.limit)
        XCTAssertNil(history.progress(titleKey: "movie:0"), "вытесняются самые старые")
    }

    func testSurvivesEncoding() throws {
        var history = WatchHistory()
        history.record(progress("tv:1", s: 1, e: 4, at: 777))
        let data = try JSONEncoder().encode(history)
        let restored = try JSONDecoder().decode(WatchHistory.self, from: data)
        XCTAssertEqual(restored.progress(titleKey: "tv:1", season: 1, episode: 4)?.position, 777)
        XCTAssertEqual(restored.progress(titleKey: "tv:1", season: 1, episode: 4)?.candidate.infoHash,
                       candidate.infoHash)
    }

    // MARK: - Следующая серия

    func testNextEpisodeRollsOverSeason() {
        XCTAssertTrue(nextEpisode(season: 1, episode: 5, episodesInSeason: 7, lastSeason: 5)! == (1, 5))
        XCTAssertTrue(nextEpisode(season: 1, episode: 8, episodesInSeason: 7, lastSeason: 5)! == (2, 1))
        XCTAssertNil(nextEpisode(season: 5, episode: 17, episodesInSeason: 16, lastSeason: 5),
                     "после финала сериала предлагать нечего")
        XCTAssertTrue(nextEpisode(season: 3, episode: 4, episodesInSeason: nil, lastSeason: nil)! == (3, 4))
    }
}

extension WatchHistoryTests {
    func testRecentTitlesAndStats() {
        var history = WatchHistory()
        history.record(progress("tv:1", s: 1, e: 1, at: 2900, minutesAgo: 30))
        history.record(progress("tv:1", s: 1, e: 2, at: 600, minutesAgo: 5))
        history.record(progress("movie:2", at: 2990, minutesAgo: 10))

        XCTAssertEqual(history.recentTitles.map(\.titleKey), ["tv:1", "movie:2"])
        XCTAssertEqual(history.recentTitles.first?.episode, 2)
        XCTAssertEqual(history.totalWatched, 2900 + 600 + 2990)
        XCTAssertEqual(history.finishedCount.movies, 1)
        XCTAssertEqual(history.finishedCount.episodes, 1)
    }

    // MARK: - Слияние с другим устройством

    func testMergeKeepsNewestPerEpisode() {
        var mac = WatchHistory()
        mac.record(progress("tv:1", s: 1, e: 1, at: 600, minutesAgo: 30))
        var phone = WatchHistory()
        phone.record(progress("tv:1", s: 1, e: 1, at: 1800, minutesAgo: 5))
        phone.record(progress("movie:2", at: 900, minutesAgo: 10))
        mac.merge(phone, removed: [:])
        XCTAssertEqual(mac.progress(titleKey: "tv:1", season: 1, episode: 1)?.position, 1800)
        XCTAssertNotNil(mac.progress(titleKey: "movie:2"))

        // В обратную сторону старая запись не затирает новую.
        var older = WatchHistory()
        older.record(progress("tv:1", s: 1, e: 1, at: 100, minutesAgo: 60))
        mac.merge(older, removed: [:])
        XCTAssertEqual(mac.progress(titleKey: "tv:1", season: 1, episode: 1)?.position, 1800)
    }

    func testMergeRespectsRemovalUntilWatchedAgain() {
        var phone = WatchHistory()
        phone.record(progress("movie:2", at: 900, minutesAgo: 10))
        var mac = WatchHistory()
        mac.merge(phone, removed: ["movie:2": Date(timeIntervalSinceNow: -60)])
        XCTAssertNil(mac.progress(titleKey: "movie:2"), "удалили после просмотра — не возвращается")

        phone.record(progress("movie:2", at: 1000, minutesAgo: 0))
        mac.merge(phone, removed: ["movie:2": Date(timeIntervalSinceNow: -60)])
        XCTAssertNotNil(mac.progress(titleKey: "movie:2"), "посмотрели снова после удаления — вернулся")
    }

    func testWatchlistMergeUnionAndRemoval() {
        let a = MediaSummary(id: 1, kind: .movie, title: "А", originalTitle: "A", overview: "",
                             posterPath: nil, backdropPath: nil, date: "2020-01-01", voteAverage: 7, genreIDs: [])
        let b = MediaSummary(id: 2, kind: .movie, title: "Б", originalTitle: "B", overview: "",
                             posterPath: nil, backdropPath: nil, date: "2020-01-01", voteAverage: 7, genreIDs: [])
        var mac = Watchlist()
        mac.toggle(a, now: Date(timeIntervalSinceNow: -100))
        var phone = Watchlist()
        phone.toggle(b, now: Date(timeIntervalSinceNow: -50))
        phone.toggle(a, now: Date(timeIntervalSinceNow: -100))
        mac.merge(phone, removed: [:])
        XCTAssertEqual(Set(mac.items.map(\.id)), [1, 2])
        mac.merge(phone, removed: ["movie:1": Date()])
        XCTAssertEqual(mac.items.map(\.id), [2])
    }
}
