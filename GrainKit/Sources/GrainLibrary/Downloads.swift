import Foundation
import GrainCore
import GrainMetadata

/// Скачанный или скачиваемый файл — для просмотра без интернета.
///
/// Скачивается один видеофайл раздачи: фильм или серия. Встроенные в
/// контейнер дорожки и субтитры едут вместе с ним, внешние — нет.
public struct DownloadRecord: Codable, Identifiable, Hashable, Sendable {

    public enum Status: Codable, Hashable, Sendable {
        case queued
        case downloading
        case paused
        case failed(String)
        case finished
    }

    public let id: UUID
    /// Ключ тайтла в истории — тот же, что у «Продолжить просмотр».
    public var titleKey: String
    public var item: MediaSummary?
    public var title: String
    /// «S1E3 · LostFilm · 1080p».
    public var details: String
    public var season: Int?
    public var episode: Int?
    public var candidate: TorrentCandidate
    public var voice: String?
    /// Номер и имя файла внутри раздачи. Пока раздача не открыта, файл
    /// неизвестен: номер отрицательный, имя пустое.
    public var fileID: Int
    public var fileName: String
    public var totalBytes: Int64
    public var receivedBytes: Int64
    public var status: Status
    public var createdAt: Date
    /// Запасные раздачи того же перевода: первая не ответила — берётся
    /// следующая. Нет у записей прежних версий.
    public var alternates: [TorrentCandidate]?

    public init(
        id: UUID = UUID(),
        titleKey: String,
        item: MediaSummary?,
        title: String,
        details: String,
        season: Int?,
        episode: Int?,
        candidate: TorrentCandidate,
        voice: String?,
        fileID: Int,
        fileName: String,
        totalBytes: Int64,
        receivedBytes: Int64 = 0,
        status: Status = .queued,
        createdAt: Date = Date(),
        alternates: [TorrentCandidate]? = nil
    ) {
        self.id = id
        self.titleKey = titleKey
        self.item = item
        self.title = title
        self.details = details
        self.season = season
        self.episode = episode
        self.candidate = candidate
        self.voice = voice
        self.fileID = fileID
        self.fileName = fileName
        self.totalBytes = totalBytes
        self.receivedBytes = receivedBytes
        self.status = status
        self.createdAt = createdAt
        self.alternates = alternates
    }

    /// Номер файла до того, как раздача открыта.
    public static let unresolvedFile = -1

    /// Файл внутри раздачи уже найден. До этого размер — только оценка.
    public var isResolved: Bool { fileID >= 0 }

    /// Та же серия того же тайтла (у фильма — сам фильм).
    public func covers(titleKey: String, season: Int?, episode: Int?) -> Bool {
        self.titleKey == titleKey && self.season == season && self.episode == episode
    }

    public var fraction: Double {
        totalBytes > 0 ? min(1, Double(receivedBytes) / Double(totalBytes)) : 0
    }

    public var isFinished: Bool { status == .finished }

    public var isActive: Bool { status == .downloading || status == .queued }

    /// Имя файла на диске. Своё, а не из раздачи: там бывают символы,
    /// которые файловая система не любит, и одинаковые имена у разных
    /// раздач. Расширение сохраняется — по нему VLC выбирает демультиплексор.
    public var localName: String {
        let ext = (fileName as NSString).pathExtension
        return ext.isEmpty ? id.uuidString : "\(id.uuidString).\(ext.lowercased())"
    }

    /// Тот же файл той же раздачи уже в списке — второй раз не качаем.
    public func matches(infoHash: InfoHash, fileID: Int) -> Bool {
        candidate.infoHash == infoHash && self.fileID == fileID
    }
}

/// Решения, которые не зависят от сети и диска.
public enum DownloadPlanner {

    /// Заголовок докачки с места обрыва. Движок отдаёт поток с `Range`,
    /// поэтому начатый файл не приходится качать заново.
    public static func rangeHeader(received: Int64) -> String? {
        received > 0 ? "bytes=\(received)-" : nil
    }

    /// Хватит ли места: сам файл плюс запас, чтобы не забить телефон
    /// под завязку — иначе iOS начинает выгружать чужие данные.
    public static func hasRoom(
        available: Int64,
        needed: Int64,
        alreadyReceived: Int64 = 0,
        reserve: Int64 = 1 << 30
    ) -> Bool {
        available - reserve >= needed - alreadyReceived
    }

    /// Сколько ещё предстоит скачать всему, что стоит в очереди.
    public static func pending(in records: [DownloadRecord]) -> Int64 {
        records.filter(\.isActive).reduce(0) { $0 + max(0, $1.totalBytes - $1.receivedBytes) }
    }

    /// Файл докачан. Движок иногда закрывает поток на последних байтах
    /// без ошибки, поэтому сверяется размер, а не только отсутствие ошибки.
    public static func isComplete(received: Int64, total: Int64) -> Bool {
        total > 0 && received >= total
    }

    /// После перезапуска приложения активные загрузки снова ставятся в
    /// очередь: движок в прошлом процессе остановился вместе с ним.
    public static func afterRelaunch(_ records: [DownloadRecord]) -> [DownloadRecord] {
        records.map { record in
            var copy = record
            if copy.status == .downloading { copy.status = .queued }
            return copy
        }
    }

    /// Какую загрузку запускать следующей: по одной за раз, в порядке
    /// добавления — несколько сразу делили бы скорость и не кончались.
    ///
    /// - Parameter skipping: записи, которые сейчас пробовать рано.
    public static func next(in records: [DownloadRecord], skipping: Set<UUID> = []) -> DownloadRecord? {
        guard !records.contains(where: { $0.status == .downloading }) else { return nil }
        return records
            .filter { $0.status == .queued && !skipping.contains($0.id) }
            .min { $0.createdAt < $1.createdAt }
    }
}
