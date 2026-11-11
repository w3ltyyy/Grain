import XCTest
import GrainCore
@testable import GrainRelease

/// Прогон по всему корпусу живых заголовков.
///
/// Здесь не проверяется разбор конкретной строки — для этого есть
/// `ParserTests`. Задача этого набора другая: поймать регрессию охвата.
/// Если правка словаря улучшила один случай и сломала двести, единичные
/// тесты этого не заметят, а пороги ниже — заметят.
final class CorpusTests: XCTestCase {

    struct Sample: Decodable {
        let title: String
        let tracker: String
        let sizeBytes: Int64
        let imdbID: String
        let runtimeMinutes: Int
        let jacredQuality: Int
        let jacredVoices: [String]
        let types: [String]

        var isMovie: Bool { types.contains("movie") }

        /// Подсказки, какие даст приложение: размер знает индексатор,
        /// хронометраж придёт из TMDB.
        var hints: ParseHints {
            ParseHints(
                sizeBytes: sizeBytes,
                runtimeMinutes: runtimeMinutes > 0 ? runtimeMinutes : nil,
                episodeCount: isMovie ? 1 : nil
            )
        }
    }

    /// Тот же корпус для диагностического набора.
    static func loadCorpusForDiagnostics() throws -> [Sample] { try loadCorpus() }

    private static func loadCorpus() throws -> [Sample] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "corpus", withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: "corpus", withExtension: "json")
        )
        return try JSONDecoder().decode([Sample].self, from: Data(contentsOf: url))
    }

    /// Пороги намеренно ниже достигнутого: они ловят обвал, а не фиксируют
    /// текущие цифры. Точные значения печатает `testReport`.
    func testCoverageThresholds() throws {
        let corpus = try Self.loadCorpus()
        let parser = ReleaseParser()
        XCTAssertGreaterThan(corpus.count, 2000, "корпус подозрительно мал")

        var resolution = 0, source = 0, voices = 0, year = 0
        for s in corpus {
            let r = parser.parse(title: s.title, tracker: s.tracker)
            if r.resolution != nil { resolution += 1 }
            if r.source != nil { source += 1 }
            if !r.voices.isEmpty { voices += 1 }
            if r.year != nil { year += 1 }
        }
        // Пороги отражают измеренную реальность, а не желаемое: явное
        // разрешение есть лишь у 58% заголовков, и выдумывать остальное
        // парсер не должен.
        let n = Double(corpus.count)
        XCTAssertGreaterThan(Double(resolution) / n, 0.58, "разрешение")
        XCTAssertGreaterThan(Double(source) / n, 0.90, "источник")
        XCTAssertGreaterThan(Double(voices) / n, 0.78, "озвучка")
        XCTAssertGreaterThan(Double(year) / n, 0.95, "год")
    }

    /// Разрешение, распознанное парсером, не должно противоречить полю
    /// индексатора там, где индексатор в нём уверен. Значение 480 у JacRed
    /// означает «не распознано», а не «480p», поэтому оно исключено.
    func testAgreesWithIndexerWhereIndexerIsConfident() throws {
        let corpus = try Self.loadCorpus()
        let parser = ReleaseParser()
        var compared = 0, agreed = 0

        for s in corpus where s.jacredQuality != 480 {
            guard let mine = parser.parse(title: s.title, tracker: s.tracker).resolution
            else { continue }
            compared += 1
            if mine.rawValue == s.jacredQuality { agreed += 1 }
        }
        XCTAssertGreaterThan(compared, 1000)
        XCTAssertGreaterThan(Double(agreed) / Double(compared), 0.93, "расхождение с индексатором")
    }

    /// Сериалы должны опознаваться как сериалы.
    func testSeriesDetection() throws {
        let corpus = try Self.loadCorpus()
        let parser = ReleaseParser()
        let series = corpus.filter { $0.types.contains("serial") }
        XCTAssertGreaterThan(series.count, 500)

        let detected = series.count { parser.parse(title: $0.title, tracker: $0.tracker).isSeries }
        XCTAssertGreaterThan(Double(detected) / Double(series.count), 0.80, "сезоны и серии")
    }

    /// Парсер не должен падать или зависать ни на одной живой строке.
    func testNoCrashAndReasonableSpeed() throws {
        let corpus = try Self.loadCorpus()
        let parser = ReleaseParser()
        let started = Date()
        for s in corpus { _ = parser.parse(title: s.title, tracker: s.tracker) }
        let perItem = Date().timeIntervalSince(started) / Double(corpus.count)
        // Машины GitHub заметно медленнее: там порог мягче.
        let limit = ProcessInfo.processInfo.environment["CI"] == nil ? 0.002 : 0.006
        XCTAssertLessThan(perItem, limit, "разбор одного заголовка")
    }

    /// Ключевая проверка вывода разрешения по битрейту.
    ///
    /// Берём фильмы, у которых разрешение написано в заголовке, прячем его
    /// и смотрим, угадает ли оценка по размеру и хронометражу. Это честная
    /// проверка на размеченных данных: если она проходит, тем же способом
    /// можно закрывать те 41% раздач, где разрешения в строке нет.
    func testBitrateEstimateMatchesLabelledResolution() throws {
        let corpus = try Self.loadCorpus()
        var total = 0, exact = 0, within = 0

        for s in corpus where s.isMovie && s.runtimeMinutes > 0 {
            let labelled = ReleaseParser().parse(title: s.title, tracker: s.tracker)
            guard labelled.resolutionConfidence == .explicit,
                  let truth = labelled.resolution,
                  let bitrate = s.hints.bitrateMbps else { continue }

            let guess = ReleaseParser.resolution(
                forBitrateMbps: bitrate,
                codec: labelled.videoCodec
            )
            total += 1
            if guess == truth { exact += 1 }
            // Соседняя ступень — приемлемо: она не меняет решение
            // пользователя так сильно, как разница 480p против 4K.
            let steps = Resolution.allCases
            if let a = steps.firstIndex(of: guess), let b = steps.firstIndex(of: truth),
               abs(a - b) <= 1 { within += 1 }
        }

        XCTAssertGreaterThan(total, 300, "мало размеченных фильмов для проверки")
        let exactRate = Double(exact) / Double(total)
        let nearRate = Double(within) / Double(total)
        print(String(
            format: "\n  битрейт → разрешение: точно %.1f%%, в пределах ступени %.1f%% (n=%d)\n",
            100 * exactRate, 100 * nearRate, total))
        XCTAssertGreaterThan(exactRate, 0.70, "точность оценки разрешения")
        XCTAssertGreaterThan(nearRate, 0.97, "оценка мажет больше чем на ступень")
    }

    /// Подсказки должны закрывать пробел: с хронометражем разрешение
    /// известно практически у всех раздач.
    func testHintsCloseTheResolutionGap() throws {
        let corpus = try Self.loadCorpus()
        let parser = ReleaseParser()
        let movies = corpus.filter { $0.isMovie && $0.runtimeMinutes > 0 }

        let without = movies.count {
            parser.parse(title: $0.title, tracker: $0.tracker).resolution != nil
        }
        let with = movies.count {
            parser.parse(title: $0.title, tracker: $0.tracker, hints: $0.hints).resolution != nil
        }
        print(String(format: "\n  разрешение у фильмов: без подсказок %.1f%%, с подсказками %.1f%%\n",
                     100 * Double(without) / Double(movies.count),
                     100 * Double(with) / Double(movies.count)))
        XCTAssertGreaterThan(with, without)
        XCTAssertGreaterThan(Double(with) / Double(movies.count), 0.99)
    }

    /// Печатает таблицу охвата. Не ассертит — это отчёт для человека.
    func testReport() throws {
        let corpus = try Self.loadCorpus()
        let parser = ReleaseParser()
        var res = 0, src = 0, voi = 0, yr = 0, codec = 0, hdr = 0, screeners = 0
        var byTracker: [String: (total: Int, voices: Int)] = [:]
        var groups: [VoiceGroup: Int] = [:]

        for s in corpus {
            let r = parser.parse(title: s.title, tracker: s.tracker)
            if r.resolution != nil { res += 1 }
            if r.source != nil { src += 1 }
            if !r.voices.isEmpty { voi += 1 }
            if r.year != nil { yr += 1 }
            if r.videoCodec != nil { codec += 1 }
            if r.dynamicRange != nil { hdr += 1 }
            if r.isScreener { screeners += 1 }
            var t = byTracker[s.tracker] ?? (0, 0)
            t.total += 1
            if !r.voices.isEmpty { t.voices += 1 }
            byTracker[s.tracker] = t
            for g in r.voiceGroups { groups[g, default: 0] += 1 }
        }

        let n = corpus.count
        func pct(_ x: Int) -> String { String(format: "%5.1f%%", 100 * Double(x) / Double(n)) }
        let jacredVoices = corpus.count { !$0.jacredVoices.isEmpty }
        let jacredQuality = corpus.count { $0.jacredQuality != 480 }

        print("""

        ┌─ Охват парсера на \(n) живых заголовках ─────────────
        │  разрешение   \(pct(res))      индексатор: \(pct(jacredQuality))
        │  озвучка      \(pct(voi))      индексатор: \(pct(jacredVoices))
        │  источник     \(pct(src))
        │  год          \(pct(yr))
        │  кодек        \(pct(codec))
        │  HDR/SDR      \(pct(hdr))
        │  экранки      \(screeners) шт.
        ├─ Озвучка по трекерам ───────────────────────────────
        """)
        for (name, t) in byTracker.sorted(by: { $0.value.total > $1.value.total }) {
            let p = String(format: "%5.1f%%", 100 * Double(t.voices) / Double(t.total))
            print("│  \(name.padding(toLength: 12, withPad: " ", startingAt: 0)) \(p)  из \(t.total)")
        }
        print("├─ Группы озвучки ────────────────────────────────────")
        for (g, c) in groups.sorted(by: { $0.key < $1.key }) {
            print("│  \(g.label.padding(toLength: 16, withPad: " ", startingAt: 0)) \(c)")
        }
        print("└─────────────────────────────────────────────────────\n")
    }
}
