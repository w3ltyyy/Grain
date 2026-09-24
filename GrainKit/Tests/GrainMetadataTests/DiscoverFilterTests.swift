import XCTest
@testable import GrainMetadata

final class DiscoverFilterTests: XCTestCase {
    private func value(_ items: [URLQueryItem], _ name: String) -> String? {
        items.first { $0.name == name }?.value
    }

    func testGenresUseKindSpecificIDsJoinedAsAny() {
        let filter = DiscoverFilter(genres: [.init(movie: 35, show: 35), .init(movie: 10749, show: nil)])
        XCTAssertEqual(value(filter.query(for: .movie), "with_genres"), "35|10749")
        XCTAssertEqual(value(filter.query(for: .tv), "with_genres"), "35")
    }

    func testKindWithoutMatchingGenreIsSkipped() {
        let horror = DiscoverFilter(genres: [.init(movie: 27, show: nil)])
        XCTAssertTrue(horror.applies(to: .movie))
        XCTAssertFalse(horror.applies(to: .tv))
    }

    func testYearsUseRightDateField() {
        let filter = DiscoverFilter(years: 1990...1999)
        let movie = filter.query(for: .movie)
        XCTAssertEqual(value(movie, "primary_release_date.gte"), "1990-01-01")
        XCTAssertEqual(value(movie, "primary_release_date.lte"), "1999-12-31")
        XCTAssertEqual(value(filter.query(for: .tv), "first_air_date.gte"), "1990-01-01")
    }

    func testRatingSortNeedsManyVotesButCountryRelaxesIt() {
        let best = DiscoverFilter(sort: .rating)
        XCTAssertEqual(value(best.query(for: .movie), "sort_by"), "vote_average.desc")
        XCTAssertEqual(value(best.query(for: .movie), "vote_count.gte"), "500")
        let korean = DiscoverFilter(country: "KR", sort: .rating)
        XCTAssertEqual(value(korean.query(for: .tv), "with_origin_country"), "KR")
        XCTAssertEqual(value(korean.query(for: .tv), "vote_count.gte"), "125")
    }

    func testEmptiness() {
        XCTAssertTrue(DiscoverFilter().isEmpty)
        XCTAssertFalse(DiscoverFilter(minRating: 7).isEmpty)
        XCTAssertEqual(value(DiscoverFilter(minRating: 7).query(for: .movie), "vote_average.gte"), "7.0")
    }
}
