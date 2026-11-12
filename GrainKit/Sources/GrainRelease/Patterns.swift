import Foundation

/// Скомпилированные один раз регулярные выражения.
enum Patterns {
    static let year = compile(#"(?<![\d])(18[5-9]\d|19\d\d|20[0-4]\d)(?![\d])"#)

    /// `S01`, `S01-S05`, `S1-3`, `S07E01`
    ///
    /// Завершающая граница слова здесь не подходит: в `S07E01` за номером
    /// сезона сразу идёт буква, и `\b` такое совпадение отбрасывает.
    static let seasonLatin = compile(#"(?i)\bs(\d{1,2})(?:\s*[-–—]\s*s?(\d{1,2}))?(?!\d)"#)
    /// `1-3 сезон`, `2 сезон`, `1-5 сезони`
    static let seasonBefore = compile(#"(?i)(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?\s*сезон"#)
    /// `Сезоны 1-5`, `Сезони 1-5`, `Сезон 2`, `Сезон: 16` — двоеточие
    /// ставит rutracker.
    static let seasonAfter = compile(#"(?i)сезон[ыиіy]*[\s:]*(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?"#)
    /// `Season 8`, `Seasons 1-3`
    static let seasonWord = compile(#"(?i)\bseasons?[\s._:]*(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?(?!\d)"#)
    /// Список сезонов rutracker: `Сезон: 1, 2, 5-7` — сам список разбирается отдельно.
    static let seasonList = compile(#"(?i)сезон[ыиі]?\s*:\s*(\d{1,2}(?:\s*[,–—-]\s*\d{1,2})+)"#)
    /// Сезон и серии через «x»: `[13x01-11]`, `[22х01-08 из 20]` (буква бывает
    /// и кириллической, а номер — с ведущим нулём: `[022х01 из 020]`).
    /// Серия — от двух цифр: «2x2» — это телеканал.
    static let seasonCross = compile(#"(?i)(?<![\d.])(\d{1,3})\s*[xх]\s*(\d{2,3})(?:\s*[-–—]\s*(\d{2,3}))?(?![\d])"#)

    /// `S01E05`, `S01E01-E10`
    static let episodeLatin = compile(#"(?i)\bs\d{1,2}\s*e(\d{1,3})(?:\s*[-–—]\s*e?(\d{1,3}))?\b"#)
    /// `Серии 1-10`, `Серія 5`
    static let episodeAfter = compile(#"(?i)сери[ияйії]*[\s:]*(\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?"#)
    /// `1-15 серии из 15` (kinozal). Только диапазон: одиночное «10 серий»
    /// обычно значит, сколько серий в сезоне, а не номер серии.
    static let episodeRangeBefore = compile(#"(?i)(?<![\d])(\d{1,3})\s*[-–—]\s*(\d{1,3})\s*сери"#)
    /// `(1-10 из 22)`, `(5 з 12)`
    static let episodeOutOf = compile(#"(?i)\((\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?\s*(?:из|iз|з|of)\s*\d{1,3}\)"#)

    /// Множитель дорожек: `3 x ПМ`, `2x AVO`
    static let multiplier = compile(#"(?i)(\d+)\s*[xх]\s*"#)

    // MARK: - Номера серий внутри раздачи

    /// `S01E01`, `s01e01`, `S01.E01`, `S01 E01`, `1x05`
    static let fileSeasonEpisode = compile(#"(?i)s(\d{1,2})[ ._-]*e(\d{1,3})|(?<![\d])(\d{1,2})x(\d{1,3})(?![\d])"#)

    /// `E05`, `Ep05`, `Серия 05`, `7 серия`, `Серія 05`, `Эпизод 5`, `[05]`
    static let fileBareEpisode = compile(
        #"(?i)(?:\bep?(\d{1,3})\b|сери[яи]\s*(\d{1,3})|(?<![\d])(\d{1,3})\s*сери[яи]|серія\s*(\d{1,3})|эпизод\s*(\d{1,3})|(?<![\d])(\d{1,3})\s*эпизод|\[(\d{1,3})\])"#
    )

    /// Номер в самом начале имени: `07. One Minute`, `07 - Одна минута`,
    /// `07_One_Minute`. После номера обязателен разделитель — иначе это
    /// `720p` или год.
    static let leadingNumber = compile(#"^(\d{1,3})(?=[ ._\-)\]])"#)

    /// `S01`, `Season 3`, `Сезон 2`, `Сезони 1-5`
    static let folderSeason = compile(#"(?i)(?:^|[^a-zа-я])s(?:eason)?[ ._-]*(\d{1,2})(?![\d])|сезон[ыи]?\s*(\d{1,2})|(?<![\d])(\d{1,2})\s*сезон"#)

    /// Самостоятельные числа в имени — для слитной нумерации `101 Pilot`.
    static let standaloneNumber = compile(#"(?<![\d])(\d{3,4})(?![\d])"#)

    /// Первая пара «сезон, серия» из имени файла.
    static func seasonEpisode(in name: String) -> (season: Int?, episode: Int)? {
        guard let groups = captures(fileSeasonEpisode, in: name).first else { return nil }
        if let season = groups[0], let episode = groups[1] { return (season, episode) }
        if groups.count > 3, let season = groups[2], let episode = groups[3] {
            return (season, episode)
        }
        return nil
    }

    /// Номер серии без сезона.
    static func bareEpisode(in name: String) -> Int? {
        captures(fileBareEpisode, in: name).first?.compactMap { $0 }.first
    }

    static func season(in text: String) -> Int? {
        captures(folderSeason, in: text).first?.compactMap { $0 }.first
    }

    static func leadingEpisode(in name: String) -> Int? {
        captures(leadingNumber, in: name).first?.compactMap { $0 }.first
    }

    static func standaloneNumbers(in text: String) -> [String] {
        let ns = text as NSString
        return standaloneNumber
            .matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
    }

    private static func compile(_ pattern: String) -> NSRegularExpression {
        // Паттерны статические и проверены тестами: падение здесь означает
        // опечатку в исходнике, а не плохие входные данные.
        try! NSRegularExpression(pattern: pattern)
    }

    /// Все группы захвата всех совпадений.
    static func captures(_ regex: NSRegularExpression, in text: String) -> [[Int?]] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { match in
                (1..<match.numberOfRanges).map { i in
                    let r = match.range(at: i)
                    return r.location == NSNotFound ? nil : Int(ns.substring(with: r))
                }
            }
    }
}
