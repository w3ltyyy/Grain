import Foundation

/// Запрос, набранный не в той раскладке: «штеукыеуддфк» — это
/// «interstellar», «lehfr» — «дурак». Поиск пробует такой вариант, если по
/// исходному ничего не нашлось.
public enum KeyboardLayout {
    private static let latin = Array("qwertyuiop[]asdfghjkl;'zxcvbnm,.`QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>~")
    private static let cyrillic = Array("йцукенгшщзхъфывапролджэячсмитьбюёЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮЁ")

    private static let toCyrillic = Dictionary(uniqueKeysWithValues: zip(latin, cyrillic))
    private static let toLatin = Dictionary(uniqueKeysWithValues: zip(cyrillic, latin))

    /// Тот же набор клавиш в другой раскладке. `nil` — если запрос не похож
    /// на набранный не той раскладкой: смешаны алфавиты или букв нет.
    public static func swapped(_ text: String) -> String? {
        let letters = text.filter(\.isLetter)
        guard !letters.isEmpty else { return nil }
        let isCyrillic = letters.allSatisfy { toLatin[$0] != nil }
        let isLatin = letters.allSatisfy { $0.isASCII }
        guard isCyrillic != isLatin else { return nil }
        let table = isCyrillic ? toLatin : toCyrillic
        let result = String(text.map { table[$0] ?? $0 })
        return result == text ? nil : result
    }
}
