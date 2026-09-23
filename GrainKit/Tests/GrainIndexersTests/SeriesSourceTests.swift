import XCTest
import GrainCore
import GrainRelease
@testable import GrainIndexers

/// Источник сериала: та же раздача от серии к серии и честное покрытие.
final class SeriesSourceTests: XCTestCase {

    private let indexer = JacRedIndexer(baseURL: URL(string: "https://example.invalid")!)
    private let builder = WatchOptionsBuilder()

    private var breakingBad: [TorrentCandidate] {
        get throws {
            let url = try XCTUnwrap(
                Bundle.module.url(forResource: "jacred-breakingbad", withExtension: "json", subdirectory: "Fixtures")
                ?? Bundle.module.url(forResource: "jacred-breakingbad", withExtension: "json")
            )
            let raw = try JSONDecoder().decode([JacRedTorrent].self, from: Data(contentsOf: url))
            let query = IndexerQuery(imdbID: "tt0903747", title: "Во все тяжкие", mediaType: .series,
                                     runtimeMinutes: 47, episodesInSeason: 13)
            return Deduplicator()(raw.compactMap { indexer.convert($0, query: query) })
        }
    }

    private func candidate(_ title: String, seasons: [Int], episodes: ClosedRange<Int>?, hash: String) -> TorrentCandidate {
        var parsed = ParsedRelease()
        parsed.seasons = seasons
        parsed.episodes = episodes
        return TorrentCandidate(
            infoHash: InfoHash(hash)!, title: title, tracker: .rutracker, magnet: "magnet:?xt=urn:btih:\(hash)",
            sizeBytes: 1, seeders: 10, leechers: 0, parsed: parsed
        )
    }

    func testIncompleteSeasonPackIsNotOfferedForLaterEpisode() {
        let partial = candidate("S03 1-8 из 13", seasons: [3], episodes: 1...8, hash: String(repeating: "A", count: 40))
        let full = candidate("S03 1-13", seasons: [3], episodes: 1...13, hash: String(repeating: "B", count: 40))
        XCTAssertFalse(WatchOptionsBuilder.covers(partial, season: 3, episode: 10))
        XCTAssertTrue(WatchOptionsBuilder.covers(full, season: 3, episode: 10))
        // Сквозная нумерация сборки 1–5 с номером серии в сезоне не сравнима.
        let series = candidate("S1-5 1-62", seasons: [1, 2, 3, 4, 5], episodes: 1...62, hash: String(repeating: "C", count: 40))
        XCTAssertTrue(WatchOptionsBuilder.covers(series, season: 3, episode: 10))
    }

    func testPinnedSourceWinsItsTier() throws {
        let all = try breakingBad
        let season3 = builder.build(from: all, season: 3)
        guard let voice = season3.voices.first, voice.tiers.count > 0 else { return XCTFail("нет вариантов") }
        // Закрепляем не лучшую, а альтернативную раздачу ступени.
        guard let tier = voice.tiers.first(where: { !$0.alternatives.isEmpty }) else { return }
        let pinned = tier.alternatives[0]

        let again = builder.build(from: all, season: 3, preferring: pinned)
        let pinnedTier = try XCTUnwrap(again.voice(voice.identity.key)?.tier(tier.tier))
        XCTAssertEqual(pinnedTier.best.infoHash, pinned.infoHash)
        XCTAssertTrue(pinnedTier.isPinned)
        XCTAssertEqual(again.voice(voice.identity.key)?.recommendedTier, tier.tier)
    }

    func testPinnedSourceSurvivesMissingFromResults() throws {
        let all = try breakingBad
        let pack = candidate("Во все тяжкие S1-5 (LostFilm)", seasons: [1, 2, 3, 4, 5], episodes: nil, hash: String(repeating: "D", count: 40))
        let options = builder.build(from: all, season: 4, preferring: pack)
        let found = options.voices.flatMap(\.tiers).contains { $0.best.infoHash == pack.infoHash }
        XCTAssertTrue(found)
    }

    func testPinnedSourceNotCoveringSeasonIsIgnored() throws {
        let all = try breakingBad
        let season1 = candidate("S01", seasons: [1], episodes: nil, hash: String(repeating: "E", count: 40))
        let options = builder.build(from: all, season: 4, preferring: season1)
        XCTAssertFalse(options.voices.flatMap(\.tiers).contains { $0.best.infoHash == season1.infoHash })
    }
}
