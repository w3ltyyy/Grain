import Foundation
import UserNotifications
import GrainLibrary

/// Уведомление «Загрузка завершена».
///
/// Серии, поставленные в очередь вместе, сообщают о себе один раз — когда
/// докачалась последняя: десять уведомлений подряд никому не нужны.
@MainActor
enum DownloadAlerts {

    static let key = "downloadAlerts"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Разрешение спрашивается при первой загрузке, а не при запуске.
    static func requestPermission() {
        guard isEnabled else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    static func finished(_ record: DownloadRecord, in downloads: DownloadManager) {
        guard isEnabled else { return }
        let siblings = downloads.records(titleKey: record.titleKey)
        guard !siblings.contains(where: \.isActive) else { return }

        let content = UNMutableNotificationContent()
        content.title = record.title
        // Всё, что докачалось этой пачкой: добавлено вместе с последней.
        let batch = siblings.filter { $0.isFinished && abs($0.createdAt.timeIntervalSince(record.createdAt)) < 5 }
        if batch.count > 1 {
            content.body = String(localized: "Загружено: \(batch.count) \(Plural.form(batch.count, "серия", "серии", "серий"))")
        } else if record.episode != nil {
            content.body = String(localized: "\(record.details) — загрузка завершена")
        } else {
            content.body = String(localized: "Загрузка завершена")
        }
        content.sound = .default
        content.userInfo = ["screen": "downloads"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "download-\(record.titleKey)", content: content, trigger: nil
        ))
    }
}
