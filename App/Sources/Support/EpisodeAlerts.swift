import Foundation
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif
import GrainMetadata

/// Уведомления о новых сериях.
///
/// Раз в несколько часов — в фоне, когда iOS даст время, и при каждом
/// открытии приложения — сериалы из истории и «Буду смотреть» сверяются
/// с каталогом. Если последняя вышедшая серия сменилась, приходит
/// уведомление. Первая проверка только запоминает текущее состояние:
/// иначе включение уведомлений обрушило бы десяток старых серий разом.
@MainActor
enum EpisodeAlerts {
    static let taskID = "app.grain.episodes"
    private static let knownKey = "knownEpisodes"
    private static let lastCheckKey = "episodesCheckedAt"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "episodeAlerts") }

    /// Включение: разрешение на уведомления и первая, тихая сверка.
    static func enable(model: AppModel) async {
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else {
            UserDefaults.standard.set(false, forKey: "episodeAlerts")
            return
        }
        await check(model: model, notify: false)
        schedule()
    }

    /// Регистрирует фоновую проверку. Вызывается до конца запуска.
    ///
    /// На Mac фоновых задач iOS нет: там сверка идёт при открытии и
    /// раз в несколько часов, пока приложение запущено.
    static func register(model: AppModel) {
        #if os(iOS)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else { return }
            let work = Task { @MainActor in
                await check(model: model, notify: true)
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = { work.cancel() }
            Task { @MainActor in schedule() }
        }
        #endif
    }

    static func schedule() {
        #if os(iOS)
        guard isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date().addingTimeInterval(4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    /// Сверка при открытии приложения — не чаще раза в три часа.
    static func checkIfDue(model: AppModel) async {
        guard isEnabled else { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 3 * 3600 else { return }
        await check(model: model, notify: true)
    }

    static func check(model: AppModel, notify: Bool) async {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
        var known = UserDefaults.standard.dictionary(forKey: knownKey) as? [String: String] ?? [:]
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))

        for show in followedShows(model) {
            guard !Task.isCancelled,
                  let details = try? await model.catalog.show(id: show.id),
                  let last = details.lastEpisode,
                  let aired = last.airDate, aired <= today
            else { continue }
            let key = "tv:\(show.id)"
            if notify, let previous = known[key], previous != last.code {
                post(show: show, episode: last)
            }
            known[key] = last.code
        }
        UserDefaults.standard.set(known, forKey: knownKey)
    }

    /// Сериалы, за которыми зритель следит: что смотрел и что отложил.
    private static func followedShows(_ model: AppModel) -> [MediaSummary] {
        let watched = model.history.recentTitles.compactMap(\.item).filter { $0.kind == .tv }
        let saved = model.watchlist.items.filter { $0.kind == .tv }
        var seen = Set<Int>()
        return (watched + saved).filter { seen.insert($0.id).inserted }.prefix(25).map { $0 }
    }

    private static func post(show: MediaSummary, episode: EpisodeRef) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Новая серия «\(show.title)»")
        var body = String(localized: "Сезон \(episode.seasonNumber), серия \(episode.episodeNumber)")
        if let name = episode.name, !name.isEmpty { body += " — «\(name)»" }
        content.body = body
        content.sound = .default
        if let data = try? JSONEncoder().encode(show) {
            content.userInfo = ["item": data]
        }
        let request = UNNotificationRequest(
            identifier: "episode-\(show.id)-\(episode.code)", content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    /// Сериал из уведомления, на которое нажали.
    nonisolated static func item(from userInfo: [AnyHashable: Any]) -> MediaSummary? {
        guard let data = userInfo["item"] as? Data else { return nil }
        return try? JSONDecoder().decode(MediaSummary.self, from: data)
    }
}

/// Принимает нажатия на уведомления и открывает карточку сериала.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    weak var model: AppModel?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        if info["screen"] as? String == "downloads" {
            await MainActor.run {
                model?.player.minimize()
                model?.selectedTab = "downloads"
            }
            return
        }
        guard let item = EpisodeAlerts.item(from: info) else { return }
        await MainActor.run { model?.open(.title(item)) }
    }

    /// Уведомление видно и при открытом приложении.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Список загрузок и так на экране — сообщать о нём незачем.
        if notification.request.content.userInfo["screen"] as? String == "downloads",
           await MainActor.run(body: { model?.selectedTab == "downloads" && model?.player.mode != .full }) {
            return []
        }
        return [.banner, .sound]
    }
}
