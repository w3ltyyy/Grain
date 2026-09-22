import Foundation
#if canImport(TorrServerKit)
import TorrServerKit
#endif

/// Встроенный торрент-движок.
///
/// TorrServer собран через `gomobile bind` и работает внутри процесса
/// приложения: на iOS отдельный процесс запустить нельзя в принципе.
/// Наружу Go отдаёт всего три функции, всё остальное идёт по HTTP на
/// `127.0.0.1`, поэтому вся содержательная часть живёт в
/// ``TorrServerClient`` и тестируется без устройства.
public actor TorrentEngine {

    public enum State: Sendable, Equatable {
        case stopped
        case starting
        case running(port: Int)
        case failed(String)
    }

    public enum EngineError: Error, Sendable, Equatable {
        case unavailableOnThisPlatform
        case startFailed(String)
        case didNotRespond
        case noFreePort
    }

    public private(set) var state: State = .stopped

    private let preferredPort: Int
    private let dataDirectory: URL
    private let probe: any ServerProbe

    /// - Parameters:
    ///   - dataDirectory: каталог под кэш кусков и состояние движка.
    ///     Не `Caches`: iOS вправе очистить его при нехватке места прямо
    ///     во время просмотра, что даст битый кэш и падение плеера.
    ///   - probe: проверка готовности сервера; подменяется в тестах.
    public init(
        dataDirectory: URL,
        preferredPort: Int = 8090,
        probe: (any ServerProbe)? = nil
    ) {
        self.dataDirectory = dataDirectory
        self.preferredPort = preferredPort
        self.probe = probe ?? HTTPServerProbe()
    }

    /// Запускает движок и ждёт, пока он начнёт отвечать.
    ///
    /// Ожидание обязательно: Go поднимает HTTP-сервер асинхронно, и
    /// первые запросы после `StartServer` уходят в пустоту.
    public func start() async throws -> Int {
        if case .running(let port) = state { return port }
        state = .starting

        try prepareDataDirectory()

        // На Mac порт нередко занят настоящим TorrServer пользователя.
        for port in preferredPort..<(preferredPort + 10) {
            switch startNative(port: port) {
            case .success:
                guard await probe.waitUntilReady(port: port, timeout: 10) else {
                    _ = stopNative()
                    state = .failed("сервер не ответил")
                    throw EngineError.didNotRespond
                }
                state = .running(port: port)
                return port
            case .portBusy:
                continue
            case .failure(let message):
                state = .failed(message)
                throw EngineError.startFailed(message)
            case .unavailable:
                state = .failed("движок недоступен на этой платформе")
                throw EngineError.unavailableOnThisPlatform
            }
        }
        state = .failed("нет свободного порта")
        throw EngineError.noFreePort
    }

    public func stop() {
        guard case .running = state else { return }
        _ = stopNative()
        state = .stopped
    }

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    // MARK: - Каталог данных

    private func prepareDataDirectory() throws {
        try FileManager.default.createDirectory(
            at: dataDirectory, withIntermediateDirectories: true
        )
        // Без этого iCloud попытается выгрузить десятки гигабайт кэша.
        var url = dataDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: - Мост в Go

    private enum StartOutcome {
        case success
        case portBusy
        case failure(String)
        case unavailable
    }

    private func startNative(port: Int) -> StartOutcome {
        #if canImport(TorrServerKit)
        let error = TorrserverkitStartServer(port, dataDirectory.path)
        if error.isEmpty { return .success }
        let lowered = error.lowercased()
        if lowered.contains("address already in use") || lowered.contains("bind") {
            return .portBusy
        }
        return .failure(error)
        #else
        return .unavailable
        #endif
    }

    private func stopNative() -> String {
        #if canImport(TorrServerKit)
        return TorrserverkitStopServer()
        #else
        return ""
        #endif
    }

    /// Отвечает ли встроенный движок прямо сейчас — по данным самой Go-части,
    /// а не по нашему представлению о состоянии.
    public static var nativeIsRunning: Bool {
        #if canImport(TorrServerKit)
        return TorrserverkitIsRunning()
        #else
        return false
        #endif
    }

    /// Собран ли движок для этой платформы.
    public static var isSupported: Bool {
        #if canImport(TorrServerKit)
        return true
        #else
        return false
        #endif
    }
}

/// Проверка готовности HTTP-сервера. Вынесена в протокол, чтобы логику
/// ожидания можно было проверить без запуска настоящего движка.
public protocol ServerProbe: Sendable {
    func waitUntilReady(port: Int, timeout: TimeInterval) async -> Bool
}

public struct HTTPServerProbe: ServerProbe {
    public init() {}

    public func waitUntilReady(port: Int, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let url = URL(string: "http://127.0.0.1:\(port)/echo")!
        while Date() < deadline {
            var request = URLRequest(url: url)
            request.timeoutInterval = 2
            if let (_, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode == 200 {
                return true
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }
}
