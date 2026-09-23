import SwiftUI
import GrainCore
import GrainIndexers
import GrainTorrent
import GrainMetadata
import GrainLibrary

/// Общее состояние приложения: индексатор, движок, предпочтения.
@MainActor
@Observable
final class AppModel {

    static let defaultIndexerAddress = "https://tracker.example"

    /// Адрес индексатора держится в настройках, а не в коде: такие
    /// сервисы переезжают, и смена домена не должна требовать сборки.
    var indexerAddress: String {
        didSet { UserDefaults.standard.set(indexerAddress, forKey: Keys.indexerAddress) }
    }

    var indexerKey: String {
        didSet { Keychain.set(indexerKey, for: Keys.indexerKey) }
    }

    var preferences: RankingPreferences {
        didSet { save(preferences) }
    }

    /// Каталог. Токен приходит из `App/Config/Secrets.xcconfig` через
    /// Info.plist и в исходниках не лежит.
    let catalog: TMDBClient
    let images = TMDBImages()
    /// Загрузки для просмотра без интернета.
    let downloads = DownloadManager()
    /// Вкладка «Загрузки» появляется с первой загрузкой: пустая вкладка
    /// в панели — лишний шум.
    var showsDownloadsTab = false
    /// Иконка загрузки, летящая с кнопки в панель вкладок.
    private(set) var flight: DownloadFlight?
    /// Сколько раз иконка долетела — повод для отклика и волны в панели.
    private(set) var landings = 0

    var memory = ChoiceMemory.load() {
        didSet { memory.save() }
    }

    /// История просмотра — основа «Продолжить». Лежит файлом в
    /// Application Support, а не в UserDefaults: записей сотни, и каждая
    /// несёт раздачу целиком.
    private(set) var history: WatchHistory = AppModel.loadHistory()

    func record(_ progress: WatchProgress) {
        history.record(progress)
        saveHistory()
    }

    func forget(titleKey: String) {
        history.remove(titleKey: titleKey)
        saveHistory()
    }

    private static var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("History.json")
    }

    private static func loadHistory() -> WatchHistory {
        guard let data = try? Data(contentsOf: historyURL),
              let history = try? JSONDecoder().decode(WatchHistory.self, from: data)
        else { return WatchHistory() }
        return history
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? FileManager.default.createDirectory(
            at: Self.historyURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: Self.historyURL, options: .atomic)
    }

    var indexer: JacRedIndexer {
        let url = URL(string: indexerAddress.trimmingCharacters(in: .whitespaces))
            ?? URL(string: Self.defaultIndexerAddress)!
        return JacRedIndexer(
            baseURL: url,
            apiKey: indexerKey.isEmpty ? nil : indexerKey,
            session: AppNetwork.session
        )
    }

    private let engine: TorrentEngine
    let cacheDirectory: URL
    private var client: TorrServerClient?
    private var starting: Task<TorrServerClient, Error>?

    private enum Keys {
        static let indexerAddress = "indexerURL"
        static let indexerKey = "indexerKey"
        static let preferences = "rankingPreferences"
    }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Не `Caches`: система вправе очистить его прямо во время просмотра.
        let engineDirectory = support.appendingPathComponent("Engine", isDirectory: true)
        cacheDirectory = engineDirectory.appendingPathComponent("Cache", isDirectory: true)
        engine = TorrentEngine(dataDirectory: engineDirectory)

        let token = Bundle.main.object(forInfoDictionaryKey: "TMDBReadToken") as? String ?? ""
        catalog = TMDBClient(token: token, session: AppNetwork.session)

        let defaults = UserDefaults.standard
        indexerAddress = defaults.string(forKey: Keys.indexerAddress) ?? Self.defaultIndexerAddress
        indexerKey = Keychain.string(for: Keys.indexerKey) ?? ""

        if let data = defaults.data(forKey: Keys.preferences),
           let stored = try? JSONDecoder().decode(RankingPreferences.self, from: data) {
            preferences = stored
        } else {
            var initial = RankingPreferences.default
            initial.maxSizeBytes = RankingPreferences.sizeBudget(
                compactDevice: UIDevice.current.userInterfaceIdiom == .phone,
                cellular: false
            )
            preferences = initial
        }
        showsDownloadsTab = !downloads.records.isEmpty
        downloads.clientProvider = { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.engineClient()
        }
    }

    // MARK: - Перелёт в загрузки

    /// Запускает иконку с кнопки загрузки в панель вкладок.
    func launchFlight(from frame: CGRect) {
        flight = DownloadFlight(from: frame)
    }

    /// Иконка на полпути: панель расширяется заранее, чтобы к приземлению
    /// место под вкладку уже было, — иначе иконка падает в пустоту, а
    /// вкладка выскакивает следом.
    func openDownloadsSlot() {
        guard !showsDownloadsTab else { return }
        withAnimation(.smooth(duration: 0.45)) {
            showsDownloadsTab = true
        }
    }

    /// Иконка долетела: волна и отклик.
    func landFlight() {
        flight = nil
        landings += 1
        openDownloadsSlot()
    }

    // MARK: - Движок

    /// Клиент движка. Движок запускается при первом обращении, а не на
    /// старте приложения: холодный запуск не должен ждать Go-рантайм и DHT.
    func engineClient() async throws -> TorrServerClient {
        if let client { return client }
        // Два одновременных вызова — прогрев из карточки и «Смотреть» —
        // ждут один запуск: второй `start` поднял бы движок на другом порту.
        if let starting { return try await starting.value }
        let task = Task { try await self.startEngine() }
        starting = task
        do {
            return try await task.value
        } catch {
            starting = nil
            throw error
        }
    }

    /// Запускает движок заранее, пока зритель читает карточку: к нажатию
    /// «Смотреть» Go-рантайм и DHT уже прогреты.
    func warmUpEngine() {
        guard client == nil, starting == nil else { return }
        Task { _ = try? await engineClient() }
    }

    private func startEngine() async throws -> TorrServerClient {
        let port = try await engine.start()
        let client = TorrServerClient(port: port)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        let device: EngineSettings.DeviceClass =
            UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
        try? await client.applySettings(
            .mobileDefaults(for: device, cachePath: cacheDirectory.path)
        )
        self.client = client
        return client
    }

    // MARK: - Хранилище

    /// Сколько места занимает кэш движка на диске.
    func cacheSize() async -> Int64 {
        let directory = cacheDirectory
        return await Task.detached(priority: .utility) {
            Self.directorySize(directory)
        }.value
    }

    /// Выгружает все раздачи и стирает кэш кусков.
    func clearCache() async {
        if let client, let torrents = try? await client.list() {
            for torrent in torrents {
                try? await client.drop(hash: torrent.hash)
                try? await client.remove(hash: torrent.hash)
            }
        }
        let directory = cacheDirectory
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }.value
    }

    nonisolated private static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let size = (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?
                .totalFileAllocatedSize ?? 0
            total += Int64(size)
        }
        return total
    }

    private func save(_ preferences: RankingPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        UserDefaults.standard.set(data, forKey: Keys.preferences)
    }
}
