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
    #if os(macOS)
    /// Программа TorrServer. На Mac движок — отдельный процесс, а не
    /// библиотека: готовая сборка для macOS выходит только программой.
    private let helper: URL?
    private var process: Process?
    #endif

    /// - Parameters:
    ///   - dataDirectory: каталог под кэш кусков и состояние движка.
    ///     Не `Caches`: iOS вправе очистить его при нехватке места прямо
    ///     во время просмотра, что даст битый кэш и падение плеера.
    ///   - probe: проверка готовности сервера; подменяется в тестах.
    ///   - helper: только для Mac — путь к программе TorrServer. Без него
    ///     ищется в переменной `GRAIN_TORRSERVER`, потом в пакете
    ///     приложения (`Contents/MacOS/torrserver`).
    public init(
        dataDirectory: URL,
        preferredPort: Int = 8090,
        probe: (any ServerProbe)? = nil,
        helper: URL? = nil
    ) {
        self.dataDirectory = dataDirectory
        self.preferredPort = preferredPort
        self.probe = probe ?? HTTPServerProbe()
        #if os(macOS)
        self.helper = helper ?? Self.bundledHelper
        #endif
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
        #if os(macOS)
        await killLeftover()
        #endif
        for port in preferredPort..<(preferredPort + 10) {
            #if os(macOS)
            // Порт занят чужим TorrServer — свой поднимаем рядом.
            if await probe.waitUntilReady(port: port, timeout: 0.3) { continue }
            #endif
            switch startNative(port: port) {
            case .success:
                guard await probe.waitUntilReady(port: port, timeout: 10) else {
                    _ = stopNative()
                    state = .failed(String(localized: "сервер не ответил"))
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
                state = .failed(String(localized: "движок недоступен на этой платформе"))
                throw EngineError.unavailableOnThisPlatform
            }
        }
        state = .failed(String(localized: "нет свободного порта"))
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
        #if os(macOS)
        guard let helper, FileManager.default.isExecutableFile(atPath: helper.path) else { return .unavailable }
        let process = Process()
        process.executableURL = helper
        process.arguments = [
            "--port", String(port),
            "--path", dataDirectory.path,
            // Только для этого Mac: в сеть движок не смотрит.
            "--ip", "127.0.0.1",
            "--logpath", dataDirectory.appendingPathComponent("torrserver.log").path,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failure(error.localizedDescription)
        }
        self.process = process
        try? String(process.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8)
        return .success
        #elseif canImport(TorrServerKit)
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
        #if os(macOS)
        process?.terminate()
        process?.waitUntilExit()
        process = nil
        try? FileManager.default.removeItem(at: pidFile)
        return ""
        #elseif canImport(TorrServerKit)
        return TorrserverkitStopServer()
        #else
        return ""
        #endif
    }

    /// Отвечает ли встроенный движок прямо сейчас — по данным самой Go-части,
    /// а не по нашему представлению о состоянии.
    public static var nativeIsRunning: Bool {
        #if os(macOS)
        return false
        #elseif canImport(TorrServerKit)
        return TorrserverkitIsRunning()
        #else
        return false
        #endif
    }

    /// Собран ли движок для этой платформы.
    public static var isSupported: Bool {
        #if os(macOS)
        return bundledHelper.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
        #elseif canImport(TorrServerKit)
        return true
        #else
        return false
        #endif
    }
}

#if os(macOS)
extension TorrentEngine {
    /// Движок, вложенный в приложение, или указанный переменной окружения.
    static var bundledHelper: URL? {
        if let path = ProcessInfo.processInfo.environment["GRAIN_TORRSERVER"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle.main.url(forAuxiliaryExecutable: "torrserver")
    }

    private nonisolated var pidFile: URL { dataDirectory.appendingPathComponent("engine.pid") }

    /// Просит движок закрыться и не ждёт: приложение уходит сразу.
    ///
    /// TorrServer закрывается около трёх секунд — сохраняет базу. Раньше
    /// приложение ждало его на главном потоке и висело на выходе. Если он
    /// завис, через шесть секунд его добьёт отдельный сторож, который
    /// переживает приложение. Файл с номером процесса остаётся: по нему
    /// быстрый повторный запуск дождётся прежнего движка.
    public nonisolated func terminateImmediately() {
        guard let pid = recordedPID, Self.isEngine(pid) else { return }
        kill(pid, SIGTERM)
        let watchdog = Process()
        watchdog.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Имя проверяется ещё раз: за это время номер мог достаться другому.
        watchdog.arguments = ["-c", "sleep 6; case \"$(ps -o comm= -p \(pid))\" in *torrserver) kill -9 \(pid);; esac"]
        watchdog.standardInput = FileHandle.nullDevice
        watchdog.standardOutput = FileHandle.nullDevice
        watchdog.standardError = FileHandle.nullDevice
        try? watchdog.run()
    }

    private nonisolated var recordedPID: pid_t? {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return nil }
        return pid
    }

    /// Под этим номером и правда torrserver, а не чужой процесс.
    private nonisolated static func isEngine(_ pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .hasSuffix("torrserver")
    }

    /// Остался прежний движок — после падения приложения или быстрого
    /// перезапуска, пока он закрывается. Дожидаемся: он держит базу и порт.
    private func killLeftover() async {
        guard let pid = recordedPID else { return }
        if Self.isEngine(pid) {
            kill(pid, SIGTERM)
            for _ in 0..<40 where Self.isEngine(pid) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if Self.isEngine(pid) {
                kill(pid, SIGKILL)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        try? FileManager.default.removeItem(at: pidFile)
    }
}
#endif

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
