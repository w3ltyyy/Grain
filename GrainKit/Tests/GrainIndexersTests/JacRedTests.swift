import XCTest
import GrainCore
@testable import GrainIndexers

/// Разбор ответа JacRed, сохранённого в фикстуру. Ссылки и хеши обезличены.
/// Сеть в тестах не используется: живая проверка вынесена в `LiveTests`.
final class JacRedTests: XCTestCase {

    private func load(_ name: String) throws -> [JacRedTorrent] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: "json")
        )
        return try JSONDecoder().decode([JacRedTorrent].self, from: Data(contentsOf: url))
    }

    private let indexer = JacRedIndexer(baseURL: URL(string: "https://example.invalid")!)

    func testDecodesLiveResponse() throws {
        let raw = try load("jacred-interstellar")
        XCTAssertEqual(raw.count, 203)
        XCTAssertTrue(raw.allSatisfy { !$0.magnet.isEmpty })
        XCTAssertTrue(raw.allSatisfy { $0.size > 0 })
    }

    /// Пустую выдачу JacRed отдаёт пустым объектом, а не массивом.
    /// Это должно значить «ничего не нашлось», а не «сломанный ответ».
    func testEmptyObjectMeansNoResults() throws {
        XCTAssertEqual(try JacRedIndexer.decodeResults(Data("{}".utf8)).count, 0)
        XCTAssertEqual(try JacRedIndexer.decodeResults(Data("[]".utf8)).count, 0)
        XCTAssertThrowsError(try JacRedIndexer.decodeResults(Data(#"{"error":"bad key"}"#.utf8)))
        XCTAssertThrowsError(try JacRedIndexer.decodeResults(Data("<html>".utf8)))
    }

    /// Индексатор отдаёт две разные формы даты в соседних полях одного
    /// объекта, и обе должны разбираться.
    func testParsesBothDateFormats() {
        XCTAssertNotNil(JacRedDate.parse("2015-03-17T00:00:00"))
        XCTAssertNotNil(JacRedDate.parse("2026-03-11T12:54:52.5907688Z"))
        XCTAssertNil(JacRedDate.parse(nil))
        XCTAssertNil(JacRedDate.parse(""))
    }

    func testConvertsToCandidates() throws {
        let raw = try load("jacred-interstellar")
        let query = IndexerQuery(
            imdbID: "tt0816692", title: "Интерстеллар",
            originalTitle: "Interstellar", mediaType: .movie, runtimeMinutes: 169
        )
        let candidates = raw.compactMap { indexer.convert($0, query: query) }

        XCTAssertEqual(candidates.count, raw.count, "магнит должен разбираться у всех")
        // Хронометраж известен, поэтому разрешение восстанавливается везде.
        XCTAssertTrue(candidates.allSatisfy { $0.parsed.resolution != nil })
    }

    /// Живой замер: 203 результата содержат всего 128 уникальных раздач,
    /// то есть 37% выдачи — дубли.
    func testDeduplicationMatchesLiveNumbers() throws {
        let raw = try load("jacred-interstellar")
        let query = IndexerQuery(imdbID: "tt0816692", title: "Интерстеллар", runtimeMinutes: 169)
        let candidates = raw.compactMap { indexer.convert($0, query: query) }

        let byHash = Deduplicator(mergesLookalikes: false)(candidates)
        XCTAssertEqual(byHash.count, 128, "дублей по infohash")
        XCTAssertLessThan(Deduplicator()(candidates).count, byHash.count,
                          "мягкое слияние должно схлопывать перезаливы")
    }

    /// Слияние не должно терять статистику: если один трекер отдал сиды,
    /// а другой нет, остаться должно большее значение.
    func testMergeKeepsBestStatistics() throws {
        let raw = try load("jacred-interstellar")
        let query = IndexerQuery(imdbID: "tt0816692", title: "Интерстеллар", runtimeMinutes: 169)
        let candidates = raw.compactMap { indexer.convert($0, query: query) }

        var bySeeders: [InfoHash: Int] = [:]
        for c in candidates { bySeeders[c.infoHash] = max(bySeeders[c.infoHash] ?? 0, c.seeders) }

        for merged in Deduplicator(mergesLookalikes: false)(candidates) {
            XCTAssertEqual(merged.seeders, bySeeders[merged.infoHash], merged.title)
        }
    }

    /// Пак из нескольких сезонов делит размер на все их серии. Иначе
    /// битрейт и разрешение завышаются во столько раз, сколько сезонов.
    func testMultiSeasonPackDividesSizeAcrossAllSeasons() throws {
        let raw = try load("jacred-breakingbad")
        let query = IndexerQuery(
            imdbID: "tt0903747", title: "Во все тяжкие",
            mediaType: .series, runtimeMinutes: 47, episodesInSeason: 13
        )
        let packs = raw.filter { ($0.seasons ?? []).count >= 5 }
        XCTAssertFalse(packs.isEmpty, "в фикстуре нет паков на все сезоны")

        for pack in packs.prefix(10) {
            guard let candidate = indexer.convert(pack, query: query),
                  candidate.parsed.resolutionConfidence == .inferred,
                  let resolution = candidate.parsed.resolution else { continue }
            // 62 серии по 47 минут: даже крупный пак не тянет на 4K.
            let perEpisodeGB = Double(pack.size) / 1e9 / Double(13 * candidate.parsed.seasons.count)
            if perEpisodeGB < 4 {
                XCTAssertLessThan(resolution, .uhd2160, pack.title)
            }
        }
    }

    func testSeriesFixtureParsesSeasons() throws {
        let raw = try load("jacred-breakingbad")
        let query = IndexerQuery(
            imdbID: "tt0903747", title: "Во все тяжкие",
            mediaType: .series, runtimeMinutes: 47, episodesInSeason: 13
        )
        let candidates = Deduplicator()(raw.compactMap { indexer.convert($0, query: query) })
        let withSeasons = candidates.count { !$0.parsed.seasons.isEmpty }
        XCTAssertGreaterThan(Double(withSeasons) / Double(candidates.count), 0.7)
    }
}
