import Foundation

/// Настройки, определяющие, какую раздачу приложение выберет само.
///
/// Разделение на «озвучка» и «всё остальное» здесь не случайно. Выбор
/// озвучки — устойчивое предпочтение, одинаковое для всех фильмов
/// («я смотрю только в дубляже»), поэтому он задаётся один раз в
/// настройках. Качество — градиент, который зависит от конкретной
/// раздачи и от того, где сейчас находится устройство.
public struct RankingPreferences: Sendable, Codable, Hashable {
    /// Порядок предпочтений озвучки, от самой желанной к запасной.
    public var voiceOrder: [VoiceGroup]
    /// Студии, которые поднимают раздачу, но не отсекают остальные.
    public var favoriteStudios: Set<String>
    /// Нужное разрешение. `nil` — «чем выше, тем лучше».
    public var preferredResolution: Resolution?
    /// Потолок размера. Главное, что не даёт 41-гигабайтному ремуксу
    /// стать «лучшим» вариантом на телефоне в сотовой сети.
    public var maxSizeBytes: Int64?
    /// Экранки прячутся по умолчанию: слишком разное качество ожиданий.
    public var allowScreeners: Bool
    /// Язык интерфейса. Украинские раздачи toloka при русском интерфейсе
    /// уходят вниз, но остаются доступными.
    public var language: Language
    /// Экран телефона: 4K на нём не видно, а качать его вдвое дольше.
    /// Не сохраняется — это свойство устройства, а не выбор зрителя.
    public var compactScreen = false
    /// HDR на этом устройстве показывается хуже обычной картинки — VLC
    /// на iPhone не переводит его в яркость экрана. Не сохраняется.
    public var avoidsHDR = false

    private enum CodingKeys: String, CodingKey {
        case voiceOrder, favoriteStudios, preferredResolution, maxSizeBytes, allowScreeners, language
    }

    public init(
        voiceOrder: [VoiceGroup] = [.dubbing, .multi, .two, .single, .author, .original, .subtitles],
        favoriteStudios: Set<String> = [],
        preferredResolution: Resolution? = nil,
        maxSizeBytes: Int64? = nil,
        allowScreeners: Bool = false,
        language: Language = .ru
    ) {
        self.voiceOrder = voiceOrder
        self.favoriteStudios = favoriteStudios
        self.preferredResolution = preferredResolution
        self.maxSizeBytes = maxSizeBytes
        self.allowScreeners = allowScreeners
        self.language = language
    }

    public static let `default` = RankingPreferences()

    /// Разумный потолок размера для устройства и сети.
    public static func sizeBudget(compactDevice: Bool, cellular: Bool) -> Int64 {
        switch (compactDevice, cellular) {
        case (true, true): 3_000_000_000
        case (true, false): 20_000_000_000
        case (false, true): 5_000_000_000
        // Больше сорока — ремуксы по 60–80 ГБ: на лету через торрент их не
        // прокачать, фильм стоял бы на буфере.
        case (false, false): 40_000_000_000
        }
    }
}
