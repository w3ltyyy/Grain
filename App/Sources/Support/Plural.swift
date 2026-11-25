import Foundation

/// Склонение числительных: по-русски — три формы, по-английски — две.
///
/// Английская пара ищется по первой русской форме, чтобы вызов оставался
/// коротким и читался на месте.
enum Plural {
    static func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        guard AppLanguage.isRussian else {
            guard let pair = english[one] else { return many }
            return n == 1 ? pair.0 : pair.1
        }
        let tens = n % 100, units = n % 10
        if (11...14).contains(tens) { return many }
        switch units {
        case 1: return one
        case 2...4: return few
        default: return many
        }
    }

    static func peers(_ n: Int) -> String { "\(n) " + form(n, "пир", "пира", "пиров") }
    static func seeders(_ n: Int) -> String { "\(n) " + form(n, "сид", "сида", "сидов") }
    static func devices(_ n: Int) -> String { "\(n) " + form(n, "устройство", "устройства", "устройств") }

    private static let english: [String: (String, String)] = [
        "пир": ("peer", "peers"),
        "сид": ("seed", "seeds"),
        "устройство": ("device", "devices"),
        "досмотрен": ("finished", "finished"),
        "сериала": ("show", "shows"),
        "час": ("hour", "hours"),
        "минута": ("minute", "minutes"),
        "фильм": ("movie", "movies"),
        "серия": ("episode", "episodes"),
        "серию": ("episode", "episodes"),
        "сериал": ("show", "shows"),
        "сезон": ("season", "seasons"),
        "тайтл": ("title", "titles"),
        "работа": ("title", "titles"),
        "год": ("year", "years"),
    ]
}
