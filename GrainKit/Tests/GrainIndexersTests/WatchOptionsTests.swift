import XCTest
import GrainCore
import GrainRelease
@testable import GrainIndexers

/// Лист «Как смотреть» на настоящей выдаче индексатора.
final class WatchOptionsTests: XCTestCase {

    private let indexer = JacRedIndexer(baseURL: URL(string: "https://example.invalid")!)
    private let builder = WatchOptionsBuilder()

    private func candidates(_ fixture: String, _ query: IndexerQuery) throws -> [TorrentCandidate] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: fixture, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: fixture, withExtension: "json")
        )
        let raw = try JSONDecoder().decode([JacRedTorrent].self, from: Data(contentsOf: url))
        return Deduplicator()(raw.compactMap { indexer.convert($0, query: query) })
    }

    private var interstellar: [TorrentCandidate] {
        get throws {
            try candidates("jacred-interstellar", IndexerQuery(
                imdbID: "tt0816692", title: "Интерстеллар", mediaType: .movie, runtimeMinutes: 169
            ))
        }
    }

    private var breakingBad: [TorrentCandidate] {
        get throws {
            try candidates("jacred-breakingbad", IndexerQuery(
                imdbID: "tt0903747", title: "Во все тяжкие", mediaType: .series,
                runtimeMinutes: 47, episodesInSeason: 13
            ))
        }
    }

    // MARK: - Что выбирается само

    /// У фильма дубляж один, кинотеатральный, и его никто не подписывает —
    /// он и должен стоять первым под человеческим названием.
    func testMovieDefaultsToOfficialDub() throws {
        let options = builder.build(from: try interstellar)
        XCTAssertEqual(options.voices.first?.identity.label, "Официальный дубляж")
        XCTAssertNotNil(options.recommended)
    }

    /// У сериала переводы различаются студиями, и самая распространённая
    /// студия идёт первой.
    func testShowDefaultsToMostCommonStudio() throws {
        let options = builder.build(from: try breakingBad)
        let top = try XCTUnwrap(options.voices.first?.identity)
        XCTAssertTrue(top.isNamed, "первой должна быть студия, а не тип: \(top.label)")
        XCTAssertEqual(top.label, "LostFilm")
    }

    // MARK: - Имена

    /// Гоблина знают как Гоблина, а не как Пучкова.
    func testAuthorsAreNamedTheWayViewersKnowThem() throws {
        let labels = builder.build(from: try breakingBad).voices.map(\.identity.label)
        XCTAssertTrue(labels.contains("Гоблин"), "\(labels)")
        XCTAssertFalse(labels.contains("Пучков"))
    }

    /// Технические названия типов в листе не показываются: только студии
    /// или человеческие имена переводов.
    func testNoRawTechnicalLabels() throws {
        let labels = Set(builder.build(from: try interstellar).voices.map(\.identity.label))
        for raw in ["Дубляж", "Многоголосый", "Двухголосый", "Одноголосый"] {
            XCTAssertFalse(labels.contains(raw), "в листе техническое название «\(raw)»")
        }
    }

    /// Каждый пункт листа — отдельный перевод. Два пункта с одним ключом
    /// сломали бы запоминание выбора.
    func testVoiceKeysAndLabelsAreUnique() throws {
        for list in [try interstellar, try breakingBad] {
            let voices = builder.build(from: list).voices
            XCTAssertEqual(Set(voices.map(\.identity.key)).count, voices.count)
            XCTAssertEqual(Set(voices.map(\.identity.label)).count, voices.count,
                           "\(voices.map(\.identity.label))")
        }
    }

    // MARK: - Качество

    /// Ступени идут от лучшей к худшей, и внутри каждой уже выбрана
    /// одна раздача — зрителю не нужно выбирать из двадцати.
    func testTiersAreOrderedAndResolved() throws {
        let options = builder.build(from: try interstellar)
        let voice = try XCTUnwrap(options.voices.first)
        XCTAssertEqual(voice.tiers.map(\.tier), voice.tiers.map(\.tier).sorted(by: >))
        XCTAssertTrue(voice.tiers.contains { $0.tier == .uhd })
        XCTAssertTrue(voice.tiers.contains { $0.tier == .fullHD })
        for tier in voice.tiers {
            XCTAssertEqual(QualityTier(tier.best.parsed.resolution), tier.tier)
        }
    }

    /// Смена ступени внутри озвучки не может потерять перевод.
    func testEveryTierKeepsTheVoice() throws {
        for voice in builder.build(from: try breakingBad).voices {
            for tier in voice.tiers {
                let identities = tier.best.parsed.voices
                    .filter { $0.kind != .subtitles }
                    .map(VoiceIdentity.init(track:))
                if !identities.isEmpty {
                    XCTAssertTrue(identities.contains(voice.identity),
                                  "«\(voice.identity.label)» · \(tier.tier.label): \(tier.best.title)")
                }
            }
        }
    }

    /// На телефоне рекомендуемая ступень не должна вести на ремукс
    /// в десятки гигабайт.
    func testRecommendedTierRespectsSizeBudget() throws {
        var phone = RankingPreferences.default
        phone.maxSizeBytes = RankingPreferences.sizeBudget(compactDevice: true, cellular: true)
        let pick = try XCTUnwrap(builder.build(from: try interstellar, preferences: phone).recommended)
        XCTAssertLessThan(pick.tier.best.sizeBytes, 10_000_000_000, pick.tier.best.title)
    }

    // MARK: - Память

    func testRememberedVoiceComesFirst() throws {
        let fresh = builder.build(from: try breakingBad)
        let second = try XCTUnwrap(fresh.voices.dropFirst().first)

        let remembered = builder.build(from: try breakingBad, remembered: second.identity.key)
        XCTAssertEqual(remembered.voices.first?.identity, second.identity)
    }

    /// Вместо настройки порядка — обучение на выборе. Кто всегда смотрит
    /// в оригинале, у того оригинал поднимается наверх и у новых тайтлов.
    func testLearnedTasteLiftsEvenOriginal() throws {
        let original = VoiceIdentity(track: VoiceTrack(kind: .original, language: .en))
        let options = builder.build(from: try interstellar, learned: [original.key: 5])
        XCTAssertEqual(options.voices.first?.identity, original)
    }

    func testSeasonFilterKeepsOnlyReleasesWithThatSeason() throws {
        let options = builder.build(from: try breakingBad, season: 5)
        let releases = options.voices.flatMap { $0.tiers.flatMap { [$0.best] + $0.alternatives } }
        XCTAssertFalse(releases.isEmpty)
        XCTAssertTrue(releases.allSatisfy { $0.parsed.seasons.contains(5) })
    }

    // MARK: - Отчёт

    func testReport() throws {
        for (name, list) in [("Интерстеллар", try interstellar), ("Во все тяжкие", try breakingBad)] {
            let options = builder.build(from: list)
            print("\n┌─ Как смотреть «\(name)» ─────────────────────────────")
            for voice in options.voices.prefix(8) {
                let tiers = voice.tiers.map { $0.tier.label }.joined(separator: " · ")
                let mark = voice.identity == options.voices.first?.identity ? "●" : " "
                print("│ \(mark) \(voice.identity.label.padding(toLength: 26, withPad: " ", startingAt: 0)) \(tiers)")
            }
            if let pick = options.recommended {
                print("│ → запустится: \(pick.voice.identity.label), \(pick.tier.tier.label), "
                      + "\(pick.tier.best.sizeLabel), \(pick.tier.best.seeders) сидов")
            }
            print("└──────────────────────────────────────────────────────")
        }
    }
}
