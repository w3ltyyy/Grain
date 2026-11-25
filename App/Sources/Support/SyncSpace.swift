import Foundation
import CryptoKit

/// Пространство синхронизации: случайный идентификатор и ключ шифрования.
///
/// Оба живут только на устройствах. Сервер (`server/sync`) хранит снимки
/// библиотек, зашифрованные этим ключом, и адресует их идентификатором —
/// историю просмотров он прочитать не может.
struct SyncSpace: Equatable, Sendable {
    /// 16 случайных байт в base64url — знание идентификатора и есть доступ.
    let id: String
    let key: SymmetricKey

    static func == (a: SyncSpace, b: SyncSpace) -> Bool {
        a.id == b.id && a.key.withUnsafeBytes { Data($0) } == b.key.withUnsafeBytes { Data($0) }
    }

    static func generate() -> SyncSpace {
        SyncSpace(id: Base64URL.encode(Data.random(count: 16)), key: SymmetricKey(size: .bits256))
    }

    var keyString: String { Base64URL.encode(key.withUnsafeBytes { Data($0) }) }

    init(id: String, key: SymmetricKey) {
        self.id = id
        self.key = key
    }

    init?(id: String, keyString: String) {
        guard id.count >= 22, let raw = Base64URL.decode(keyString), raw.count == 32 else { return nil }
        self.init(id: id, key: SymmetricKey(data: raw))
    }

    // MARK: Хранение

    private static let account = "syncSpace"

    static func load() -> SyncSpace? {
        guard let stored = Keychain.string(for: account) else { return nil }
        let parts = stored.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return SyncSpace(id: parts[0], keyString: parts[1])
    }

    func save() { Keychain.set("\(id).\(keyString)", for: Self.account) }
    static func forget() { Keychain.set(nil, for: account) }

    // MARK: Шифрование

    /// Снимок сжимается и шифруется AES-GCM: сервер видит только шум.
    func seal(_ plain: Data) throws -> Data {
        let packed = (try? (plain as NSData).compressed(using: .zlib) as Data) ?? plain
        guard let sealed = try AES.GCM.seal(packed, using: key).combined else {
            throw SyncError.crypto
        }
        return sealed
    }

    func open(_ sealed: Data) throws -> Data {
        let packed = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
        return (try? (packed as NSData).decompressed(using: .zlib) as Data) ?? packed
    }

    // MARK: QR

    /// Ссылка в QR-коде. Её открывает и системная Камера iPhone — Grain
    /// привяжется сам.
    func pairingLink(deviceName: String) -> URL {
        var components = URLComponents()
        components.scheme = "grain"
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "s", value: id),
            URLQueryItem(name: "k", value: keyString),
            URLQueryItem(name: "n", value: deviceName),
        ]
        return components.url!
    }

    /// Пространство и имя устройства из ссылки `grain://pair?…`.
    static func fromPairingLink(_ url: URL) -> (space: SyncSpace, deviceName: String?)? {
        guard url.scheme == "grain", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "s" })?.value,
              let key = items.first(where: { $0.name == "k" })?.value,
              let space = SyncSpace(id: id, keyString: key)
        else { return nil }
        return (space, items.first { $0.name == "n" }?.value)
    }
}

enum SyncError: LocalizedError {
    case crypto
    case server(Int)
    case codeNotFound
    case tooManyDevices
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .crypto: String(localized: "Не удалось расшифровать — похоже, ключ не тот")
        case .server(let code): String(localized: "Сервер синхронизации ответил \(code)")
        case .codeNotFound: String(localized: "Код не найден или уже устарел")
        case .tooManyDevices: String(localized: "Связано слишком много устройств — отвяжите лишнее")
        case .transport(let message): message
        }
    }
}

// MARK: - Код привязки

/// Восемь символов вроде «K7Q2 M9XD» — для устройства без камеры.
///
/// Сервер хранит пропуск (пространство и ключ), зашифрованный ключом из
/// кода, под адресом, тоже выведенным из кода, — сам код сервер не видит.
/// Пропуск живёт 10 минут и отдаётся один раз; попытки забрать ограничены,
/// так что подобрать восьмисимвольный код перебором нельзя.
enum PairingCode {
    /// Без похожих символов: нет 0/O, 1/I/L.
    static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")
    static let length = 8

    static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &generator)! })
    }

    /// Ввод зрителя: регистр, пробелы и дефисы не важны. Символов, которых
    /// в коде не бывает, просто нет.
    static func normalize(_ input: String) -> String {
        String(input.uppercased().filter { alphabet.contains($0) }.prefix(length))
    }

    static func lookup(_ code: String) -> String {
        SHA256.hash(data: Data("grain-pair-id-v1:\(code)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func key(_ code: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data("grain-pair-key-v1:\(code)".utf8)))
    }

    /// «K7Q2M9XD» → «K7Q2 M9XD».
    static func display(_ code: String) -> String {
        guard code.count == length else { return code }
        return String(code.prefix(4)) + " " + String(code.suffix(4))
    }
}

// MARK: - Сервер

/// Клиент сервера синхронизации (`server/sync`).
struct SyncServer: Sendable {
    /// Сервер задан при сборке. Без него остаётся папка iCloud.
    static var isConfigured: Bool { base.host != "invalid.invalid" }

    /// Адрес задаётся при сборке (`GRAIN_SYNC_URL`).
    static let base: URL = (Bundle.main.object(forInfoDictionaryKey: "GrainSyncURL") as? String)
        .flatMap(URL.init(string:)) ?? URL(string: "https://invalid.invalid/")!

    let session: URLSession

    struct RemoteSnapshot: Decodable {
        let device: String
        let version: Int64
        let updatedAt: Int64
        let blob: Data
    }

    struct SpaceReply: Decodable {
        let version: Int64
        let snapshots: [RemoteSnapshot]
        /// Все устройства пространства сейчас. Нет у старого сервера.
        let devices: [String]?
    }

    /// Снимки, изменившиеся после версии `since`.
    func snapshots(space: String, since: Int64) async throws -> SpaceReply {
        var components = URLComponents(url: Self.base.appendingPathComponent("spaces/\(space)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "since", value: String(since))]
        let (data, _) = try await send(URLRequest(url: components.url!))
        return try JSONDecoder().decode(SpaceReply.self, from: data)
    }

    @discardableResult
    func upload(space: String, device: String, sealed: Data) async throws -> Int64 {
        var request = URLRequest(url: Self.base.appendingPathComponent("spaces/\(space)/devices/\(device)"))
        request.httpMethod = "PUT"
        request.httpBody = sealed
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, _) = try await send(request)
        struct Reply: Decodable { let version: Int64 }
        return (try? JSONDecoder().decode(Reply.self, from: data).version) ?? 0
    }

    func remove(space: String, device: String) async throws {
        var request = URLRequest(url: Self.base.appendingPathComponent("spaces/\(space)/devices/\(device)"))
        request.httpMethod = "DELETE"
        _ = try await send(request)
    }

    /// Пропуск для кода: пространство, ключ и имя этого устройства,
    /// зашифрованные ключом из кода.
    func publish(code: String, space: SyncSpace, deviceName: String) async throws {
        let pass = Pass(s: space.id, k: space.keyString, n: deviceName)
        let plain = try JSONEncoder().encode(pass)
        guard let sealed = try AES.GCM.seal(plain, using: PairingCode.key(code)).combined else { throw SyncError.crypto }
        var request = URLRequest(url: Self.base.appendingPathComponent("pairings/\(PairingCode.lookup(code))"))
        request.httpMethod = "PUT"
        request.httpBody = sealed
        _ = try await send(request)
    }

    /// Забрать пропуск по коду — один раз.
    func redeem(code: String) async throws -> (space: SyncSpace, deviceName: String?) {
        let request = URLRequest(url: Self.base.appendingPathComponent("pairings/\(PairingCode.lookup(code))"))
        let data: Data
        do {
            (data, _) = try await send(request)
        } catch SyncError.server(404) {
            throw SyncError.codeNotFound
        }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: PairingCode.key(code))
        let pass = try JSONDecoder().decode(Pass.self, from: plain)
        guard let space = SyncSpace(id: pass.s, keyString: pass.k) else { throw SyncError.crypto }
        return (space, pass.n)
    }

    private struct Pass: Codable { let s: String; let k: String; let n: String? }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SyncError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw SyncError.server(0) }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 409: throw SyncError.tooManyDevices
        default: throw SyncError.server(http.statusCode)
        }
    }
}

// MARK: - Мелочи

enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ string: String) -> Data? {
        var base = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        return Data(base64Encoded: base)
    }
}

extension Data {
    static func random(count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}
