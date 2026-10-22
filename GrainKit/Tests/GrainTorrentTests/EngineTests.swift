import XCTest
@testable import GrainTorrent

/// Проверка запуска встроенного движка.
///
/// На iOS тест поднимает настоящий TorrServer в симуляторе и стучится в
/// его HTTP-порт — это и есть критерий, ради которого затевался весь
/// проект. На macOS движка нет (в xcframework нет слайса под Mac),
/// поэтому там проверяется только честное поведение при его отсутствии.
final class EngineTests: XCTestCase {

    private func makeDataDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("grain-engine-\(UUID().uuidString)")
        return url
    }

    func testPlatformSupportMatchesBuild() {
        #if os(iOS)
        XCTAssertTrue(TorrentEngine.isSupported, "под iOS движок обязан быть собран")
        #else
        // На Mac движок — программа в пакете приложения, у тестов её нет.
        XCTAssertFalse(TorrentEngine.isSupported)
        #endif
    }

    #if os(macOS)
    /// Программа TorrServer для Mac из Frameworks/fetch.sh — если скачана.
    private var macHelper: URL? {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Frameworks/TorrServer-macOS/torrserver")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// На Mac движок поднимается отдельным процессом, отвечает по
    /// localhost, а после остановки процесса больше нет.
    func testMacHelperStartsAndStops() async throws {
        let helper = try XCTUnwrap(macHelper, "движок для Mac не скачан: Frameworks/fetch.sh")
        let engine = TorrentEngine(dataDirectory: makeDataDirectory(), preferredPort: 18300, helper: helper)
        let port = try await engine.start()
        let url = URL(string: "http://127.0.0.1:\(port)/echo")!
        let (_, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        await engine.stop()
        let alive = await HTTPServerProbe().waitUntilReady(port: port, timeout: 1)
        XCTAssertFalse(alive, "движок должен закрыться вместе с приложением")
    }
    #endif

    #if os(iOS)

    /// Ради этого всё и затевалось: Go-движок стартует внутри процесса
    /// приложения и отвечает по localhost.
    func testStartsAndAnswersOverHTTP() async throws {
        let directory = makeDataDirectory()
        let engine = TorrentEngine(dataDirectory: directory, preferredPort: 18090)
        defer { Task { await engine.stop() } }

        let port = try await engine.start()
        XCTAssertGreaterThanOrEqual(port, 18090)

        let running = await engine.isRunning
        XCTAssertTrue(running)
        XCTAssertTrue(TorrentEngine.nativeIsRunning)

        // Проверяем не свой флаг, а настоящий ответ сервера.
        let url = URL(string: "http://127.0.0.1:\(port)/echo")!
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        let body = String(data: data, encoding: .utf8) ?? ""
        XCTAssertFalse(body.isEmpty, "ответ /echo пуст")
        print("\n  /echo ответил: \(body.prefix(80))\n")
    }

    /// Каталог данных должен создаваться и исключаться из резервных копий,
    /// иначе iCloud попытается выгрузить десятки гигабайт кэша.
    func testDataDirectoryIsCreatedAndExcludedFromBackup() async throws {
        let directory = makeDataDirectory()
        let engine = TorrentEngine(dataDirectory: directory, preferredPort: 18100)
        defer { Task { await engine.stop() } }

        _ = try await engine.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))

        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testStopLeavesEngineStopped() async throws {
        let engine = TorrentEngine(dataDirectory: makeDataDirectory(), preferredPort: 18110)
        _ = try await engine.start()
        await engine.stop()

        let running = await engine.isRunning
        XCTAssertFalse(running)
    }

    #else

    /// На платформе без движка запуск обязан падать внятной ошибкой,
    /// а не делать вид, что всё хорошо.
    func testFailsHonestlyWhereEngineIsAbsent() async {
        let engine = TorrentEngine(dataDirectory: makeDataDirectory())
        do {
            _ = try await engine.start()
            XCTFail("ожидалась ошибка недоступности")
        } catch {
            XCTAssertEqual(error as? TorrentEngine.EngineError, .unavailableOnThisPlatform)
        }
    }

    #endif

    /// Ожидание готовности не должно висеть дольше отведённого времени:
    /// Go поднимает HTTP-сервер асинхронно, и молчание — обычный случай.
    func testProbeGivesUpAfterTimeout() async {
        let probe = HTTPServerProbe()
        let started = Date()
        let ready = await probe.waitUntilReady(port: 1, timeout: 1)
        XCTAssertFalse(ready)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }
}
