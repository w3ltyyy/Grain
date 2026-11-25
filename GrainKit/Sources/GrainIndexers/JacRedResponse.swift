import Foundation
import GrainCore

/// Объект ответа `/api/v1.0/torrents`.
///
/// Поля `quality` и `voices` намеренно не используются как источник
/// истины: в живой выдаче `quality` равно 480 у 42% раздач и означает
/// «не распознано», а `voices` пуст у 28%. Они оставлены только для
/// сверки в тестах.
struct JacRedTorrent: Decodable, Sendable {
    let tracker: String
    let url: String?
    let title: String
    let size: Int64
    let createTime: String?
    let updateTime: String?
    let sid: Int
    let pir: Int
    let magnet: String
    let name: String?
    let originalname: String?
    let relased: Int?
    let quality: Int?
    let voices: [String]?
    let seasons: [Int]?
    let types: [String]?
}

enum JacRedDate {
    /// Индексатор отдаёт две разные формы в соседних полях одного объекта:
    /// `2015-03-17T00:00:00` и `2026-03-11T12:54:52.5907688Z`.
    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        for formatter in formatters {
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }

    private static let formatters: [DateFormatter] = {
        ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSS'Z'",
         "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
         "yyyy-MM-dd'T'HH:mm:ss'Z'",
         "yyyy-MM-dd'T'HH:mm:ss"].map {
            let f = DateFormatter()
            f.dateFormat = $0
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            return f
        }
    }()
}
