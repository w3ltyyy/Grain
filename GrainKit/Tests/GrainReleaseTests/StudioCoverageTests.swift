import XCTest
import GrainCore
@testable import GrainRelease

/// Насколько часто в раздаче известна студия озвучки.
///
/// От этого зависит экран выбора: если студия известна редко, показывать
/// только студии нельзя — большинство раздач окажутся безымянными.
final class StudioCoverageTests: XCTestCase {

    private struct Sample: Decodable {
        let title: String
        let tracker: String
        let imdbID: String
    }

    func testReport() throws {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "corpus", withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: "corpus", withExtension: "json")
        )
        let corpus = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: url))
        let parser = ReleaseParser()

        var withAnyVoice = 0, withNamed = 0
        var kindTotal: [VoiceKind: Int] = [:], kindNamed: [VoiceKind: Int] = [:]
        var names: [String: Int] = [:]
        var perTitle: [String: [String: Int]] = [:]

        for s in corpus {
            let voices = parser.parse(title: s.title, tracker: s.tracker).voices
                .filter { $0.kind != .subtitles }
            if !voices.isEmpty { withAnyVoice += 1 }
            if voices.contains(where: { $0.studio != nil || $0.author != nil }) { withNamed += 1 }
            for v in voices {
                kindTotal[v.kind, default: 0] += 1
                if let name = v.studio ?? v.author {
                    kindNamed[v.kind, default: 0] += 1
                    names[name, default: 0] += 1
                }
                let label = v.studio ?? v.author ?? "· \(v.kind.label)"
                perTitle[s.imdbID, default: [:]][label, default: 0] += 1
            }
        }

        let n = Double(corpus.count)
        print("\n┌─ Студии озвучки в \(corpus.count) раздачах ───────────────────")
        print(String(format: "│ хоть какая-то озвучка распознана: %.0f%%", 100 * Double(withAnyVoice) / n))
        print(String(format: "│ известна студия или автор:        %.0f%%", 100 * Double(withNamed) / n))
        print("├─ По типу дорожки: доля с известной студией ─────────────")
        for kind in VoiceKind.allCases where (kindTotal[kind] ?? 0) > 20 {
            let total = kindTotal[kind]!, named = kindNamed[kind] ?? 0
            print(String(format: "│ %@ %4.0f%%  (%d из %d)",
                         kind.label.padding(toLength: 28, withPad: " ", startingAt: 0) as NSString,
                         100 * Double(named) / Double(total), named, total))
        }
        print("├─ Самые частые студии ───────────────────────────────────")
        for (name, count) in names.sorted(by: { $0.value > $1.value }).prefix(14) {
            print("│ \(name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(count)")
        }
        for (id, title) in [("tt0816692", "Интерстеллар"), ("tt0903747", "Во все тяжкие"), ("tt4574334", "Очень странные дела")] {
            print("├─ Что увидит зритель: \(title) ────────────────────────")
            for (label, count) in (perTitle[id] ?? [:]).sorted(by: { $0.value > $1.value }).prefix(9) {
                print("│ \(label.padding(toLength: 30, withPad: " ", startingAt: 0)) \(count)")
            }
        }
        print("└──────────────────────────────────────────────────────────\n")
    }
}
