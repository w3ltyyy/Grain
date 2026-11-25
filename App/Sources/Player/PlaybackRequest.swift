import Foundation
import GrainMetadata
import GrainPlayer

/// Что и как воспроизводить.
struct PlaybackRequest: Identifiable {
    let id = UUID()
    let url: URL
    /// Название фильма или сериала — не раздачи.
    let title: String
    /// Карточка каталога: для мини-плеера, истории и выученных таймингов.
    var item: MediaSummary?
    /// Ключ тайтла — общий с историей просмотра.
    var titleKey: String?
    var season: Int?
    var episode: Int?
    /// Раздача в движке — выгружается, когда плеер закрыт совсем.
    var torrentHash: String?
    var externalAudio: [LabeledTrack] = []
    var subtitles: [LabeledTrack] = []
    /// Перевод, выбранный в листе «Как смотреть», — по нему включится
    /// совпадающая дорожка.
    var voice: String?
    /// Файл в HDR или Dolby Vision — пробовать системный плеер: он
    /// показывает их в полном HDR, а VLC — тускло или с зеленью.
    var prefersNative = false
    /// С какого места продолжить.
    var resumeAt: TimeInterval?
    /// Следующая серия — плеер предложит её в конце.
    var next: NextUp?
    /// Другая раздача того же перевода — если эта застрянет.
    var rescue: Rescue?
    /// Сохранение позиции для «Продолжить просмотр».
    var onProgress: (@MainActor (TimeInterval, TimeInterval) -> Void)?

    var isEpisode: Bool { episode != nil }

    /// «Сезон 1 · Серия 3».
    var episodeLabel: String? {
        guard let episode else { return nil }
        if let season { return String(localized: "Сезон \(season) · Серия \(episode)") }
        return String(localized: "Серия \(episode)")
    }
}

/// Запасной путь для застрявшей раздачи: находит живую раздачу того же
/// перевода и отдаёт запрос, который продолжит с нужной секунды.
struct Rescue {
    let prepare: @MainActor (_ position: TimeInterval) async -> PlaybackRequest?
}

/// Следующая серия: подпись и как её приготовить.
///
/// `prepare` делает всю работу — находит серию, добавляет раздачу,
/// набирает буфер — и отдаёт готовый запрос. Плеер вызывает его заранее,
/// в последние минуты серии, и к титрам следующая уже ждёт.
struct NextUp {
    /// «Сезон 1, серия 4». Нет, когда серию ещё предстоит найти.
    let label: String?
    let prepare: @MainActor () async -> PlaybackRequest?
}
