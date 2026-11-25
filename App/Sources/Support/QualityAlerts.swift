import Foundation
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif
import GrainCore
import GrainIndexers
import GrainMetadata
import GrainRelease

/// «Сообщить, когда выйдет в хорошем качестве».
///
/// Свежий фильм часто есть только экранкой или его нет вовсе. Зритель
/// просит сообщить — и раз в несколько часов (в фоне, когда iOS даст
/// время, и при открытии приложения) раздачи фильма проверяются заново.
/// Как только находится не экранка хотя бы в HD и с живыми сидами,
/// приходит уведомление, а фильм перестаёт проверяться.
@MainActor
enum QualityAlerts {
    static let taskID = "app.grain.quality"
    private static let watchesKey = "qualityWatches"
    private static let lastCheckKey = "qualityCheckedAt"

    struct Watch: Codable {
        let item: MediaSummary
        let addedAt: Date
    }

    private static func key(_ item: MediaSummary) -> String { "\(item.kind.rawValue):\(item.id)" }

    static var watches: [String: Watch] {
        get {
            UserDefaults.standard.data(forKey: watchesKey)
                .flatMap { try? JSONDecoder().decode([String: Watch].self, from: $0) } ?? [:]
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: watchesKey)
        }
    }

    static func isWatching(_ item: MediaSummary) -> Bool { watches[key(item)] != nil }

    /// Начать следить. `false` — уведомления запрещены.
    static func watch(_ item: MediaSummary) async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return false }
        watches[key(item)] = Watch(item: item, addedAt: Date())
        schedule()
        return true
    }

    static func unwatch(_ item: MediaSummary) {
        watches[key(item)] = nil
    }

    // MARK: - Когда проверять

    static func register(model: AppModel) {
        #if os(iOS)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else { return }
            let work = Task { @MainActor in
                await check(model: model)
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = { work.cancel() }
            Task { @MainActor in schedule() }
        }
        #endif
    }

    static func schedule() {
        #if os(iOS)
        guard !watches.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date().addingTimeInterval(6 * 3600)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    /// При открытии приложения — не чаще раза в шесть часов.
    static func checkIfDue(model: AppModel) async {
        guard !watches.isEmpty else { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 6 * 3600 else { return }
        await check(model: model)
    }

    // MARK: - Проверка

    static func check(model: AppModel) async {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
        for (key, watch) in watches {
            guard !Task.isCancelled else { return }
            // Через полгода фильм либо вышел, либо уже не нужен.
            if Date().timeIntervalSince(watch.addedAt) > 180 * 86_400 {
                watches[key] = nil
                continue
            }
            guard let found = await goodRelease(for: watch.item, model: model) else { continue }
            post(item: watch.item, summary: found)
            watches[key] = nil
        }
    }

    /// Есть ли раздача, которую стоит смотреть: не экранка, от 720p и с
    /// живыми сидами. Возвращает «Full HD · Официальный дубляж».
    private static func goodRelease(for item: MediaSummary, model: AppModel) async -> String? {
        let details = try? await model.catalog.movie(id: item.id)
        let query = IndexerQuery(
            imdbID: details?.imdbID, tmdbID: item.id,
            title: item.title, originalTitle: item.originalTitle, year: item.year,
            mediaType: .movie, runtimeMinutes: details?.runtime
        )
        guard let candidates = try? await model.searchIndexer.search(query) else { return nil }
        let good = candidates.filter { candidate in
            let r = candidate.parsed
            guard !r.isScreener, let resolution = r.resolution, resolution != .sd480 else { return false }
            return candidate.seeders >= 3
        }
        guard !good.isEmpty else { return nil }
        var preferences = model.preferences
        preferences.allowScreeners = false
        guard let pick = WatchOptionsBuilder().build(from: good, preferences: preferences).recommended else { return nil }
        return "\(pick.tier.tier.label) · \(pick.voice.identity.displayLabel)"
    }

    private static func post(item: MediaSummary, summary: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "«\(item.title)» вышел в хорошем качестве")
        content.body = summary
        content.sound = .default
        if let data = try? JSONEncoder().encode(item) { content.userInfo = ["item": data] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "quality-\(item.id)", content: content, trigger: nil
        ))
    }
}
