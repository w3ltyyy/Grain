import Foundation

/// Источник раздач, добавленный пользователем.
///
/// Своих адресов в приложении нет: что и откуда искать, решает
/// пользователь. Тип определяется сам — по тому, как отвечает адрес.
public struct SourceConfig: Codable, Hashable, Identifiable, Sendable {

    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Агрегатор с API JacRed.
        case jacred
        /// Torznab: Jackett, Prowlarr и совместимые.
        case torznab
        /// Дополнение Stremio (`manifest.json`).
        case stremio

        public var label: String {
            switch self {
            case .jacred: "JacRed"
            case .torznab: "Torznab"
            case .stremio: "Stremio"
            }
        }
    }

    public let id: UUID
    public var kind: Kind
    public var name: String
    /// Адрес без ключа: ключ хранится отдельно, в защищённом хранилище.
    public var address: String
    public var isEnabled: Bool
    /// Трекеры, которые дописываются к магнитам этого источника.
    public var trackers: [String]

    public init(id: UUID = UUID(), kind: Kind, name: String, address: String, isEnabled: Bool = true, trackers: [String] = []) {
        self.id = id
        self.kind = kind
        self.name = name
        self.address = address
        self.isEnabled = isEnabled
        self.trackers = trackers
    }

    public var host: String { URL(string: address)?.host ?? address }

    /// Клиент источника; `nil`, если адрес не разобрать.
    public func indexer(apiKey: String?, session: URLSession, timeout: TimeInterval = 20) -> (any Indexer)? {
        guard let url = URL(string: address), url.host != nil else { return nil }
        let key = apiKey.flatMap { $0.isEmpty ? nil : $0 }
        let base: any Indexer = switch kind {
        case .jacred: JacRedIndexer(baseURL: url, apiKey: key, session: session, timeout: max(timeout, 45), attempts: 2, cache: .shared)
        case .torznab: TorznabIndexer(baseURL: url, apiKey: key, name: name, session: session, timeout: timeout)
        case .stremio: StremioIndexer(baseURL: url, name: name, session: session, timeout: timeout)
        }
        return trackers.isEmpty ? base : TrackerAddingIndexer(base, trackers: trackers)
    }
}

/// Узнаёт, что за источник отвечает по адресу.
public struct SourceProbe: Sendable {

    public struct Found: Sendable, Hashable {
        public let kind: SourceConfig.Kind
        public let name: String
        /// Адрес в том виде, в каком его хранить.
        public let address: String
        /// Ключ, если он был прямо в адресе.
        public let apiKey: String?
    }

    public enum Failure: Error, Sendable, Equatable {
        case badAddress, unreachable, unknown, unauthorized

        public var message: String {
            switch self {
            case .badAddress: String(localized: "Некорректный адрес")
            case .unreachable: String(localized: "Адрес не отвечает")
            case .unknown: String(localized: "Формат не распознан. Поддерживаются JacRed, Torznab и дополнения Stremio")
            case .unauthorized: String(localized: "Неверный ключ доступа")
            }
        }
    }

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func detect(_ raw: String, apiKey: String?) async throws -> Found {
        guard let url = Self.normalize(raw) else { throw Failure.badAddress }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let embedded = components?.queryItems?.first { $0.name.lowercased() == "apikey" }?.value
        components?.queryItems = nil
        components?.fragment = nil
        guard let clean = components?.url else { throw Failure.badAddress }
        let key = [apiKey, embedded].compactMap { $0 }.first { !$0.isEmpty }

        var reached = false
        var unauthorized = false

        // Дополнение Stremio: `…/manifest.json`.
        let manifest = clean.lastPathComponent == "manifest.json" ? clean : clean.appendingPathComponent("manifest.json")
        if let (data, status) = await get(manifest) {
            reached = true
            if (200..<300).contains(status), let name = Self.stremioName(data) {
                return Found(kind: .stremio, name: name, address: manifest.deletingLastPathComponent().absoluteString, apiKey: nil)
            }
        }

        // JacRed — раньше Torznab: он умеет отвечать и как Jackett, но свой
        // API у него полнее.
        for path in ["api/v1.0/conf", "version", "lastupdatedb"] {
            guard let (data, status) = await get(clean.appendingPathComponent(path)) else { continue }
            reached = true
            let text = String(decoding: data.prefix(400), as: UTF8.self)
            let looksRight = path == "api/v1.0/conf" ? text.contains("apikey") : !text.contains("<") && !text.isEmpty && text.count < 80
            if (200..<300).contains(status), looksRight {
                return Found(kind: .jacred, name: clean.host ?? "JacRed", address: clean.absoluteString, apiKey: key)
            }
        }

        // Torznab: `?t=caps` отвечает XML со списком возможностей.
        for candidate in TorznabIndexer.endpoints(for: clean) {
            var request = URLComponents(url: candidate, resolvingAgainstBaseURL: false)
            request?.queryItems = [URLQueryItem(name: "t", value: "caps")] + (key.map { [URLQueryItem(name: "apikey", value: $0)] } ?? [])
            guard let target = request?.url, let (data, status) = await get(target) else { continue }
            reached = true
            let text = String(decoding: data.prefix(4000), as: UTF8.self)
            if text.contains("<caps") {
                return Found(kind: .torznab, name: Self.torznabName(text) ?? clean.host ?? "Torznab",
                             address: candidate.absoluteString, apiKey: key)
            }
            if text.contains("<error"), text.contains("code=\"100\"") || text.contains("code=\"101\"") { unauthorized = true }
            if status == 401 || status == 403 { unauthorized = true }
        }

        if unauthorized { throw Failure.unauthorized }
        throw reached ? Failure.unknown : Failure.unreachable
    }

    /// Адрес можно вставить как угодно: без схемы, с `stremio://`, с пробелами.
    public static func normalize(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.lowercased().hasPrefix("stremio://") { text = String(text.dropFirst("stremio://".count)) }
        if !text.contains("://") {
            let host = String(text.prefix { $0 != "/" && $0 != ":" })
            text = (isLocal(host) ? "http://" : "https://") + text
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Адрес домашней сети: там обычно нет HTTPS.
    static func isLocal(_ host: String) -> Bool {
        if !host.contains(".") || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1]))
    }

    static func stremioName(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resources = object["resources"] as? [Any] else { return nil }
        let streams = resources.contains { item in
            (item as? String) == "stream" || ((item as? [String: Any])?["name"] as? String) == "stream"
        }
        return streams ? object["name"] as? String ?? "Stremio" : nil
    }

    static func torznabName(_ xml: String) -> String? {
        guard let range = xml.range(of: #"<server[^>]*title="([^"]+)""#, options: .regularExpression) else { return nil }
        let tag = xml[range]
        guard let start = tag.range(of: "title=\"")?.upperBound else { return nil }
        return String(tag[start...].prefix { $0 != "\"" })
    }

    private func get(_ url: URL) async -> (Data, Int)? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        guard let (data, response) = try? await session.data(for: request) else { return nil }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
