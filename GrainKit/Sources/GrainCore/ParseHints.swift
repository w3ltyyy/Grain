import Foundation

/// Насколько можно верить полю.
public enum Confidence: String, Sendable, Codable, Hashable {
    /// Значение прямо написано в заголовке.
    case explicit
    /// Значение выведено косвенно — из источника или из битрейта.
    case inferred
}

/// Внешние подсказки для разбора.
///
/// Существуют потому, что у 41% живых заголовков разрешения в строке нет
/// вовсе. Восстановить его по названию источника нельзя: у BDRip без метки
/// медианный размер 3,2 ГБ против 22,4 ГБ у размеченного как 1080p, то есть
/// это систематически более слабые рипы, и «дорисовка» модального значения
/// подняла бы их в выдаче незаслуженно. А вот битрейт даёт ответ почти
/// однозначно — для этого нужен хронометраж, который приходит из TMDB.
public struct ParseHints: Sendable, Hashable {
    public var sizeBytes: Int64?
    /// Длительность одной серии или фильма, минуты.
    public var runtimeMinutes: Int?
    /// Сколько серий в раздаче: пак сезона делит размер на всех.
    public var episodeCount: Int?

    public init(
        sizeBytes: Int64? = nil,
        runtimeMinutes: Int? = nil,
        episodeCount: Int? = nil
    ) {
        self.sizeBytes = sizeBytes
        self.runtimeMinutes = runtimeMinutes
        self.episodeCount = episodeCount
    }

    public static let none = ParseHints()

    /// Мегабиты в секунду на одну единицу контента, если хватает данных.
    public var bitrateMbps: Double? {
        guard let sizeBytes, sizeBytes > 0,
              let runtimeMinutes, runtimeMinutes > 0 else { return nil }
        let seconds = Double(runtimeMinutes * 60 * max(1, episodeCount ?? 1))
        return Double(sizeBytes) * 8 / seconds / 1_000_000
    }
}
