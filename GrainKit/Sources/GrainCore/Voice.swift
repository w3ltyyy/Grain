import Foundation

public enum Language: String, Sendable, Codable, CaseIterable {
    case ru, uk, en, other

    public var label: String {
        switch self {
        case .ru: "Русский"
        case .uk: "Украинский"
        case .en: "Английский"
        case .other: "Другой"
        }
    }
}

/// Тип звуковой дорожки.
///
/// Трекеры кодируют это тремя несовместимыми системами — кириллическими кодами
/// (kinozal: ДБ, ПМ, АП), латинскими односимвольными (rutor: D, P, A) и
/// английскими аббревиатурами (rutracker: Dub, MVO, AVO). Здесь они сведены
/// в один словарь.
public enum VoiceKind: String, Sendable, Codable, CaseIterable, Comparable {
    /// Дубляж: оригинальная речь полностью заменена. ДБ / D / Dub
    case dubbing
    /// Профессиональный многоголосый закадровый. ПМ / P / MVO
    case multiVoice
    /// Профессиональный двухголосый. ПД / P2 / DVO
    case twoVoice
    /// Профессиональный одноголосый. ПО
    case singleVoice
    /// Любительский многоголосый. ЛМ / L
    case amateurMulti
    /// Любительский двухголосый. ЛД / L2
    case amateurTwo
    /// Любительский одноголосый. ЛО / L1
    case amateurSingle
    /// Авторский перевод — узнаваемый голос эпохи VHS. АП / A / AVO
    case author
    /// Оригинальная дорожка без перевода.
    case original
    /// Только субтитры. СТ / Sub
    case subtitles

    /// Порядок по умолчанию: чем меньше, тем выше в списке предпочтений.
    /// Пользователь может переопределить его в настройках.
    public var defaultPriority: Int {
        switch self {
        case .dubbing: 0
        case .multiVoice: 1
        case .twoVoice: 2
        case .amateurMulti: 3
        case .singleVoice: 4
        case .author: 5
        case .amateurTwo: 6
        case .amateurSingle: 7
        case .original: 8
        case .subtitles: 9
        }
    }

    public static func < (a: VoiceKind, b: VoiceKind) -> Bool {
        a.defaultPriority < b.defaultPriority
    }

    public var label: String {
        switch self {
        case .dubbing: "Дубляж"
        case .multiVoice: "Многоголосый"
        case .twoVoice: "Двухголосый"
        case .singleVoice: "Одноголосый"
        case .amateurMulti: "Любительский многоголосый"
        case .amateurTwo: "Любительский двухголосый"
        case .amateurSingle: "Любительский одноголосый"
        case .author: "Авторский"
        case .original: "Оригинал"
        case .subtitles: "Субтитры"
        }
    }

    /// Укрупнённая группа для двухуровневого выбора на экране источника.
    /// Любительские варианты сворачиваются к профессиональным: для выбора
    /// «как смотреть» разница между ПМ и ЛМ вторична.
    public var group: VoiceGroup {
        switch self {
        case .dubbing: .dubbing
        case .multiVoice, .amateurMulti: .multi
        case .twoVoice, .amateurTwo: .two
        case .singleVoice, .amateurSingle: .single
        case .author: .author
        case .original: .original
        case .subtitles: .subtitles
        }
    }
}

/// Группа для верхнего уровня экрана выбора источника.
public enum VoiceGroup: String, Sendable, Codable, CaseIterable, Comparable {
    case dubbing, multi, two, single, author, original, subtitles
    /// В заголовке про перевод не сказано ничего.
    ///
    /// Нужна как полноценная группа, а не как пустота: у 15% живых
    /// раздач озвучка в строке не указана вовсе — там стоит имя
    /// рип-группы вроде «от HQ-ViDEO», — и без этой категории они не
    /// попадали бы ни в одну строку верхнего уровня, то есть исчезали
    /// бы с экрана совсем.
    case unknown

    public var order: Int {
        switch self {
        case .dubbing: 0
        case .multi: 1
        case .two: 2
        case .single: 3
        case .author: 4
        case .original: 5
        case .subtitles: 6
        case .unknown: 7
        }
    }

    public static func < (a: VoiceGroup, b: VoiceGroup) -> Bool { a.order < b.order }

    public var label: String {
        switch self {
        case .dubbing: "Дубляж"
        case .multi: "Многоголосый"
        case .two: "Двухголосый"
        case .single: "Одноголосый"
        case .author: "Авторский"
        case .original: "Оригинал"
        case .subtitles: "Субтитры"
        case .unknown: "Озвучка не указана"
        }
    }
}

/// Одна звуковая дорожка раздачи.
public struct VoiceTrack: Sendable, Codable, Hashable {
    public var kind: VoiceKind
    /// Студия озвучания: LostFilm, Кубик в Кубе, Red Head Sound.
    public var studio: String?
    /// Автор перевода для `.author`: Гаврилов, Живов, Сербин.
    public var author: String?
    public var language: Language

    public init(
        kind: VoiceKind,
        studio: String? = nil,
        author: String? = nil,
        language: Language = .ru
    ) {
        self.kind = kind
        self.studio = studio
        self.author = author
        self.language = language
    }

    /// Как дорожка называется в интерфейсе: «Многоголосый · LostFilm».
    public var label: String {
        if let studio { return "\(kind.label) · \(studio)" }
        if let author { return "\(kind.label) · \(author)" }
        if language == .uk { return "\(kind.label) (укр.)" }
        return kind.label
    }
}

/// Группа озвучки вместе с языком — то, что пользователь на самом деле
/// выбирает на верхнем уровне экрана источника.
///
/// Язык входит в ключ, потому что без него украинский дубляж с toloka
/// попадает в ту же строку «Дубляж», что и русский, и автовыбор молча
/// подставляет не тот язык. Прятать такие раздачи при этом нельзя:
/// когда русской озвучки нет вовсе, показать надо то, что есть.
public struct VoiceKey: Sendable, Codable, Hashable, Comparable {
    public let group: VoiceGroup
    public let language: Language

    public init(group: VoiceGroup, language: Language) {
        self.group = group
        self.language = language
    }

    public init(_ kind: VoiceKind, language: Language) {
        // У оригинальной дорожки и субтитров язык несёт другой смысл,
        // и дробить их по нему на верхнем уровне только мешает.
        self.group = kind.group
        self.language = (kind == .original) ? .en : language
    }

    public var label: String {
        switch (group, language) {
        case (.original, _), (.unknown, _): group.label
        case (_, .ru): group.label
        case (_, .uk): "\(group.label) (укр.)"
        case (_, .en): "\(group.label) (англ.)"
        case (_, .other): group.label
        }
    }

    /// Совпадает ли с тем, что пользователь просил: язык обязан
    /// совпасть, если только это не оригинал.
    public func matches(group wanted: VoiceGroup, language preferred: Language) -> Bool {
        guard group == wanted else { return false }
        return group == .original || group == .subtitles || group == .unknown
            || language == preferred
    }

    public static func < (a: VoiceKey, b: VoiceKey) -> Bool {
        a.group == b.group
            ? a.language.rawValue < b.language.rawValue
            : a.group < b.group
    }
}
