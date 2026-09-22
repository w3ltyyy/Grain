import Foundation

/// Трекер-источник раздачи.
///
/// Важен не сам по себе, а тем, что задаёт диалект заголовка: разные трекеры
/// кодируют озвучку по-разному, и без знания источника строку не разобрать.
public struct Tracker: Sendable, Codable, Hashable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue.lowercased() }
    public init(_ raw: String) { self.init(rawValue: raw) }

    public static let rutracker = Tracker("rutracker")
    public static let rutor = Tracker("rutor")
    public static let kinozal = Tracker("kinozal")
    public static let nnmclub = Tracker("nnmclub")
    public static let bitru = Tracker("bitru")
    public static let megapeer = Tracker("megapeer")
    public static let toloka = Tracker("toloka")
    public static let mazepa = Tracker("mazepa")
    public static let lostfilm = Tracker("lostfilm")
    public static let baibako = Tracker("baibako")
    public static let torrentby = Tracker("torrentby")
    public static let selezen = Tracker("selezen")

    /// Как этот трекер записывает озвучку.
    public var dialect: TitleDialect {
        switch self {
        case .kinozal: .cyrillicCodes
        case .rutracker: .englishAbbreviations
        case .nnmclub: .trailingStudios
        case .toloka, .mazepa: .ukrainian
        case .lostfilm, .baibako: .studioOnly
        default: .latinCodes
        }
    }

    /// Насколько можно доверять оформлению раздач. Влияет на ранжирование
    /// слабо — это тонкая подстройка, а не фильтр.
    public var trust: Double {
        switch self {
        case .rutracker: 1.0
        case .nnmclub, .rutor: 0.9
        case .kinozal, .lostfilm, .baibako: 0.85
        case .bitru, .megapeer, .torrentby: 0.7
        case .toloka, .mazepa: 0.65
        default: 0.6
        }
    }

    public var label: String {
        switch self {
        case .rutracker: "RuTracker"
        case .rutor: "Rutor"
        case .kinozal: "Кинозал"
        case .nnmclub: "NNM-Club"
        case .bitru: "BitRu"
        case .megapeer: "MegaPeer"
        case .toloka: "Toloka"
        case .mazepa: "Mazepa"
        case .lostfilm: "LostFilm"
        case .baibako: "BaibaKo"
        case .torrentby: "Torrent.by"
        case .selezen: "Selezen"
        default: rawValue
        }
    }
}

/// Диалект заголовка — определяет, каким экстрактором доставать озвучку.
public enum TitleDialect: Sendable, Hashable {
    /// `Название / Title / 2008 / ДБ, ПМ, СТ / BDRip (720p)`
    case cyrillicCodes
    /// `Название / Title (2008) BDRip 1080p | D, P | LostFilm`
    case latinCodes
    /// `Название / Title (реж.) [2008, жанры, BDRip] Dub + MVO + Original`
    case englishAbbreviations
    /// `Название / Title (2008) BDRemux [H.264/1080p] Невафильм, Пучков`
    ///
    /// Кодов нет вовсе: за последней скобкой идут русские имена студий
    /// и переводчиков, и формат дорожки выводится только из них.
    case trailingStudios
    /// `Назва / Title (2008) BDRemux 1080p Ukr/Eng | Sub Ukr/Eng`
    case ukrainian
    /// Трекер одной студии — озвучка известна из самого источника.
    case studioOnly
}
