import XCTest
import GrainCore
import GrainRelease
@testable import GrainIndexers

/// Сквозной прогон: ответ индексатора → кандидаты → дедупликация →
/// экран выбора источника. Данные настоящие, сети нет.
final class PipelineTests: XCTestCase {

    private let indexer = JacRedIndexer(baseURL: URL(string: "https://example.invalid")!)
    private let selector = SourceSelector()

    private func pipeline(
        _ fixture: String,
        query: IndexerQuery,
        preferences: RankingPreferences = .default
    ) throws -> ([TorrentCandidate], SourceSelection) {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: fixture, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: fixture, withExtension: "json")
        )
        let raw = try JSONDecoder().decode([JacRedTorrent].self, from: Data(contentsOf: url))
        let candidates = Deduplicator()(raw.compactMap { indexer.convert($0, query: query) })
        return (candidates, selector.select(from: candidates, preferences: preferences))
    }

    private var interstellar: IndexerQuery {
        IndexerQuery(
            imdbID: "tt0816692", title: "Интерстеллар", originalTitle: "Interstellar",
            year: 2014, mediaType: .movie, runtimeMinutes: 169
        )
    }

    /// Сквозная гарантия на живых данных: что бы ни выбрал пользователь
    /// из списка качества, выбранная озвучка остаётся.
    func testVoiceSurvivesEveryQualityChoiceOnLiveData() throws {
        let (candidates, selection) = try pipeline("jacred-interstellar", query: interstellar)
        XCTAssertFalse(selection.voiceOptions.isEmpty)

        for option in selection.voiceOptions {
            let inVoice = selector.select(from: candidates, voice: option.key)
            XCTAssertFalse(inVoice.qualityOptions.isEmpty, option.label)
            for candidate in inVoice.qualityOptions {
                XCTAssertTrue(candidate.parsed.contains(option.key), candidate.title)
            }
        }
    }

    /// Экранки не должны просачиваться в выдачу по умолчанию.
    func testNoScreenersByDefault() throws {
        let (_, selection) = try pipeline("jacred-interstellar", query: interstellar)
        XCTAssertFalse(selection.qualityOptions.contains { $0.parsed.isScreener })
    }

    /// Бюджет телефона в сотовой сети обязан убрать ремуксы из головы списка.
    func testPhoneBudgetChangesTheAutoPick() throws {
        var phone = RankingPreferences.default
        phone.maxSizeBytes = RankingPreferences.sizeBudget(compactDevice: true, cellular: true)

        let (_, onPhone) = try pipeline("jacred-interstellar", query: interstellar, preferences: phone)
        let (_, onDesktop) = try pipeline("jacred-interstellar", query: interstellar)

        let phonePick = try XCTUnwrap(onPhone.selected)
        let desktopPick = try XCTUnwrap(onDesktop.selected)
        XCTAssertLessThan(phonePick.sizeBytes, desktopPick.sizeBytes)
        XCTAssertLessThan(phonePick.sizeBytes, 6_000_000_000)
    }

    /// Отчёт для человека: как выглядит экран источника на живых данных.
    func testSelectionReport() throws {
        let (candidates, selection) = try pipeline("jacred-interstellar", query: interstellar)

        print("\n┌─ Интерстеллар · \(candidates.count) раздач после дедупликации ──────────")
        print("├─ Озвучка ────────────────────────────────────────────────────")
        for option in selection.voiceOptions {
            let mark = option.key == selection.selectedVoice ? "●" : " "
            let studios = option.studios.isEmpty ? "" : " · " + option.studios.joined(separator: ", ")
            let best = option.bestResolution?.label ?? "—"
            print("│ \(mark) \(option.label.padding(toLength: 26, withPad: " ", startingAt: 0))"
                  + "\(String(option.count).padding(toLength: 5, withPad: " ", startingAt: 0))"
                  + "до \(best)\(studios)")
        }

        let voice = try XCTUnwrap(selection.selectedVoice)
        print("├─ Качество · \(voice.label) ────────────────────────────────")
        for candidate in selection.qualityOptions.prefix(6) {
            let mark = candidate.infoHash == selection.selected?.infoHash ? "●" : " "
            let seeds = candidate.health == .unknown ? "нет данных" : "\(candidate.seeders) сидов"
            print("│ \(mark) \(candidate.parsed.shortLabel.padding(toLength: 30, withPad: " ", startingAt: 0))"
                  + "\(candidate.sizeLabel.padding(toLength: 9, withPad: " ", startingAt: 0))"
                  + "\(seeds) · \(candidate.tracker.label)")
        }
        if let notice = selection.notice { print("├─ Сообщение: \(notice)") }
        print("└──────────────────────────────────────────────────────────────\n")
    }
}
