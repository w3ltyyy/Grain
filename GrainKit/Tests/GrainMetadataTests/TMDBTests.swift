import XCTest
@testable import GrainMetadata

/// Разбор настоящих ответов TMDB, снятых в фикстуры.
final class TMDBTests: XCTestCase {

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: "json")
        )
        return try Data(contentsOf: url)
    }

    // MARK: - Карточки

    /// Всё, что карточка отдаёт дальше по цепочке: IMDb-ID для точного
    /// поиска раздач и хронометраж для восстановления разрешения.
    func testMovieCarriesWhatTheIndexerNeeds() throws {
        let raw: RawMovie = try TMDBClient.decode(fixture("movie-interstellar"))
        let movie = raw.details

        XCTAssertEqual(movie.summary.title, "Интерстеллар")
        XCTAssertEqual(movie.summary.originalTitle, "Interstellar")
        XCTAssertEqual(movie.summary.year, 2014)
        XCTAssertEqual(movie.imdbID, "tt0816692")
        XCTAssertEqual(movie.runtime, 169)
        XCTAssertFalse(movie.genres.isEmpty)
        XCTAssertFalse(movie.cast.isEmpty)
        XCTAssertLessThanOrEqual(movie.cast.count, 20)
    }

    func testShowSkipsSpecialsSeason() throws {
        let raw: RawShow = try TMDBClient.decode(fixture("tv-breakingbad"))
        let show = raw.details

        XCTAssertEqual(show.summary.title, "Во все тяжкие")
        XCTAssertEqual(show.imdbID, "tt0903747")
        XCTAssertEqual(show.numberOfEpisodes, 62)
        XCTAssertEqual(show.regularSeasons.map(\.seasonNumber), [1, 2, 3, 4, 5])
    }

    /// Поле `episode_run_time` у сериала TMDB больше не заполняет,
    /// поэтому хронометраж берётся из серий сезона.
    func testSeasonRuntimeComesFromEpisodes() throws {
        let raw: RawSeason = try TMDBClient.decode(fixture("tv-breakingbad-s1"))
        let season = SeasonDetails(seasonNumber: raw.seasonNumber, episodes: raw.episodes ?? [])

        XCTAssertEqual(season.episodes.count, 7)
        XCTAssertEqual(season.episodes.first?.name, "Пилот")
        let runtime = try XCTUnwrap(season.typicalRuntime)
        XCTAssertTrue((40...65).contains(runtime), "типичная серия: \(runtime) мин")
    }

    // MARK: - Ленты

    func testTrendingMixesMoviesAndShows() throws {
        let page: RawPage = try TMDBClient.decode(fixture("trending"))
        let items = page.results.compactMap { $0.summary(defaultKind: nil) }

        XCTAssertGreaterThan(items.count, 15)
        XCTAssertTrue(items.contains { $0.kind == .movie })
        XCTAssertTrue(items.contains { $0.kind == .tv })
        XCTAssertTrue(items.allSatisfy { !$0.title.isEmpty })
    }

    /// Списки фильмов и сериалов не несут `media_type` — вид подставляется
    /// из того, какой список запрашивали.
    func testTypedListsGetKindFromEndpoint() throws {
        let movies: RawPage = try TMDBClient.decode(fixture("movie-popular"))
        XCTAssertTrue(movies.results.compactMap { $0.summary(defaultKind: .movie) }
            .allSatisfy { $0.kind == .movie })

        let shows: RawPage = try TMDBClient.decode(fixture("tv-popular"))
        let parsed = shows.results.compactMap { $0.summary(defaultKind: .tv) }
        XCTAssertFalse(parsed.isEmpty)
        XCTAssertTrue(parsed.allSatisfy { $0.kind == .tv })
    }

    func testSearchDropsPeople() throws {
        let json = #"""
        {"results":[
          {"id":1,"media_type":"movie","title":"Интерстеллар","original_title":"Interstellar"},
          {"id":2,"media_type":"person","name":"Кристофер Нолан"},
          {"id":3,"media_type":"tv","name":"Сериал","original_name":"Show"}
        ]}
        """#
        let page: RawPage = try TMDBClient.decode(Data(json.utf8))
        let items = page.results.compactMap { $0.summary(defaultKind: nil) }
        XCTAssertEqual(items.map(\.id), [1, 3])
    }

    /// Каталог охотно присылает `null` и пустые строки. Один такой тайтл
    /// не должен ронять всю ленту.
    func testTolerantToNullsAndEmptyDates() throws {
        let json = #"""
        {"results":[{"id":9,"media_type":"movie","title":"X","overview":null,
          "poster_path":null,"release_date":"","vote_average":null}]}
        """#
        let page: RawPage = try TMDBClient.decode(Data(json.utf8))
        let item = try XCTUnwrap(page.results.first?.summary(defaultKind: nil))
        XCTAssertNil(item.date)
        XCTAssertNil(item.year)
        XCTAssertEqual(item.overview, "")
    }

    func testYearIsSplitFromQuery() {
        XCTAssertEqual(TMDBClient.splitYear("Интерстеллар 2014").text, "Интерстеллар")
        XCTAssertEqual(TMDBClient.splitYear("Интерстеллар 2014").year, 2014)
        XCTAssertNil(TMDBClient.splitYear("Интерстеллар").year)
        // Фильм «1917» — это название, а не год.
        XCTAssertEqual(TMDBClient.splitYear("1917").text, "1917")
        XCTAssertNil(TMDBClient.splitYear("1917").year)
        XCTAssertEqual(TMDBClient.splitYear("Бегущий по лезвию 2049").year, 2049)
    }

    // MARK: - Картинки

    func testImageURLs() {
        let images = TMDBImages()
        XCTAssertEqual(
            images.url("/vReLRjDV9XPhiOSEW7QWow4DXwf.jpg", .poster)?.absoluteString,
            "https://image.tmdb.org/t/p/w342/vReLRjDV9XPhiOSEW7QWow4DXwf.jpg"
        )
        XCTAssertNil(images.url(nil, .poster))
        XCTAssertNil(images.url("", .poster))

        let mirror = TMDBImages(base: CatalogMirror.lampa.images)
        XCTAssertEqual(mirror.url("/a.jpg", .backdrop)?.host, "imagetmdb.com")
    }

    func testMissingTokenFailsClearly() async {
        do {
            _ = try await TMDBClient(token: "").trending()
            XCTFail("ожидалась ошибка")
        } catch {
            XCTAssertEqual(error as? TMDBClient.TMDBError, .missingToken)
        }
    }

    // MARK: - Логотипы

    /// Русская надпись важнее английской с лучшей оценкой; векторные и
    /// вертикальные пропускаются.
    func testLogoPrefersRussianRasterWide() throws {
        let json = """
        {"logos": [
          {"file_path": "/en.png", "iso_639_1": "en", "vote_average": 9, "aspect_ratio": 3.2},
          {"file_path": "/ru.svg", "iso_639_1": "ru", "vote_average": 8, "aspect_ratio": 3},
          {"file_path": "/ru-tall.png", "iso_639_1": "ru", "vote_average": 7, "aspect_ratio": 0.9},
          {"file_path": "/ru.png", "iso_639_1": "ru", "vote_average": 2, "aspect_ratio": 2.4},
          {"file_path": "/de.png", "iso_639_1": "de", "vote_average": 10, "aspect_ratio": 3}
        ]}
        """
        let raw: RawImages = try TMDBClient.decode(Data(json.utf8))
        XCTAssertEqual(TMDBClient.pickLogo(raw.logos ?? []), "/ru.png")
    }

    func testLogoFallsBackToEnglishThenNone() throws {
        let english: RawImages = try TMDBClient.decode(Data("""
        {"logos": [{"file_path": "/x.png", "iso_639_1": null, "vote_average": 9, "aspect_ratio": 3},
                   {"file_path": "/en.png", "iso_639_1": "en", "vote_average": 1, "aspect_ratio": 3}]}
        """.utf8))
        XCTAssertEqual(TMDBClient.pickLogo(english.logos ?? []), "/en.png")
        XCTAssertNil(TMDBClient.pickLogo([]))
    }
}
