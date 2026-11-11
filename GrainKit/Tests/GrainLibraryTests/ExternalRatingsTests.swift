import XCTest
@testable import GrainMetadata

final class ExternalRatingsTests: XCTestCase {
    func testParsesBothRatings() {
        let xml = #"<?xml version="1.0" encoding="WINDOWS-1251" standalone="yes"?><rating><kp_rating num_vote="1213827">8.685</kp_rating><imdb_rating num_vote="2632521">8.7</imdb_rating></rating>"#
        let r = ExternalRatings.parse(xml)
        XCTAssertEqual(r.kinopoisk ?? 0, 8.685, accuracy: 0.001)
        XCTAssertEqual(r.kinopoiskVotes, 1_213_827)
        XCTAssertEqual(r.imdb ?? 0, 8.7, accuracy: 0.001)
        XCTAssertEqual(r.imdbVotes, 2_632_521)
    }

    /// Новинка без оценок: нули — это «ещё нет», а не ноль баллов.
    func testZeroMeansNoRating() {
        let r = ExternalRatings.parse(#"<rating><kp_rating num_vote="0">0</kp_rating></rating>"#)
        XCTAssertNil(r.kinopoisk)
        XCTAssertNil(r.imdb)
        XCTAssertTrue(r.isEmpty)
    }
}
