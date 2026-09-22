import XCTest
import GrainCore
@testable import GrainRelease

/// Раскладка файлов раздачи по сериям.
///
/// Все случаи взяты из настоящих раздач, вытянутых движком, — придумать
/// такие имена нельзя, а угаданные регулярки разваливаются на первой же
/// живой раздаче.
final class EpisodeMatcherTests: XCTestCase {

    private let matcher = EpisodeMatcher()

    private func files(_ paths: [String], size: Int64 = 2_000_000_000) -> [TorrentFile] {
        paths.enumerated().map { TorrentFile(id: $0.offset + 1, path: $0.element, length: size) }
    }

    // MARK: - Обычные форматы

    func testStandardSeasonEpisode() {
        let layout = matcher.match(files: files([
            "Breaking.Bad.S01/Breaking.Bad.S01.E01.BDRip.1080p-SOFCJ.mkv",
            "Breaking.Bad.S01/Breaking.Bad.S01.E02.BDRip.1080p-SOFCJ.mkv",
        ]))
        XCTAssertEqual(layout.episodes.map(\.episode), [1, 2])
        XCTAssertEqual(layout.episodes.first?.season, 1)
        XCTAssertEqual(layout.confidence, .explicit)
    }

    func testLowercaseAndSeasonFolders() {
        let layout = matcher.match(files: files([
            "Game.of.Thrones/1/Game.of.Thrones.s01e01.(720p).tahiy.mkv",
            "Game.of.Thrones/1/Game.of.Thrones.s01e02.(720p).tahiy.mkv",
            "Game.of.Thrones/8/Game.of.Thrones.s08e06.(720p).tahiy.mkv",
        ]))
        XCTAssertEqual(layout.seasons, [1, 8])
        XCTAssertEqual(layout.episodes(inSeason: 8).first?.episode, 6)
    }

    func testCyrillicFileNames() {
        let layout = matcher.match(files: files([
            "Игра престолов.S01.WEB-DL.2160p/Игра престолов.S01E01.WEB-DL.2160p.mkv",
            "Игра престолов.S01.WEB-DL.2160p/Игра престолов.S01E02.WEB-DL.2160p.mkv",
        ]))
        XCTAssertEqual(layout.episodes.map(\.episode), [1, 2])
    }

    /// Десятая серия не должна вставать между первой и второй.
    func testNaturalOrdering() {
        let layout = matcher.match(files: files([
            "S01/Show.S01E10.mkv", "S01/Show.S01E02.mkv", "S01/Show.S01E01.mkv",
        ]))
        XCTAssertEqual(layout.episodes.map(\.episode), [1, 2, 10])
    }

    // MARK: - Слитная нумерация

    /// `S01/101 Pilot.mkv` — сезон в папке, а в имени слитный номер:
    /// первая цифра сезон, последние две серия. Формат из живой раздачи.
    func testCombinedNumberingInsideSeasonFolder() {
        let layout = matcher.match(files: files([
            "Breaking Bad/S01/101 Pilot -- Пилот.mkv",
            "Breaking Bad/S01/107 A No-Rough-Stuff-Type Deal -- Тихий бизнес.mkv",
            "Breaking Bad/S02/211 Mandala -- Мандала.mkv",
        ]))
        XCTAssertEqual(layout.seasons, [1, 2])
        XCTAssertEqual(layout.episodes(inSeason: 1).map(\.episode), [1, 7])
        XCTAssertEqual(layout.episodes(inSeason: 2).map(\.episode), [11])
    }

    /// Без сезона из папки слитный номер неотличим от сквозной нумерации,
    /// и выдумывать раскладку нельзя.
    func testCombinedNumberingNeedsSeasonContext() {
        let layout = matcher.match(files: files(["Show/101 Pilot.mkv"]))
        XCTAssertTrue(layout.episodes.isEmpty)
        XCTAssertEqual(layout.unmatched.count, 1)
    }

    // MARK: - Бонусы

    /// Порога по размеру мало: «как снимали» весит 649 МБ и пройдёт его.
    /// Решает имя папки.
    func testExtrasAreSeparatedByFolderNotSize() {
        let layout = matcher.match(files: [
            TorrentFile(id: 1, path: "Breaking Bad/S01/101 Pilot.mkv", length: 3_115_000_000),
            TorrentFile(id: 2, path: "Breaking Bad/Bonus/Making of Breaking Bad.mkv", length: 649_000_000),
            TorrentFile(id: 3, path: "Breaking Bad/Bonus/Delited Scene.mkv", length: 74_000_000),
        ])
        XCTAssertEqual(layout.episodes.count, 1)
        XCTAssertEqual(layout.extras.count, 2)
    }

    // MARK: - Внешние дорожки

    /// Перевод отдельным файлом, а имя папки — его название.
    /// Без этого зритель получит только оригинальный звук.
    func testExternalAudioAndSubtitlesAttachToEpisode() {
        let layout = matcher.match(files: [
            TorrentFile(id: 1, path: "Breaking Bad/S01/101 Pilot -- Пилот.mkv", length: 3_115_000_000),
            TorrentFile(id: 2, path: "Breaking Bad/S01/Goblin/101 Pilot -- Пилот.ac3", length: 300_000_000),
            TorrentFile(id: 3, path: "Breaking Bad/S01/RUS Sub/101 Pilot -- Пилот.ass", length: 40_000),
        ])
        let episode = try? XCTUnwrap(layout.episodes.first)
        XCTAssertEqual(episode?.audioTracks.count, 1)
        XCTAssertEqual(episode?.audioTracks.first?.label, "Goblin")
        XCTAssertEqual(episode?.subtitles.count, 1)
        XCTAssertEqual(episode?.subtitles.first?.label, "RUS Sub")
    }

    // MARK: - Позиционный запасной вариант

    func testPositionalFallbackWhenCountMatches() {
        let layout = matcher.match(
            files: files(["Show/Первая.mkv", "Show/Вторая.mkv", "Show/Третья.mkv"]),
            expectedEpisodeCount: 3
        )
        XCTAssertEqual(layout.episodes.map(\.episode), [1, 2, 3])
        XCTAssertEqual(layout.confidence, .inferred)
    }

    /// Если число файлов не сходится с каталогом, раскладка была бы
    /// выдумкой — честнее отдать список и дать выбрать руками.
    func testPositionalFallbackRefusesOnMismatch() {
        let layout = matcher.match(
            files: files(["Show/Первая.mkv", "Show/Вторая.mkv"]),
            expectedEpisodeCount: 10
        )
        XCTAssertTrue(layout.episodes.isEmpty)
        XCTAssertEqual(layout.unmatched.count, 2)
        XCTAssertNil(layout.confidence)
    }

    // MARK: - Корпус живых раздач

    struct Harvested: Decodable {
        let name: String
        let files: [TorrentFile]
    }

    private func corpus() throws -> [Harvested] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "filelists", withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: "filelists", withExtension: "json")
        )
        return try JSONDecoder().decode([Harvested].self, from: Data(contentsOf: url))
    }

    /// Каждая живая раздача должна разложиться целиком: все видеофайлы,
    /// кроме бонусов, обязаны получить номер серии.
    func testEveryHarvestedReleaseMapsCompletely() throws {
        for release in try corpus() {
            let layout = matcher.match(files: release.files)
            XCTAssertFalse(layout.episodes.isEmpty, "не разложилась: \(release.name)")
            XCTAssertTrue(
                layout.unmatched.isEmpty,
                "\(release.name): без номера осталось \(layout.unmatched.count) — "
                + "\(layout.unmatched.prefix(2).map(\.name))"
            )
        }
    }

    func testReport() throws {
        print("\n┌─ Раскладка живых раздач ──────────────────────────────────")
        for release in try corpus() {
            let layout = matcher.match(files: release.files)
            let audio = layout.episodes.reduce(0) { $0 + $1.audioTracks.count }
            let subs = layout.episodes.reduce(0) { $0 + $1.subtitles.count }
            let name = release.name.count > 44
                ? String(release.name.prefix(44)) : release.name.padding(toLength: 44, withPad: " ", startingAt: 0)
            print("│ \(name) серий \(String(layout.episodes.count).padding(toLength: 4, withPad: " ", startingAt: 0))"
                  + "сезоны \(String(describing: layout.seasons).padding(toLength: 22, withPad: " ", startingAt: 0))"
                  + "бонусы \(layout.extras.count)  звук \(audio)  суб \(subs)")
        }
        print("└───────────────────────────────────────────────────────────\n")
    }
}
