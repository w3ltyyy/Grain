import Foundation

/// Звуковая дорожка или субтитры внутри воспроизводимого файла.
public struct PlayerTrack: Sendable, Hashable, Identifiable {
    public let id: Int32
    public let name: String

    public init(id: Int32, name: String) {
        self.id = id
        self.name = name
    }
}

/// Подбирает дорожку под перевод, выбранный в листе «Как смотреть».
///
/// В контейнере MKV дорожки подписаны как придётся: «Дубляж - [Russian]»,
/// «MVO, LostFilm - [Russian]», «Original - [English]». Зритель выбрал
/// перевод по имени — значит, и в плеере должна включиться именно эта
/// дорожка, а не первая попавшаяся.
public enum TrackMatcher {

    /// Русская дорожка — по умолчанию. Для интерфейса на другом языке
    /// приложение это выключает при запуске.
    nonisolated(unsafe) public static var prefersRussian = true

    public static func bestAudio(
        in tracks: [PlayerTrack],
        voice: String?,
        preferRussian: Bool? = nil
    ) -> PlayerTrack? {
        let usable = tracks.filter { !isDisable($0) }
        guard !usable.isEmpty else { return nil }

        if let voice {
            for needle in needles(for: voice) {
                if let match = usable.first(where: { contains(normalized($0.name), needle) }) {
                    return match
                }
            }
        }
        if preferRussian ?? prefersRussian,
           let russian = usable.first(where: { containsAny(normalized($0.name), ["russian", "рус", "rus"]) }) {
            return russian
        }
        return usable.first
    }

    /// Что искать в названии дорожки для выбранного перевода.
    /// Есть ли среди дорожек именно эта студия. Для переводов без
    /// студии — «многоголосый закадровый» — проверять нечего: дорожку
    /// такого перевода часто подписывают просто «Russian».
    public static func containsStudio(_ voice: String, in tracks: [PlayerTrack]) -> Bool? {
        let label = normalized(voice)
        let generic = ["официальный дубляж", "закадровый", "авторский", "оригинал", "неизвестн", "субтитр"]
        guard !generic.contains(where: { label.hasPrefix($0) }) else { return nil }
        let names = tracks.filter { !isDisable($0) }.map { normalized($0.name) }
        // Дорожки подписаны безлико — «Track 1» — проверить нечем.
        guard names.contains(where: { !isGenericName($0) }) else { return nil }
        return needles(for: voice).contains { needle in names.contains { contains($0, needle) } }
    }

    static func needles(for voice: String) -> [String] {
        let label = normalized(voice)
        switch label {
        case let l where l.hasPrefix("официальный дубляж"):
            return ["дубляж", "dub", "дб"]
        case let l where l.hasPrefix("закадровый многоголосый"):
            return ["многоголос", "mvo", "пм"]
        case let l where l.hasPrefix("закадровый двухголосый"):
            return ["двухголос", "dvo", "пд"]
        case let l where l.hasPrefix("закадровый одноголосый"):
            return ["одноголос", "vo", "по"]
        case let l where l.hasPrefix("авторский"):
            return ["автор", "avo", "ап"]
        case let l where l.hasPrefix("оригинал"):
            return ["original", "оригинал", "english", "eng"]
        case "гоблин":
            // Гоблина в дорожках подписывают по-разному.
            return ["гоблин", "goblin", "пучков"]
        default:
            // Студия или автор: ищем имя как есть.
            return [label]
        }
    }

    // MARK: - Субтитры

    /// Субтитры по умолчанию.
    ///
    /// При переводе они мешают, поэтому выключены. Если зритель выбрал
    /// оригинал, ему нужны русские — их и включаем.
    public static func bestSubtitle(in tracks: [PlayerTrack], voice: String?) -> PlayerTrack? {
        guard prefersRussian, let voice, normalized(voice).hasPrefix("оригинал") else { return nil }
        return tracks.first { containsAny(normalized($0.name), ["рус", "russian", "rus"]) }
    }

    /// Человеческое название внешних субтитров по имени файла или папки:
    /// `Sintel.ru.srt` -> «Русские», `RUS Sub/101 Pilot.ass` -> «Русские».
    public static func subtitleLabel(fileName: String, folder: String? = nil) -> String {
        let languages: [(codes: [String], label: String)] = [
            (["ru", "rus", "russian", "рус"], "Русские"),
            (["en", "eng", "english", "англ"], "Английские"),
            (["uk", "ukr", "ukrainian", "укр"], "Украинские"),
            (["de", "ger", "deu", "german"], "Немецкие"),
            (["fr", "fre", "fra", "french"], "Французские"),
            (["es", "spa", "spanish"], "Испанские"),
            (["it", "ita", "italian"], "Итальянские"),
            (["nl", "dut", "nld", "dutch"], "Нидерландские"),
            (["pl", "pol", "polish"], "Польские"),
            (["pt", "por", "portuguese"], "Португальские"),
        ]
        // Сначала папка — в ней язык пишут явно, потом части имени файла.
        let base = (fileName as NSString).deletingPathExtension
        let sources = [folder, base].compactMap { $0 }
        for source in sources {
            let words = normalized(source)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            for language in languages where words.contains(where: language.codes.contains) {
                let label = Bundle.main.localizedString(forKey: language.label, value: language.label, table: nil)
                return words.contains("forced") ? "\(label) (forced)" : label
            }
        }
        return folder ?? base
    }

    /// Название дорожки для меню.
    ///
    /// Безымянную дорожку VLC называет «Track 1 - [English]». Номер
    /// зрителю ничего не говорит — остаётся язык. У подписанных дорожек
    /// язык в скобках переводится: «Дубляж - [Russian]» -> «Дубляж · русская».
    public static func displayName(_ raw: String) -> String {
        let languages = [
            "russian": "русская", "english": "английская", "ukrainian": "украинская",
            "german": "немецкая", "french": "французская", "spanish": "испанская",
            "italian": "итальянская", "japanese": "японская", "korean": "корейская",
            "chinese": "китайская",
        ]
        guard let open = raw.lastIndex(of: "["), let close = raw.lastIndex(of: "]"), open < close
        else { return raw }
        let code = raw[raw.index(after: open)..<close].lowercased()
        let language = languages[code].map { Bundle.main.localizedString(forKey: $0, value: $0, table: nil) }
            ?? String(raw[raw.index(after: open)..<close])
        let title = raw[..<open]
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-– "))
        if title.isEmpty || isGenericName(title) {
            return language.prefix(1).uppercased() + language.dropFirst()
        }
        return "\(title) · \(language)"
    }

    /// Имя, которое VLC даёт внешней дорожке без метаданных: «Track 3».
    public static func isGenericName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.hasPrefix("track ") || lowered.hasPrefix("дорожка ")
    }

    /// Короткие коды ищутся только целым словом: иначе `vo` найдётся
    /// внутри `MVO`, а `по` — внутри любого русского слова.
    static func contains(_ text: String, _ needle: String) -> Bool {
        guard needle.count <= 3 else {
            // Студию пишут то кириллицей, то латиницей, то через точки:
            // «Кубик в Кубе», «Kubik.v.Kube», «Kubik_v_Kube».
            return text.contains(needle) || skeleton(text).contains(skeleton(needle))
        }
        var searchStart = text.startIndex
        while let range = text.range(of: needle, range: searchStart..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            if !(before?.isLetter ?? false), !(after?.isLetter ?? false) { return true }
            searchStart = range.upperBound
        }
        return false
    }

    /// Имя без регистра, алфавита и разделителей: кириллица переводится
    /// в латиницу, остаются только буквы и цифры.
    static func skeleton(_ text: String) -> String {
        let map: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh",
            "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
            "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts",
            "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
        ]
        var result = ""
        for character in text.lowercased() {
            if let latin = map[character] {
                result += latin
            } else if character.isLetter || character.isNumber {
                result.append(character)
            }
        }
        // Разные системы транслитерации: «kh» и «h», «j» и «y».
        return result.replacingOccurrences(of: "kh", with: "h").replacingOccurrences(of: "j", with: "y")
    }

    private static func isDisable(_ track: PlayerTrack) -> Bool {
        track.id < 0 || ["disable", "отключить", "выкл"].contains { normalized(track.name).hasPrefix($0) }
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: " (укр.)", with: "")
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }
}
