import XCTest
@testable import GrainMetadata

/// Возрастной порог: рейтинги разных стран и ленты под него.
final class AgeGateTests: XCTestCase {

    func testRussianRatingComesFirst() {
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["PG-13"], "RU": ["16+"]], genres: [28]), 16)
        XCTAssertEqual(AgeGate.age(ratings: ["RU": ["0+", "6+"]], genres: []), 6)
        XCTAssertEqual(AgeGate.age(ratings: ["RU": [""], "US": ["", "R"]], genres: [35]), 18)
    }

    func testAmericanRatings() {
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["G"]], genres: [16]), 0)
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["PG"]], genres: [16, 10751]), 6)
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["PG"]], genres: [35]), 12)
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["PG-13"]], genres: [12]), 12)
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["PG-13"]], genres: [27]), 16)
        XCTAssertEqual(AgeGate.age(ratings: ["US": ["TV-MA"]], genres: [16]), 18)
        XCTAssertNil(AgeGate.age(ratings: ["US": ["NR"]], genres: [16]))
    }

    func testOtherCountries() {
        XCTAssertEqual(AgeGate.age(ratings: ["GB": ["U"]], genres: []), 0)
        XCTAssertEqual(AgeGate.age(ratings: ["GB": ["12A"]], genres: []), 12)
        XCTAssertEqual(AgeGate.age(ratings: ["DE": ["16"]], genres: []), 16)
        XCTAssertNil(AgeGate.age(ratings: ["KR": ["ALL"]], genres: []))
        XCTAssertEqual(AgeGate.age(ratings: ["TR": ["13+"], "BR": ["14"], "IT": ["BA"]], genres: [18, 10751]), 14)
    }

    /// «Гриффины» — тоже мультфильм.
    func testUnratedIsAllowedOnlyWhenFamily() {
        XCTAssertEqual(AgeGate.ageWithoutRating(genres: [16, 10762]), 6)
        XCTAssertEqual(AgeGate.ageWithoutRating(genres: [16, 35]), 18)
        XCTAssertEqual(AgeGate.ageWithoutRating(genres: [10751, 27]), 18)
        XCTAssertEqual(AgeGate.ageWithoutRating(genres: [18, 10751]), 18)
        XCTAssertEqual(AgeGate.ageWithoutRating(genres: []), 18)
    }

    func testFeedsAreRewritten() {
        let trending = AgeGate.rewrite("trending/all/week", kind: nil, query: [], limit: 6)
        XCTAssertEqual(trending.map(\.path), ["discover/movie", "discover/tv"])
        let movies = trending[0].query
        XCTAssertTrue(movies.contains(URLQueryItem(name: "certification.lte", value: "PG")))
        // Без нижней границы сюда попадают фильмы без рейтинга.
        XCTAssertTrue(movies.contains(URLQueryItem(name: "certification.gte", value: "G")))
        XCTAssertTrue(trending[1].query.contains(URLQueryItem(name: "with_genres", value: "10762|10751")))

        let page = AgeGate.rewrite("movie/popular", kind: .movie, query: [URLQueryItem(name: "page", value: "3")], limit: 12)
        XCTAssertTrue(page[0].query.contains(URLQueryItem(name: "page", value: "3")))
        XCTAssertTrue(page[0].query.contains(URLQueryItem(name: "certification.lte", value: "PG-13")))

        let related = AgeGate.rewrite("movie/1/recommendations", kind: .movie, query: [], limit: 6)
        XCTAssertEqual(related.map(\.path), ["movie/1/recommendations"])
    }

    private func item(_ id: Int, _ kind: MediaKind = .movie) -> MediaSummary {
        MediaSummary(id: id, kind: kind, title: "t", originalTitle: "t", overview: "", posterPath: nil,
                     backdropPath: nil, date: nil, voteAverage: 0)
    }

    func testKnownDependsOnLimit() {
        let gate = AgeGate(storageKey: nil)
        XCTAssertEqual(gate.known(item(1)), true)
        gate.limit = 6
        XCTAssertNil(gate.known(item(1)))
        gate.remember(12, for: item(1))
        XCTAssertEqual(gate.known(item(1)), false)
        gate.limit = 12
        XCTAssertEqual(gate.known(item(1)), true)
        // Фильм и сериал с одним номером — разные.
        XCTAssertNil(gate.known(item(1, .tv)))
    }

    func testInterleave() {
        let mixed = AgeGate.interleave([[item(1), item(2)], [item(3, .tv), item(4, .tv), item(5, .tv)]])
        XCTAssertEqual(mixed.map(\.id), [1, 3, 2, 4, 5])
    }

    /// Не узнали возраст — не показываем.
    func testUnreachableCatalogHidesEverything() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Offline.self]
        let gate = AgeGate(storageKey: nil)
        gate.limit = 12
        let client = TMDBClient(token: "x", session: URLSession(configuration: configuration), age: gate)
        let shown = await client.allowed([item(1), item(2)])
        XCTAssertTrue(shown.isEmpty)
        let allowed = await client.allows(item(1))
        XCTAssertFalse(allowed)
    }

    final class Offline: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        override func stopLoading() {}
    }
}
