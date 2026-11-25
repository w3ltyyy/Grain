import Foundation
import GrainIndexers

/// Источники раздач, которые добавил пользователь.
///
/// Ключи лежат отдельно, в защищённом хранилище. На связанные устройства
/// список уезжает вместе с библиотекой — добавлять его второй раз не нужно.
@MainActor
@Observable
final class SourceStore {

    private(set) var list: [SourceConfig] {
        didSet { store() }
    }
    /// Когда список меняли: при синхронизации побеждает более новый.
    private(set) var changedAt: Date?

    @ObservationIgnored var onChange: (() -> Void)?

    private static let listKey = "sources"
    private static let dateKey = "sourcesChangedAt"
    private static func keyName(_ id: UUID) -> String { "source-\(id.uuidString)" }

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.listKey),
           let stored = try? JSONDecoder().decode([SourceConfig].self, from: data) {
            list = stored
            changedAt = defaults.object(forKey: Self.dateKey) as? Date
        } else if let address = defaults.string(forKey: "indexerURL"), let url = SourceProbe.normalize(address) {
            // Адрес, заданный в прежней версии, переносится.
            let source = SourceConfig(kind: .jacred, name: url.host ?? address, address: url.absoluteString)
            list = [source]
            if let key = Keychain.string(for: "indexerKey"), !key.isEmpty { Keychain.set(key, for: Self.keyName(source.id)) }
            changedAt = Date()
            store()
        } else {
            list = []
        }
    }

    var enabled: [SourceConfig] { list.filter(\.isEnabled) }
    var isEmpty: Bool { enabled.isEmpty }

    func key(for source: SourceConfig) -> String? { Keychain.string(for: Self.keyName(source.id)) }

    /// Все включённые источники одним поисковиком.
    var indexer: AggregateIndexer {
        AggregateIndexer(enabled.compactMap { $0.indexer(apiKey: key(for: $0), session: AppNetwork.session) })
    }

    // MARK: - Изменения

    /// Добавляет источник; тот же адрес второй раз не добавляется.
    func add(_ found: SourceProbe.Found, name: String? = nil, trackers: [String] = []) {
        if let index = list.firstIndex(where: { $0.address == found.address }) {
            list[index].isEnabled = true
            if !trackers.isEmpty { list[index].trackers = trackers }
            Keychain.set(found.apiKey, for: Self.keyName(list[index].id))
        } else {
            let source = SourceConfig(kind: found.kind, name: name ?? found.name, address: found.address, trackers: trackers)
            Keychain.set(found.apiKey, for: Self.keyName(source.id))
            list.append(source)
        }
        touch()
    }

    func remove(_ source: SourceConfig) {
        Keychain.set(nil, for: Self.keyName(source.id))
        list.removeAll { $0.id == source.id }
        touch()
    }

    func setEnabled(_ source: SourceConfig, _ enabled: Bool) {
        guard let index = list.firstIndex(where: { $0.id == source.id }), list[index].isEnabled != enabled else { return }
        list[index].isEnabled = enabled
        touch()
    }

    private func touch() {
        changedAt = Date()
        UserDefaults.standard.set(changedAt, forKey: Self.dateKey)
        onChange?()
    }

    private func store() {
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: Self.listKey)
    }

    // MARK: - Синхронизация

    /// Снимок для связанных устройств. Он шифруется вместе с библиотекой.
    struct Shared: Codable {
        var list: [SourceConfig]
        var keys: [String: String]
        var changedAt: Date
    }

    var shared: Shared? {
        guard let changedAt else { return nil }
        let keys = Dictionary(uniqueKeysWithValues: list.compactMap { source in
            key(for: source).map { (source.id.uuidString, $0) }
        })
        return Shared(list: list, keys: keys, changedAt: changedAt)
    }

    func absorb(_ other: Shared) {
        guard other.changedAt > (changedAt ?? .distantPast) else { return }
        for source in list where !other.list.contains(where: { $0.id == source.id }) {
            Keychain.set(nil, for: Self.keyName(source.id))
        }
        for source in other.list {
            Keychain.set(other.keys[source.id.uuidString], for: Self.keyName(source.id))
        }
        list = other.list
        changedAt = other.changedAt
        UserDefaults.standard.set(changedAt, forKey: Self.dateKey)
    }
}

/// Источник из ссылки `grain://source?url=…` — ждёт подтверждения.
struct PendingSource: Identifiable {
    let id = UUID()
    let address: String
    let key: String?
    let name: String?
    let trackers: [String]

    init?(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard let address = value("url"), SourceProbe.normalize(address) != nil else { return nil }
        self.address = address
        key = value("key")
        name = value("name")
        trackers = items.filter { $0.name == "tr" }.compactMap(\.value)
    }
}
