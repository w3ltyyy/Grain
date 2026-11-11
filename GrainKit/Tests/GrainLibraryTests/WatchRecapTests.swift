import XCTest
import GrainCore
import GrainMetadata
@testable import GrainLibrary

final class WatchRecapTests: XCTestCase {
    private let candidate = TorrentCandidate(
        infoHash: InfoHash("70BDA67CE708384C254F8DD8367672876E0DD756")!,
        title: "Раздача", tracker: .rutracker, magnet: "magnet:?xt=urn:btih:3c4e",
        sizeBytes: 1, seeders: 1, leechers: 0, parsed: ParsedRelease()
    )

    private func item(_ id: Int, genres: [Int]) -> MediaSummary {
        MediaSummary(id: id, kind: .movie, title: "Т\(id)", originalTitle: "T\(id)", overview: "",
                     posterPath: nil, backdropPath: nil, date: "2020-01-01", voteAverage: 7, genreIDs: genres)
    }

    private func entry(_ key: String, item: MediaSummary, s: Int? = nil, e: Int? = nil,
                       minutes: Double, of total: Double, day: String) -> WatchProgress {
        let date = ISO8601DateFormatter().date(from: "\(day)T20:00:00Z")!
        return WatchProgress(titleKey: key, item: item, title: key, season: s, episode: e,
                             position: minutes * 60, duration: total * 60, updatedAt: date,
                             candidate: candidate, voice: nil)
    }

    func testCountsYearOnly() {
        var history = WatchHistory()
        let film = item(1, genres: [878])
        let show = item(2, genres: [18])
        history.record(entry("movie:1", item: film, minutes: 150, of: 150, day: "2026-03-14"))
        history.record(entry("tv:2", item: show, s: 1, e: 1, minutes: 50, of: 50, day: "2026-03-14"))
        history.record(entry("tv:2", item: show, s: 1, e: 2, minutes: 50, of: 50, day: "2026-03-15"))
        history.record(entry("movie:9", item: item(9, genres: [35]), minutes: 100, of: 100, day: "2025-12-31"))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let recap = WatchRecap(history: history, year: 2026, calendar: calendar)
        XCTAssertEqual(recap.seconds, (150 + 50 + 50) * 60)
        XCTAssertEqual(recap.movies, 1)
        XCTAssertEqual(recap.episodes, 2)
        XCTAssertEqual(recap.shows, 1)
        XCTAssertEqual(recap.topTitles.first?.item.id, 1)
        XCTAssertEqual(recap.genres.first, 878)
        XCTAssertEqual(recap.marathon?.seconds, 200 * 60, "14 марта — фильм и серия")
        XCTAssertEqual(recap.streak, 2)
    }
}
