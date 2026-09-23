import XCTest
import GrainCore
@testable import GrainRelease

/// «Во все тяжкие», S3E7 включал первую серию первого сезона: файлы с
/// номерами без `S03E07` не распознавались, а ненайденная серия молча
/// заменялась первой. Здесь — живые схемы имён из раздач.
final class EpisodeLookupTests: XCTestCase {

    private func files(_ paths: [String]) -> [TorrentFile] {
        paths.enumerated().map { TorrentFile(id: $0.offset + 1, path: $0.element, length: 1_500_000_000) }
    }

    private func number(_ path: String) -> EpisodeMatcher.Number? {
        EpisodeMatcher().number(in: TorrentFile(id: 1, path: path, length: 1_500_000_000))
    }

    func testRussianSeasonAndEpisodeInFileName() {
        XCTAssertEqual(number("Во все тяжкие 3 сезон 7 серия.mkv"), .init(season: 3, episode: 7))
        XCTAssertEqual(number("Во все тяжкие. Сезон 3. Серия 07.mkv"), .init(season: 3, episode: 7))
        XCTAssertEqual(number("3 сезон/7 серия.mkv"), .init(season: 3, episode: 7))
        XCTAssertEqual(number("Breaking Bad/Сезон 3/Серия 07.avi"), .init(season: 3, episode: 7))
    }

    func testLeadingNumberInsideSeasonFolder() {
        XCTAssertEqual(number("Breaking Bad/Season 3/07. One Minute.mkv"), .init(season: 3, episode: 7))
        XCTAssertEqual(number("Breaking Bad/Сезон 3/07 - Одна минута.avi"), .init(season: 3, episode: 7))
        XCTAssertEqual(number("Breaking Bad/S03/07_One_Minute.mkv"), .init(season: 3, episode: 7))
    }

    func testTechnicalNumbersAreNotEpisodes() {
        XCTAssertNil(number("Breaking Bad/Season 3/1080p.BluRay.x264.DD5.1.mkv"))
        XCTAssertNil(number("Breaking.Bad.2010.BDRip.mkv"))
    }

    func testLookupFindsEpisodeInFullSeriesPack() {
        let pack = files((1...5).flatMap { season in
            (1...13).map { "Во все тяжкие/Сезон \(season)/\(String(format: "%02d", $0)). Серия.mkv" }
        })
        let layout = EpisodeMatcher().match(files: pack)
        let file = EpisodeMatcher().file(season: 3, episode: 7, in: layout, files: pack)
        XCTAssertEqual(file?.path, "Во все тяжкие/Сезон 3/07. Серия.mkv")
    }

    func testAmbiguousSeasonlessNumbersAreNotGuessed() {
        // Две «седьмых серии» без сезона — нельзя брать первую попавшуюся.
        let pack = files(["A/E07.mkv", "B/E07.mkv"])
        let layout = EpisodeMatcher().match(files: pack)
        XCTAssertNil(EpisodeMatcher().file(season: 3, episode: 7, in: layout, files: pack))
    }

    func testMissingEpisodeIsNotReplacedWithFirst() {
        let pack = files(["Breaking.Bad.S01E01.mkv", "Breaking.Bad.S01E02.mkv"])
        let layout = EpisodeMatcher().match(files: pack)
        XCTAssertNil(EpisodeMatcher().file(season: 3, episode: 7, in: layout, files: pack))
    }

    func testSingleSeasonPackWithoutSeasonNumbers() {
        let pack = files(["Breaking Bad [S03]/E01.mkv", "Breaking Bad [S03]/E07.mkv"])
        let layout = EpisodeMatcher().match(files: pack)
        XCTAssertEqual(EpisodeMatcher().file(season: 3, episode: 7, in: layout, files: pack)?.id, 2)
    }

    func testPositionalFallbackInsideSeasonFolder() {
        let pack = files((1...13).map { "Breaking Bad/Season 3/Breaking Bad \(["Нет", "Серой", "Один"][($0 - 1) % 3]) \($0 + 1000).mkv" })
        let layout = EpisodeMatcher().match(files: pack)
        let file = EpisodeMatcher().file(season: 3, episode: 7, in: layout, files: pack)
        XCTAssertNotNil(file)
    }
}
