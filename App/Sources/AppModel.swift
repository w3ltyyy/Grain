import SwiftUI
import GrainCore
import GrainIndexers
import GrainTorrent

/// Общее состояние приложения: индексатор, движок, предпочтения.
@MainActor
@Observable
final class AppModel {

    let indexer: JacRedIndexer
    var preferences: RankingPreferences

    private let engine: TorrentEngine
    private let cacheDirectory: URL
    private var client: TorrServerClient?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Не `Caches`: система вправе очистить его прямо во время просмотра.
        let engineDirectory = support.appendingPathComponent("Engine", isDirectory: true)
        cacheDirectory = engineDirectory.appendingPathComponent("Cache", isDirectory: true)
        engine = TorrentEngine(dataDirectory: engineDirectory)

        // Адрес индексатора держится в настройках, а не в коде: такие
        // сервисы переезжают, и смена домена не должна требовать сборки.
        let address = UserDefaults.standard.string(forKey: "indexerURL") ?? "https://tracker.example"
        indexer = JacRedIndexer(baseURL: URL(string: address)!)

        var preferences = RankingPreferences.default
        preferences.maxSizeBytes = RankingPreferences.sizeBudget(
            compactDevice: UIDevice.current.userInterfaceIdiom == .phone,
            cellular: false
        )
        self.preferences = preferences
    }

    /// Клиент движка. Движок запускается при первом обращении, а не на
    /// старте приложения: холодный запуск не должен ждать Go-рантайм и DHT.
    func engineClient() async throws -> TorrServerClient {
        if let client { return client }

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
}
