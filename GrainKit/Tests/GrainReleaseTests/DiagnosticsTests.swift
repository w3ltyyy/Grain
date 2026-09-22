import XCTest
import GrainCore
@testable import GrainRelease

/// Печатает то, что парсер не смог разобрать.
///
/// Не ассертит ничего: это рабочий инструмент, чтобы видеть следующую
/// партию форматов, а не проверка. Каждый разобранный отсюда случай
/// должен уезжать в `ParserTests` отдельной строкой.
final class DiagnosticsTests: XCTestCase {

    func testUnparsedVoiceSamples() throws {
        let corpus = try CorpusTests.loadCorpusForDiagnostics()
        let parser = ReleaseParser()

        var misses: [String: [String]] = [:]
        for s in corpus {
            let parsed = parser.parse(title: s.title, tracker: s.tracker)
            if parsed.voices.isEmpty {
                misses[s.tracker, default: []].append(s.title)
            }
        }

        print("\n┌─ Заголовки без распознанной озвучки ──────────────────────")
        for (tracker, titles) in misses.sorted(by: { $0.value.count > $1.value.count }) {
            print("├─ \(tracker): \(titles.count)")
            for title in titles.prefix(12) {
                print("│    \(title.prefix(104))")
            }
        }
        print("└───────────────────────────────────────────────────────────\n")
    }
}
