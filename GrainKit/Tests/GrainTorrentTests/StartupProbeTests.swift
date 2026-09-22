import XCTest
#if canImport(TorrServerKit)
import TorrServerKit
#endif

#if os(iOS)

/// Выясняет, как именно ведёт себя `TorrserverkitStartServer`.
///
/// Обёртка над ним зависла, и причин может быть две: функция не
/// возвращает управление (тогда её нельзя звать с кооперативного потока
/// Swift Concurrency) или падает. Тест зовёт её напрямую с обычного
/// потока и печатает каждый шаг, чтобы отличить одно от другого.
final class StartupProbeTests: XCTestCase {

    func testStartServerReturnsOrBlocks() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("grain-probe-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        print("ПРОБА: каталог \(directory.path)")
        print("ПРОБА: до вызова StartServer")
        fflush(stdout)

        let returned = expectation(description: "StartServer вернул управление")
        nonisolated(unsafe) var result: String?

        // Отдельный поток, а не пул Swift Concurrency: если функция
        // блокирующая, пул встанет целиком и тест ничего не покажет.
        Thread.detachNewThread {
            let value = TorrserverkitStartServer(18300, directory.path)
            result = value
            print("ПРОБА: StartServer вернул «\(value)»")
            fflush(stdout)
            returned.fulfill()
        }

        let outcome = XCTWaiter.wait(for: [returned], timeout: 20)
        switch outcome {
        case .completed:
            print("ПРОБА: функция возвращает управление, результат «\(result ?? "")»")
        case .timedOut:
            print("ПРОБА: функция НЕ вернула управление за 20 с — она блокирующая")
        default:
            print("ПРОБА: неожиданный исход \(outcome)")
        }
        fflush(stdout)

        // Независимо от того, вернулась ли функция, сервер мог подняться.
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var echo = "<нет ответа>"
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18300/echo")!)
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            echo = error.map { "ошибка: \($0.localizedDescription)" } ?? "[\(code)] \(body)"
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 10)

        print("ПРОБА: /echo -> \(echo.prefix(200))")
        print("ПРОБА: IsRunning -> \(TorrserverkitIsRunning())")
        fflush(stdout)

        _ = TorrserverkitStopServer()
    }
}

#endif
