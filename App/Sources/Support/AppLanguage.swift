import Foundation

/// Язык интерфейса.
enum AppLanguage {
    /// Код языка, на котором сейчас показан интерфейс: «ru», «en».
    static let code: String = Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "ru"

    static var isRussian: Bool { code == "ru" }

    /// Для дат и чисел в текстах: язык интерфейса, а не региона.
    static var locale: Locale { Locale(identifier: isRussian ? "ru_RU" : "en_GB") }
}
