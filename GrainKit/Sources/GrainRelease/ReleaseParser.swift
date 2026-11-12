import Foundation
import GrainCore

/// Разбирает заголовок раздачи в структуру.
///
/// Работает только со строкой и названием трекера — ни сети, ни состояния.
/// Это сделано намеренно: парсер прогоняется на тысячах реальных заголовков
/// в тестах, и любое обращение наружу сделало бы это невозможным.
public struct ReleaseParser: Sendable {
    private let voices = VoiceExtractor()

    public init() {}

    public func parse(
        title: String,
        tracker: String,
        hints: ParseHints = .none
    ) -> ParsedRelease {
        parse(title: title, tracker: Tracker(tracker), hints: hints)
    }

    public func parse(
        title: String,
        tracker: Tracker,
        hints: ParseHints = .none
    ) -> ParsedRelease {
        let scanner = TokenScanner(title)
        let voiceTracks = voices(title: title, tracker: tracker)
        let (seasons, episodes) = parseSeries(title)
        let years = parseYears(title)

        var flags = Set<ParsedRelease.Flag>()
        for (token, flag) in Dictionaries.flags where scanner.has(token) {
            flags.insert(flag)
        }
        if years.count > 1 { flags.insert(.collection) }

        let subtitleLanguages = Set(
            voiceTracks.filter { $0.kind == .subtitles }.map(\.language)
        )
        let source = scanner.firstMatch(Dictionaries.sources)
        let (resolution, confidence) = parseResolution(
            scanner,
            source: source,
            hints: hints,
            episodesInRelease: episodesInRelease(seasons: seasons, episodes: episodes, hints: hints)
        )

        return ParsedRelease(
            resolution: resolution,
            resolutionConfidence: confidence,
            source: source,
            videoCodec: scanner.firstMatch(Dictionaries.codecs),
            dynamicRange: scanner.firstMatch(Dictionaries.dynamicRanges),
            voices: voiceTracks,
            hasSubtitles: !subtitleLanguages.isEmpty || scanner.hasAny(["субтитры", "субтитри"]),
            subtitleLanguages: subtitleLanguages,
            seasons: seasons,
            episodes: episodes,
            year: years.first,
            years: years,
            flags: flags,
            language: parseLanguage(title, tracker: tracker, voices: voiceTracks)
        )
    }

    // MARK: - Разрешение

    /// Разрешение берётся из заголовка, а когда его там нет — из битрейта.
    ///
    /// Косвенный вывод по одному лишь названию источника сознательно не
    /// делается для рипов: замер по корпусу показал, что BDRip без метки
    /// разрешения — это систематически более слабый рип (медиана 3,2 ГБ
    /// против 22,4 ГБ у размеченных 1080p), и подстановка модального
    /// значения подняла бы такие раздачи в выдаче незаслуженно.
    ///
    /// Исключения — источники с физическим потолком: ремукс с Blu-ray не
    /// бывает меньше 1080p, а рип с DVD не бывает больше 480p.
    private func parseResolution(
        _ scanner: TokenScanner,
        source: Source?,
        hints: ParseHints,
        episodesInRelease: Int
    ) -> (Resolution?, Confidence?) {
        if let explicit = scanner.firstMatch(Dictionaries.resolutions) {
            return (explicit, .explicit)
        }

        var hints = hints
        hints.episodeCount = episodesInRelease
        if let bitrate = hints.bitrateMbps {
            let codec = scanner.firstMatch(Dictionaries.codecs)
            let estimate = Self.resolution(forBitrateMbps: bitrate, codec: codec)
            return (clamp(estimate, to: source), .inferred)
        }

        return switch source {
        case .bdRemux, .bluRay: (.fhd1080, .inferred)
        case .dvdRip, .dvd, .vhsRip, .satRip, .tvRip, .cam, .telesync: (.sd480, .inferred)
        default: (nil, nil)
        }
    }

    /// Во сколько раз кодек экономнее H.264 при сопоставимом качестве.
    ///
    /// Без этой поправки оценка неисправима: замер по корпусу даёт у
    /// HEVC 1080p медиану 7,2 Мбит/с, а у H.264 720p — 8,0. Это один и тот
    /// же поток при разном разрешении, и различить их можно, только зная
    /// кодек. Когда кодек в заголовке не указан, берётся H.264 — он
    /// заметно чаще встречается среди раздач без явной метки.
    static func codecEfficiency(_ codec: VideoCodec?) -> Double {
        switch codec {
        case .h265, .av1: 2.1
        case .xvid, .divx, .mpeg2: 0.7
        default: 1.0
        }
    }

    /// Пороги битрейта, приведённого к H.264.
    ///
    /// Подобраны перебором по 521 фильму корпуса, у которых разрешение
    /// указано в заголовке явно: 73% точных попаданий, 99% — в пределах
    /// одной ступени.
    ///
    /// - Important: значения откалиброваны на том же корпусе, на котором
    ///   измеряются, то есть частично подогнаны под него. Прежде чем
    ///   считать их верными вообще, их нужно перепроверить на выборке из
    ///   других тайтлов. Пока оценка помечается как `.inferred` именно
    ///   поэтому.
    static func resolution(forBitrateMbps mbps: Double, codec: VideoCodec?) -> Resolution {
        switch mbps * codecEfficiency(codec) {
        case 50...: .uhd2160
        case 11..<50: .fhd1080
        case 3..<11: .hd720
        default: .sd480
        }
    }

    /// Не даём оценке выйти за физические пределы источника.
    private func clamp(_ estimate: Resolution, to source: Source?) -> Resolution {
        switch source {
        case .bdRemux, .bluRay: max(estimate, .fhd1080)
        case .dvdRip, .dvd, .vhsRip, .satRip, .tvRip: .sd480
        case .cam, .telesync: min(estimate, .hd720)
        default: estimate
        }
    }

    /// Сколько единиц контента внутри раздачи: пак из трёх сезонов делит
    /// размер на все серии, иначе битрейт получится завышенным втрое.
    private func episodesInRelease(
        seasons: [Int],
        episodes: ClosedRange<Int>?,
        hints: ParseHints
    ) -> Int {
        if let explicit = hints.episodeCount { return max(1, explicit) }
        if let episodes { return max(1, episodes.count) }
        if !seasons.isEmpty { return seasons.count * 10 }  // грубо, до данных TMDB
        return 1
    }

    // MARK: - Сериалы

    private func parseSeries(_ title: String) -> (seasons: [Int], episodes: ClosedRange<Int>?) {
        // «37 сезон: 1-15 серии» (kinozal) — после двоеточия серии, а не
        // сезоны, поэтому «N сезон» проверяется раньше списка rutracker
        // «Сезон: 1, 2, 5-7».
        var seasons: [Int] = []
        for pattern in [Patterns.seasonLatin, Patterns.seasonWord, Patterns.seasonBefore, nil, Patterns.seasonAfter] {
            guard let pattern else {
                seasons = Self.seasonList(in: title)
                if !seasons.isEmpty { break }
                continue
            }
            for groups in Patterns.captures(pattern, in: title) {
                guard let from = groups.first ?? nil else { continue }
                let to = groups.count > 1 ? (groups[1] ?? from) : from
                guard from >= 1, to >= from, to <= 60 else { continue }
                seasons.append(contentsOf: from...to)
            }
            if !seasons.isEmpty { break }
        }

        var episodes: ClosedRange<Int>?
        for pattern in [Patterns.episodeLatin, Patterns.episodeOutOf, Patterns.episodeAfter, Patterns.episodeRangeBefore] {
            for groups in Patterns.captures(pattern, in: title) {
                guard let from = groups.first ?? nil else { continue }
                let to = groups.count > 1 ? (groups[1] ?? from) : from
                guard from >= 1, to >= from, to <= 999 else { continue }
                episodes = from...to
                break
            }
            if episodes != nil { break }
        }

        // `[13x01-11]`: и сезон, и серии одним куском.
        if seasons.isEmpty || episodes == nil,
           let groups = Patterns.captures(Patterns.seasonCross, in: title).first,
           let season = groups[0], let from = groups[1], (1...60).contains(season), from >= 1 {
            let to = groups.count > 2 ? (groups[2] ?? from) : from
            if seasons.isEmpty { seasons = [season] }
            if episodes == nil, to >= from, seasons == [season] { episodes = from...to }
        }

        return (Array(Set(seasons)).sorted(), episodes)
    }

    /// `Сезон: 1, 2, 5-7` -> [1, 2, 5, 6, 7].
    private static func seasonList(in title: String) -> [Int] {
        let ns = title as NSString
        guard let match = Patterns.seasonList.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound
        else { return [] }
        var result: [Int] = []
        for part in ns.substring(with: match.range(at: 1)).split(separator: ",") {
            let bounds = part.split(whereSeparator: { "-–—".contains($0) })
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let from = bounds.first, (1...60).contains(from) else { continue }
            let to = bounds.count > 1 ? bounds[1] : from
            guard to >= from, to <= 60 else { continue }
            result += Array(from...to)
        }
        return result
    }

    // MARK: - Годы

    /// Разрешения «1080» и «2160» тоже четырёхзначные, но выпадают из
    /// правдоподобного диапазона лет и отсеиваются самим паттерном.
    private func parseYears(_ title: String) -> [Int] {
        var seen = Set<Int>()
        return Patterns.captures(Patterns.year, in: title)
            .compactMap { $0.first ?? nil }
            .filter { seen.insert($0).inserted }
            .sorted()
    }

    // MARK: - Язык

    private func parseLanguage(
        _ title: String,
        tracker: Tracker,
        voices: [VoiceTrack]
    ) -> Language {
        let audible = voices.filter { $0.kind != .subtitles }
        if audible.contains(where: { $0.language == .ru }) { return .ru }
        if audible.contains(where: { $0.language == .uk }) { return .uk }
        if tracker.dialect == .ukrainian { return .uk }
        if audible.allSatisfy({ $0.kind == .original }) && !audible.isEmpty { return .en }
        return .ru
    }
}
