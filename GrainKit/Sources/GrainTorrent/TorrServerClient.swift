import Foundation
import GrainCore

/// HTTP-клиент к встроенному движку.
///
/// Вся содержательная работа с движком идёт через него: наружу Go отдаёт
/// только запуск и остановку. Поэтому клиент не зависит от TorrServerKit
/// и проверяется на macOS против поддельного сервера, без устройства.
public struct TorrServerClient: Sendable {

    public enum ClientError: Error, Sendable, Equatable {
        case notRunning
        case http(status: Int, body: String)
        case decoding(String)
        case transport(String)

        public var message: String {
            switch self {
            case .notRunning: String(localized: "Движок не запущен")
            case .http(let status, _): String(localized: "Движок ответил ошибкой \(status)")
            case .decoding: String(localized: "Движок вернул ответ в неизвестном формате")
            case .transport: String(localized: "Не удалось связаться с движком")
            }
        }
    }

    public let baseURL: URL
    private let session: URLSession

    public init(port: Int, session: URLSession = .shared) {
        // Только петля: движок слушает исключительно 127.0.0.1.
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
        self.session = session
    }

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: - Состояние

    /// Версия движка. Заодно — самая дешёвая проверка живости.
    public func echo() async throws -> String {
        let data = try await send("/echo", method: "GET")
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: - Раздачи

    /// Добавляет раздачу. Принимает и магнит, и ссылку на `.torrent`.
    ///
    /// - Parameter persist: сохранять ли в базе движка. По умолчанию нет:
    ///   своя история ведётся отдельно, а дублирование усложняет очистку.
    @discardableResult
    public func add(
        link: String,
        title: String = "",
        poster: String = "",
        persist: Bool = false
    ) async throws -> EngineTorrent {
        try decode(await send("/torrents", body: [
            "action": "add",
            "link": PublicTrackers.enrich(link),
            "title": title,
            "poster": poster,
            "save_to_db": persist,
        ]))
    }

    /// Отдаёт движку сам файл `.torrent`: список файлов известен сразу, без
    /// ожидания пиров.
    public func upload(torrent data: Data) async throws {
        let boundary = "grain-" + UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"file.torrent\"\r\nContent-Type: application/x-bittorrent\r\n\r\n".utf8)
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: baseURL.appendingPathComponent("torrent/upload"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let reply: Data
        let response: URLResponse
        do {
            (reply, response) = try await session.data(for: request)
        } catch {
            throw ClientError.transport(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(status: http.statusCode, body: String(data: reply, encoding: .utf8) ?? "")
        }
    }

    public func torrent(hash: String) async throws -> EngineTorrent {
        try decode(await send("/torrents", body: [
            "action": "get", "hash": hash.lowercased(),
        ]))
    }

    public func list() async throws -> [EngineTorrent] {
        try decode(await send("/torrents", body: ["action": "list"]))
    }

    /// Убирает раздачу из базы движка.
    public func remove(hash: String) async throws {
        _ = try await send("/torrents", body: ["action": "rem", "hash": hash.lowercased()])
    }

    /// Выгружает раздачу из памяти, оставляя её в базе.
    /// Вызывается при закрытии плеера, чтобы не греть устройство впустую.
    public func drop(hash: String) async throws {
        _ = try await send("/torrents", body: ["action": "drop", "hash": hash.lowercased()])
    }

    /// Дожидается, пока движок получит метаданные и раздача станет читаемой.
    ///
    /// Без этого списка файлов просто нет: сразу после добавления магнита
    /// движок знает только хеш.
    public func waitUntilReady(
        hash: String,
        timeout: TimeInterval = 60,
        poll: TimeInterval = 1
    ) async throws -> EngineTorrent {
        let deadline = Date().addingTimeInterval(timeout)
        var last: EngineTorrent?
        while Date() < deadline {
            let current = try await torrent(hash: hash)
            last = current
            if current.status.isReady, !current.files.isEmpty { return current }
            try? await Task.sleep(for: .seconds(poll))
        }
        if let last { return last }
        throw ClientError.notRunning
    }

    // MARK: - Кэш

    public func cache(hash: String) async throws -> CacheState {
        try decode(await send("/cache", body: [
            "action": "get", "hash": hash.lowercased(),
        ]))
    }

    // MARK: - Настройки

    /// Применяет настройки поверх текущих.
    ///
    /// Движок заменяет конфигурацию целиком: всё, что не передано,
    /// становится нулём. Так однажды обнулился `RetrackersMode`, и раздачи
    /// без трекеров в магните (Rutracker, Kinozal) искали пиров только
    /// через DHT — на телефоне бесконечно. Поэтому сначала читаем текущие
    /// настройки и меняем только свои ключи.
    public func applySettings(_ settings: EngineSettings) async throws {
        var merged = (try? await rawSettings()) ?? [:]
        merged.merge(settings.wireRepresentation) { _, ours in ours }
        _ = try await send("/settings", body: [
            "action": "set",
            "sets": merged,
        ])
    }

    public func rawSettings() async throws -> [String: Any] {
        let data = try await send("/settings", body: ["action": "get"])
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw ClientError.decoding(String(localized: "настройки")) }
        return object
    }

    // MARK: - Воспроизведение

    /// Адрес потока для плеера.
    ///
    /// Имя файла в пути нужно не движку, а плееру: VLCKit и AVPlayer
    /// смотрят на расширение, чтобы подобрать демультиплексор.
    public func streamURL(hash: String, fileID: Int, name: String) -> URL {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("stream").appendingPathComponent(name),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "link", value: hash.lowercased()),
            URLQueryItem(name: "index", value: String(fileID)),
            URLQueryItem(name: "play", value: nil),
        ]
        return components.url!
    }

    /// Запускает предзагрузку буфера перед воспроизведением.
    ///
    /// Движок держит этот запрос открытым до конца предзагрузки, поэтому
    /// звать его надо фоновой задачей, а прогресс смотреть отдельно через
    /// ``torrent(hash:)`` — по полям `preloaded_bytes` и `preload_size`.
    @discardableResult
    public func preload(hash: String, fileID: Int, name: String) async throws -> EngineTorrent {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("stream").appendingPathComponent(name),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "link", value: hash.lowercased()),
            URLQueryItem(name: "index", value: String(fileID)),
            URLQueryItem(name: "preload", value: nil),
            URLQueryItem(name: "stat", value: nil),
        ]
        var request = URLRequest(url: components.url!)
        // Предзагрузка на медленной раздаче идёт минутами.
        request.timeoutInterval = 600

        let data: Data
        do {
            (data, _) = try await session.data(for: request)
        } catch {
            throw ClientError.transport(error.localizedDescription)
        }
        return try decode(data)
    }

    // MARK: - Транспорт

    private func send(
        _ path: String,
        method: String = "POST",
        body: [String: Any]? = nil
    ) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ClientError.transport(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(
                status: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }
        return data
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ClientError.decoding(String(describing: error))
        }
    }
}
