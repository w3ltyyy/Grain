import Foundation

/// Всё, что удалось вытащить из строки заголовка раздачи.
///
/// Существует потому, что структурированным полям индексатора доверять нельзя:
/// в живой выдаче JacRed поле `quality` равно 480 у 42% раздач — включая
/// BDRip с 385 сидами, — а список озвучек пуст у 28%.
public struct ParsedRelease: Sendable, Codable, Hashable {
    public var resolution: Resolution?
    /// Написано ли разрешение в заголовке или восстановлено косвенно.
    /// Ранжирование обязано учитывать это: у выведенного значения
    /// заведомо выше разброс.
    public var resolutionConfidence: Confidence?
    public var source: Source?
    public var videoCodec: VideoCodec?
    public var dynamicRange: DynamicRange?

    public var voices: [VoiceTrack]
    public var hasSubtitles: Bool
    public var subtitleLanguages: Set<Language>

    /// Сезоны, которые есть в раздаче. Пусто для фильмов.
    public var seasons: [Int]
    /// Серии внутри сезона, если раздача — не весь сезон целиком.
    public var episodes: ClosedRange<Int>?

    public var year: Int?
    /// Несколько лет означает сборник: `(2005, 2008, 2012) [Трилогия]`.
    public var years: [Int]

    public var flags: Set<Flag>
    /// Основной язык раздачи. Для toloka и mazepa это обычно `.uk`.
    public var language: Language

    public enum Flag: String, Sendable, Codable, CaseIterable {
        case imax
        case extendedCut
        case directorsCut
        case theatricalCut
        case threeD
        case collection
        case licensed
        case tenBit
        case openMatte
        case remastered
    }

    public init(
        resolution: Resolution? = nil,
        resolutionConfidence: Confidence? = nil,
        source: Source? = nil,
        videoCodec: VideoCodec? = nil,
        dynamicRange: DynamicRange? = nil,
        voices: [VoiceTrack] = [],
        hasSubtitles: Bool = false,
        subtitleLanguages: Set<Language> = [],
        seasons: [Int] = [],
        episodes: ClosedRange<Int>? = nil,
        year: Int? = nil,
        years: [Int] = [],
        flags: Set<Flag> = [],
        language: Language = .ru
    ) {
        self.resolution = resolution
        self.resolutionConfidence = resolutionConfidence
        self.source = source
        self.videoCodec = videoCodec
        self.dynamicRange = dynamicRange
        self.voices = voices
        self.hasSubtitles = hasSubtitles
        self.subtitleLanguages = subtitleLanguages
        self.seasons = seasons
        self.episodes = episodes
        self.year = year
        self.years = years
        self.flags = flags
        self.language = language
    }

    public var isScreener: Bool { source?.isScreener ?? false }
    public var isSeries: Bool { !seasons.isEmpty || episodes != nil }

    /// Уникальные группы озвучки без учёта языка.
    public var voiceGroups: Set<VoiceGroup> { Set(voices.map(\.kind.group)) }

    /// Группы озвучки вместе с языком — верхний уровень экрана источника.
    ///
    /// Если разобрать перевод не удалось, раздача попадает в группу
    /// `.unknown`, а не в пустоту: иначе она исчезла бы с экрана выбора,
    /// хотя вполне может оказаться лучшей по качеству.
    public var voiceKeys: Set<VoiceKey> {
        guard !voices.isEmpty else { return [VoiceKey(group: .unknown, language: .ru)] }
        return Set(voices.map { VoiceKey($0.kind, language: $0.language) })
    }

    /// Содержит ли раздача дорожку этой группы.
    ///
    /// Именно это делает выбор безопасным: группировка по озвучке — фильтр,
    /// а не разбиение, поэтому одна раздача попадает в несколько групп, и
    /// смена качества внутри группы не может потерять выбранный перевод.
    public func contains(group: VoiceGroup) -> Bool {
        voices.contains { $0.kind.group == group }
    }

    /// Содержит ли раздача дорожку ровно этой группы и языка.
    public func contains(_ key: VoiceKey) -> Bool {
        voiceKeys.contains(key)
    }

    /// Короткая строка для карточки: «1080p · BDRip · HEVC».
    /// Выведенное разрешение помечается «≈», чтобы не выдавать догадку
    /// за факт: пользователь должен видеть разницу.
    public var shortLabel: String {
        let res = resolution.map {
            resolutionConfidence == .inferred ? "≈\($0.label)" : $0.label
        }
        return [res, source?.label, videoCodec?.label]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
