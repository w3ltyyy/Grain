import XCTest
import GrainCore
@testable import GrainIndexers

/// Поиск по названию добавляет раздачи, не привязанные к IMDb, — и не
/// должен подмешать одноимённый чужой тайтл.
final class JacRedPlausibilityTests: XCTestCase {
    private func raw(_ title: String, year: Int?) -> JacRedTorrent {
        JacRedTorrent(tracker: "rutracker", url: nil, title: title, size: 1, createTime: nil, updateTime: nil,
                      sid: 1, pir: 0, magnet: "", name: nil, originalname: nil, relased: year,
                      quality: nil, voices: nil, seasons: nil, types: nil)
    }

    func testSeriesKeepsLaterSeasonsDropsOlderNamesake() {
        let fargo = IndexerQuery(title: "Фарго", originalTitle: "Fargo", year: 2014, mediaType: .series)
        XCTAssertTrue(JacRedIndexer.plausible(raw("Фарго / Сезон 5", year: 2023), for: fargo, alone: false))
        XCTAssertTrue(JacRedIndexer.plausible(raw("Фарго / Сезон 1", year: 0), for: fargo, alone: false))
        XCTAssertFalse(JacRedIndexer.plausible(raw("Фарго (1996)", year: 1996), for: fargo, alone: false))
    }

    func testMovieNeedsMatchingYear() {
        let dune = IndexerQuery(title: "Дюна", originalTitle: "Dune", year: 2021, mediaType: .movie)
        XCTAssertTrue(JacRedIndexer.plausible(raw("Дюна / Dune", year: 2021), for: dune, alone: false))
        XCTAssertFalse(JacRedIndexer.plausible(raw("Дюна / Dune", year: 1984), for: dune, alone: false))
        XCTAssertTrue(JacRedIndexer.plausible(raw("Дюна / Dune (2021) WEB-DL", year: 0), for: dune, alone: false))
        XCTAssertFalse(JacRedIndexer.plausible(raw("Дюна / Dune BDRip", year: 0), for: dune, alone: false))
    }
}
