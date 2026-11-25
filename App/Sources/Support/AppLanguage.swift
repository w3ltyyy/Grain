import Foundation

/// Язык интерфейса.
enum AppLanguage {
    /// Код языка, на котором сейчас показан интерфейс: «ru», «en».
    static let code: String = Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "ru"

    static var isRussian: Bool { code == "ru" }

    /// Для дат и чисел в текстах: язык интерфейса, а не региона.
    static var locale: Locale { Locale(identifier: isRussian ? "ru_RU" : "en_GB") }
}

extension AppLanguage {
    private static let migrationKey = "languageMigrated"

    /// До появления английского интерфейс был только русским. Кто уже
    /// пользовался Grain, остаётся на русском, на каком бы языке ни была
    /// система; сменить его можно в настройках.
    ///
    /// - Returns: нужен перезапуск, чтобы язык применился.
    static func keepRussianForExistingUsers() -> Bool {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migrationKey) else { return false }
        defaults.set(true, forKey: migrationKey)
        let isExisting = defaults.bool(forKey: "onboarded") || defaults.data(forKey: "profiles") != nil
            || FileManager.default.fileExists(atPath: AppFolder.root.appendingPathComponent("History.json").path)
        guard isExisting, !isRussian, LanguageChoice.current == .system else { return false }
        LanguageChoice.ru.apply()
        defaults.synchronize()
        return true
    }
}
