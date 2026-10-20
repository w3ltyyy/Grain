import Foundation
import GrainCore

/// Достаёт список звуковых дорожек из заголовка.
///
/// Отдельный тип, потому что это единственная часть разбора, где трекеры
/// несовместимы между собой: один и тот же дубляж записывается как «ДБ»,
/// «D» и «Dub», а односимвольные коды нельзя искать по всей строке — их
/// приходится ограничивать тем участком заголовка, где трекер их ставит.
struct VoiceExtractor {

    /// Студии, найденные в заголовке: имя и обычный для неё формат.
    typealias Studios = [(String, VoiceKind)]

    func callAsFunction(title: String, tracker: Tracker) -> [VoiceTrack] {
        // Студии ищутся по заголовку один раз, а дальше проверяется только
        // этот короткий список. Раньше на каждый фрагмент строки строился
        // отдельный сканер, и полный проход по словарю повторялся
        // десятки раз за заголовок.
        let present = TokenScanner(title).allMatches(Dictionaries.studios)
        let found: [VoiceTrack] = switch tracker.dialect {
        case .cyrillicCodes: fromCyrillicSegment(title, present)
        case .latinCodes: fromPipeSegments(title, present)
        case .englishAbbreviations: fromBracketTail(title, present)
        case .trailingStudios: fromTrailingStudios(title, present)
        case .ukrainian: fromUkrainian(title)
        case .studioOnly: [VoiceTrack(kind: .multiVoice, studio: tracker.label)]
        }
        // Студии в заголовке дописываются поверх кодов: код говорит формат,
        // имя студии — кто именно озвучивал.
        let merged = attachStudios(to: found, present: present)
        return merged.isEmpty ? fallback(title, present) : dedupe(merged)
    }

    // MARK: kinozal

    /// `Название / Title / 2008 / ДБ, ПМ, АП (Гаврилов), СТ / BDRip (720p)`
    ///
    /// Сегмент озвучки находится сразу за сегментом года. Позиционный поиск
    /// вместо сканирования всей строки обязателен: код «ПО» — это ещё и
    /// русский предлог, который встречается в названиях фильмов.
    private func fromCyrillicSegment(_ title: String, _ present: Studios) -> [VoiceTrack] {
        let parts = title.components(separatedBy: " / ").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let yearIndex = parts.firstIndex(where: { isYearSegment($0) }),
              yearIndex + 1 < parts.count else { return [] }

        return parts[(yearIndex + 1)...]
            .prefix(2)                       // озвучка, изредка + перенос
            .flatMap { segment -> [VoiceTrack] in
                splitCodes(segment).compactMap { chunk in
                    let (code, paren) = splitParenthetical(chunk)
                    guard let kind = Dictionaries.cyrillicVoiceCodes[code] else { return nil }
                    return VoiceTrack(
                        kind: kind,
                        studio: paren.flatMap { knownStudio($0, present) },
                        author: paren.flatMap(knownAuthor)
                    )
                }
            }
    }

    // MARK: rutor, bitru, megapeer, nnmclub

    /// `Название / Title (2008) BDRip 1080p | D, P | LostFilm`
    ///
    /// bitru вместо второго разделителя ставит `@`: `BDRip @ AlexFilm`,
    /// причём у 18% его раздач вертикальной черты нет вовсе.
    private func fromPipeSegments(_ title: String, _ present: Studios) -> [VoiceTrack] {
        title.components(separatedBy: CharacterSet(charactersIn: "|@")).dropFirst()
            .flatMap { segment -> [VoiceTrack] in
                splitCodes(segment).compactMap { chunk in
                    let (code, paren) = splitParenthetical(chunk)
                    if let kind = Dictionaries.latinVoiceCodes[code] {
                        return VoiceTrack(
                            kind: kind,
                            studio: paren.flatMap { knownStudio($0, present) },
                            author: paren.flatMap(knownAuthor)
                        )
                    }
                    if let (name, kind) = studioNamed(code, present) {
                        return VoiceTrack(kind: kind, studio: name)
                    }
                    return nil
                }
            }
    }

    // MARK: rutracker

    /// `... [2008, США, боевик, BDRip] Dub + MVO + Original (Eng) + Sub Rus`
    private func fromBracketTail(_ title: String, _ present: Studios) -> [VoiceTrack] {
        guard let close = title.lastIndex(of: "]") else { return [] }
        var tail = String(title[title.index(after: close)...])
        // Озвучка бывает и последней группой в скобках:
        // «[1994, США, криминал, HDTVRip] [мног. закадровый, Goblin, англ]».
        // Группу с годом и страной не трогаем — там жанры, не дорожки.
        if tail.trimmingCharacters(in: .whitespaces).isEmpty,
           let open = title[..<close].lastIndex(of: "[") {
            let group = String(title[title.index(after: open)..<close])
            if group.range(of: #"^\s*(19|20)\d\d"#, options: .regularExpression) == nil { tail = group }
        }

        return splitCodes(tail).compactMap { chunk in
            if let kind = TokenScanner(chunk).firstMatch(Dictionaries.voicePhrases) {
                return VoiceTrack(kind: kind)
            }
            if let author = knownAuthor(chunk) {
                return VoiceTrack(kind: .author, author: author)
            }
            if chunk == "англ" || chunk == "eng" {
                return VoiceTrack(kind: .original, language: .en)
            }
            let (raw, paren) = splitParenthetical(chunk)
            // «sub rus», «original eng», «2x avo» — берём значимое слово.
            let words = raw.split(separator: " ").map(String.init)
            guard let code = words.first(where: { Dictionaries.englishVoiceCodes[$0] != nil }),
                  let kind = Dictionaries.englishVoiceCodes[code] else { return nil }
            let language = languageHint(in: raw) ?? languageHint(in: paren ?? "") ?? .ru
            return VoiceTrack(
                kind: kind,
                studio: paren.flatMap { knownStudio($0, present) },
                author: paren.flatMap(knownAuthor),
                language: kind == .original ? .en : language
            )
        }
    }

    // MARK: nnmclub

    /// `Название / Title (2008) BDRemux [H.264/1080p] Невафильм, Пучков`
    ///
    /// Формат дорожки приходится выводить из имени студии: кодов трекер
    /// не ставит. Скобки в хвосте вырезаются — там нумерация серий
    /// (`(сезон 1, серии 1-10 из 10) Кравец`), а не озвучка.
    private func fromTrailingStudios(_ title: String, _ present: Studios) -> [VoiceTrack] {
        guard let close = title.lastIndex(of: "]") else { return [] }
        let tail = stripParentheses(String(title[title.index(after: close)...]))
        guard !tail.isEmpty else { return [] }

        return splitCodes(tail).compactMap { chunk in
            if let (name, kind) = studioNamed(chunk, present) {
                return VoiceTrack(kind: kind, studio: name)
            }
            if let author = knownAuthor(chunk) {
                return VoiceTrack(kind: .author, author: author)
            }
            return nil
        }
    }

    private func stripParentheses(_ s: String) -> String {
        var result = ""
        var depth = 0
        for ch in s {
            switch ch {
            case "(", "[": depth += 1
            case ")", "]": depth = max(0, depth - 1)
            default: if depth == 0 { result.append(ch) }
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: toloka, mazepa

    /// `Назва / Title (2008) BDRemux 2160p Ukr/Eng | Sub Ukr/Eng`
    private func fromUkrainian(_ title: String) -> [VoiceTrack] {
        let scanner = TokenScanner(title)
        var tracks: [VoiceTrack] = []
        // «Sub Ukr/Eng» идёт после разделителя, звуковые дорожки — до него.
        let audioPart = title.components(separatedBy: "|").first ?? title
        let audio = TokenScanner(audioPart)

        if audio.has("ukr") { tracks.append(VoiceTrack(kind: .dubbing, language: .uk)) }
        if audio.has("rus") { tracks.append(VoiceTrack(kind: .multiVoice, language: .ru)) }
        if audio.has("eng") { tracks.append(VoiceTrack(kind: .original, language: .en)) }
        if scanner.has("sub") { tracks.append(VoiceTrack(kind: .subtitles, language: .uk)) }
        return tracks
    }

    // MARK: общее

    /// Последняя попытка: английские аббревиатуры достаточно однозначны,
    /// чтобы искать их по всей строке, если диалект ничего не дал.
    private func fallback(_ title: String, _ present: Studios) -> [VoiceTrack] {
        let scanner = TokenScanner(title)
        var tracks: [VoiceTrack] = []
        for (token, kind) in [("dub", VoiceKind.dubbing), ("mvo", .multiVoice),
                              ("dvo", .twoVoice), ("avo", .author)] where scanner.has(token) {
            tracks.append(VoiceTrack(kind: kind))
        }
        // Формат словами — «| Дубляж», «двухголосый закадровый».
        if let kind = scanner.firstMatch(Dictionaries.voicePhrases), !tracks.contains(where: { $0.kind == kind }) {
            tracks.append(VoiceTrack(kind: kind))
        }
        for (name, kind) in present {
            tracks.append(VoiceTrack(kind: kind, studio: displayStudio(name)))
        }
        // Автор-одноголосник, названный сам по себе: «| IMAX | Гаврилов».
        // Только в хвосте с описанием раздачи: в самом названии бывают
        // режиссёр и актёры — «(реж. Яковлев)» — это не перевод.
        if let author = knownAuthor(Self.releaseTail(title)), !tracks.contains(where: { $0.kind == .author }) {
            tracks.append(VoiceTrack(kind: .author, author: author))
        }
        // Ничего не нашлось, но звук лицензионный или из iTunes — это
        // кинотеатральный дубляж: другого официального русского звука у
        // фильмов почти не бывает.
        if tracks.isEmpty, scanner.hasAny(["лицензия", "itunes"]) {
            tracks.append(VoiceTrack(kind: .dubbing))
        }
        // «Ukr», «2xUkr», «3хУкр», «украинский» — множитель приклеен к
        // слову, поэтому граница нужна только справа: иначе «Укрощение
        // строптивого» и «Укрытие» получали украинскую дорожку.
        if scanner.normalized.range(of: #"(^|[^a-zа-я])(\d+\s*[xх]\s*)?(ukr|укр)(аин[а-я]*)?(?![a-zа-я])"#, options: .regularExpression) != nil,
           !tracks.contains(where: { $0.language == .uk }) {
            tracks.append(VoiceTrack(kind: .multiVoice, language: .uk))
        }
        return dedupe(tracks)
    }

    /// Имя студии, найденное где угодно в заголовке, приписывается дорожке
    /// подходящего формата — код и студия часто стоят в разных сегментах.
    private func attachStudios(to tracks: [VoiceTrack], present: Studios) -> [VoiceTrack] {
        guard !tracks.isEmpty, !present.isEmpty else { return tracks }

        var result = tracks
        for (name, kind) in present {
            // Дорожка с автором — уже чья-то: «Goblin, Гаврилов» — два
            // разных перевода, а не Гаврилов студии «Гоблин».
            if let i = result.firstIndex(where: { $0.kind == kind && $0.studio == nil && $0.author == nil }) {
                result[i].studio = displayStudio(name)
            } else if !result.contains(where: { $0.studio == displayStudio(name) }) {
                result.append(VoiceTrack(kind: kind, studio: displayStudio(name)))
            }
        }
        return result
    }

    private func dedupe(_ tracks: [VoiceTrack]) -> [VoiceTrack] {
        var seen = Set<VoiceTrack>()
        return tracks.filter { seen.insert($0).inserted }
            .sorted { $0.kind < $1.kind }
    }

    private func splitCodes(_ segment: some StringProtocol) -> [String] {
        splitTopLevel(segment)
            .map {
                $0.lowercased()
                    .replacingOccurrences(of: "ё", with: "е")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .map(stripMultiplier)
    }

    /// Разделяет перечисление дорожек, не трогая запятые внутри скобок.
    ///
    /// «АП (Сербин, Гаврилов), СТ» — это две дорожки, а не три: запятая
    /// между фамилиями перечисляет авторов одной и той же дорожки.
    private func splitTopLevel(_ segment: some StringProtocol) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for ch in segment {
            switch ch {
            case "(", "[":
                depth += 1
                current.append(ch)
            case ")", "]":
                depth = max(0, depth - 1)
                current.append(ch)
            case ",", "+", "/":
                if depth == 0 {
                    parts.append(current)
                    current = ""
                } else {
                    current.append(ch)
                }
            default:
                current.append(ch)
            }
        }
        parts.append(current)
        return parts
    }

    /// «3 x пм» -> «пм». Количество дорожек одного типа на выбор не влияет.
    private func stripMultiplier(_ s: String) -> String {
        guard let r = s.range(of: #"^\d+\s*[xх]\s*"#, options: .regularExpression) else { return s }
        return String(s[r.upperBound...])
    }

    private func splitParenthetical(_ s: String) -> (String, String?) {
        guard let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")"), open < close
        else { return (s.trimmingCharacters(in: .whitespaces), nil) }
        let head = String(s[s.startIndex..<open]).trimmingCharacters(in: .whitespaces)
        let inner = String(s[s.index(after: open)..<close])
        return (head, inner)
    }

    private func knownStudio(_ s: String, _ present: Studios) -> String? {
        let scanner = TokenScanner(s)
        return present.first { scanner.has($0.0) }.map { displayStudio($0.0) }
    }

    /// Описание раздачи после названия: всё, начиная с первой «[» или «|».
    /// Названия у rutracker и rutor идут до них, формат и озвучка — после.
    static func releaseTail(_ title: String) -> String {
        guard let start = title.firstIndex(where: { $0 == "[" || $0 == "|" }) else { return "" }
        return String(title[start...])
    }

    private func knownAuthor(_ s: String) -> String? {
        let scanner = TokenScanner(s)
        return Dictionaries.authors.first { scanner.has($0) }?.capitalized
    }

    /// Совпадение по токену, а не по точному равенству: в чанке рядом со
    /// студией часто стоит что-то ещё — «AVC @ LostFilm», «Amedia (Кравец)».
    /// Проверяются только студии, уже найденные в заголовке.
    private func studioNamed(_ chunk: String, _ present: Studios) -> (String, VoiceKind)? {
        guard !present.isEmpty else { return nil }
        let scanner = TokenScanner(chunk)
        return present.first { scanner.has($0.0) }.map { (displayStudio($0.0), $0.1) }
    }

    private func languageHint(in s: String) -> Language? {
        let scanner = TokenScanner(s)
        if scanner.hasAny(["ukr", "укр"]) { return .uk }
        if scanner.hasAny(["eng", "англ"]) { return .en }
        if scanner.hasAny(["rus", "рус"]) { return .ru }
        return nil
    }

    /// Каноничное написание для интерфейса.
    private func displayStudio(_ key: String) -> String {
        switch key {
        case "lostfilm", "lost film": "LostFilm"
        case "newstudio", "new studio": "NewStudio"
        case "red head sound": "Red Head Sound"
        case "кубик в кубе": "Кубик в Кубе"
        case "кураж-бамбей", "кураж бамбей": "Кураж-Бамбей"
        case "hdrezka", "резка": "HDrezka"
        case "sdi media": "SDI Media"
        case "sunshine studio": "Sunshine Studio"
        case "flarrow films": "Flarrow Films"
        case "кпк": "КПК"
        case "goblin": "Гоблин"
        case "linefilm", "line film": "LineFilm"
        case "novamedia", "новамедиа", "новамедия": "Novamedia"
        case "omskbird": "OMSKBIRD"
        case "ideafilm": "IdeaFilm"
        case "le-production": "LE-Production"
        case "anilibria": "AniLibria"
        case "rudub": "RuDub"
        default: key.capitalized
        }
    }

    /// Сегмент года у kinozal — не обязательно одно число.
    /// У сборников там диапазон (`2005-2012`) или перечисление
    /// (`2005, 2008, 2012`), и если этого не учесть, позиционный поиск
    /// промахивается мимо всего блока озвучки.
    private func isYearSegment(_ s: String) -> Bool {
        let parts = s.components(separatedBy: CharacterSet(charactersIn: "-–—,"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty, parts.count <= 6 else { return false }
        return parts.allSatisfy { part in
            part.count == 4 && Int(part).map { (1900...2100).contains($0) } == true
        }
    }
}
