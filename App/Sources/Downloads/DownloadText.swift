import Foundation
import GrainLibrary

/// Подписи загрузок — одни и те же в списке, листе и карточке.
enum DownloadText {

    /// «2,4 МБ/с · ещё 6 мин», «Пауза · 1,2 из 8 ГБ».
    static func status(_ record: DownloadRecord, speed: Double, hold: DownloadManager.Hold?) -> String {
        let total = size(record.totalBytes)
        let received = size(record.receivedBytes)
        switch record.status {
        case .downloading:
            guard record.isResolved else { return String(localized: "Подключение к раздаче") }
            guard speed > 0 else { return String(localized: "\(received) из \(total)") }
            let left = Double(max(0, record.totalBytes - record.receivedBytes)) / speed
            return String(localized: "\(rate(speed)) · ещё \(duration(left))")
        case .queued: return hold?.message ?? String(localized: "В очереди")
        case .paused: return record.receivedBytes > 0 ? String(localized: "Пауза · \(received) из \(total)") : String(localized: "Пауза")
        case .failed(let message): return message
        case .finished: return total
        }
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func rate(_ speed: Double) -> String {
        let value = (speed / 1_048_576).formatted(.number.precision(.fractionLength(1)))
        return String(localized: "\(value) МБ/с")
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 1 { return String(localized: "меньше минуты") }
        if minutes < 60 { return String(localized: "\(minutes) мин") }
        return String(localized: "\(minutes / 60) ч \(minutes % 60) мин")
    }
}
