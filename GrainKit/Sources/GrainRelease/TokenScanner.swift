import Foundation

/// Поиск токенов в заголовке с учётом границ слова.
///
/// Наивный `contains` здесь не работает: «AVC» найдётся внутри «BDRip-AVC»
/// (это верно), но «TS» найдётся внутри «Trainspotting» (это уже мусор,
/// а `TS` — метка экранки, из-за которой раздача уедет вниз выдачи).
/// Поэтому совпадение засчитывается, только если по обе стороны нет
/// буквы или цифры.
///
/// Строка хранится как массив скаляров, а не `Character`. Разница
/// принципиальна для скорости: `Character` — это графемный кластер, и его
/// разбор в отладочной сборке обходится настолько дорого, что полный
/// проход по корпусу из 2679 заголовков занимал минуты вместо секунд.
struct TokenScanner {
    let normalized: String
    private let scalars: [Unicode.Scalar]

    init(_ title: String) {
        // Регистр не значим, «ё» и «е» на трекерах пишут вперемешку.
        var s = title.lowercased().replacingOccurrences(of: "ё", with: "е")
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ")
        normalized = s
        scalars = Array(s.unicodeScalars)
    }

    /// Есть ли токен в строке как отдельное слово.
    func has(_ token: String) -> Bool { firstIndex(of: token) != nil }

    func hasAny(_ tokens: [String]) -> Bool { tokens.contains { has($0) } }

    /// Индекс начала первого вхождения токена на границах слова.
    func firstIndex(of token: String) -> Int? {
        let needle = Array(token.lowercased().unicodeScalars)
        guard !needle.isEmpty, scalars.count >= needle.count else { return nil }

        for start in 0...(scalars.count - needle.count) {
            guard scalars[start] == needle[0] else { continue }
            var matched = true
            var k = 1
            while k < needle.count {
                if scalars[start + k] != needle[k] { matched = false; break }
                k += 1
            }
            guard matched else { continue }
            if isBoundary(at: start - 1), isBoundary(at: start + needle.count) {
                return start
            }
        }
        return nil
    }

    /// Первый из списка, который нашёлся. Список должен идти от более
    /// специфичного к более общему: «hdr10+» раньше «hdr10» раньше «hdr».
    func firstMatch<T>(_ pairs: [(String, T)]) -> T? {
        for (token, value) in pairs where has(token) { return value }
        return nil
    }

    /// Все совпавшие пары — чтобы не сканировать строку повторно.
    func allMatches<T>(_ pairs: [(String, T)]) -> [(String, T)] {
        pairs.filter { has($0.0) }
    }

    private func isBoundary(at index: Int) -> Bool {
        guard index >= 0, index < scalars.count else { return true }
        return !Self.isWordScalar(scalars[index])
    }

    /// Явные диапазоны вместо `isLetter`: свойства Unicode в отладочной
    /// сборке считаются через таблицы и заметно тормозят горячий цикл.
    private static func isWordScalar(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true   // цифры и латиница
        case 0x0400...0x04FF, 0x0500...0x052F: true        // кириллица
        case 0x00C0...0x024F: true                         // латиница с диакритикой
        default: false
        }
    }

    /// Множитель перед кодом дорожки: «3 x ПМ», «2x AVO», «5 х MVO».
    /// Латинская «x» и кириллическая «х» тут неразличимы на глаз и
    /// встречаются обе.
    func multiplier(before token: String) -> Int {
        guard let idx = firstIndex(of: token) else { return 1 }
        var i = idx - 1
        while i >= 0, scalars[i] == " " { i -= 1 }
        guard i >= 0, scalars[i] == "x" || scalars[i] == "х" else { return 1 }
        i -= 1
        while i >= 0, scalars[i] == " " { i -= 1 }
        var digits = ""
        while i >= 0, scalars[i].value >= 0x30, scalars[i].value <= 0x39 {
            digits.unicodeScalars.insert(scalars[i], at: digits.unicodeScalars.startIndex)
            i -= 1
        }
        return Int(digits) ?? 1
    }
}
