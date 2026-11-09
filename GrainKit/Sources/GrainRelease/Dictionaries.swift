import Foundation
import GrainCore

/// Словари токенов.
///
/// Списки упорядочены от специфичного к общему: `TokenScanner.firstMatch`
/// возвращает первое совпадение, поэтому «hdr10+» обязан стоять раньше «hdr».
enum Dictionaries {

    /// Число строк важнее слов: «UHD BDRip-HEVC 1080p» — рип с UHD-диска,
    /// уменьшенный до 1080p, а не 4K.
    static let resolutions: [(String, Resolution)] = [
        ("2160p", .uhd2160), ("2160", .uhd2160),
        ("1080p", .fhd1080), ("1080i", .fhd1080), ("1080", .fhd1080),
        ("720p", .hd720), ("720", .hd720),
        ("480p", .sd480), ("480", .sd480),
        ("4k", .uhd2160), ("uhd", .uhd2160),
        ("fullhd", .fhd1080), ("full hd", .fhd1080), ("fhd", .fhd1080),
        ("sd", .sd480),
    ]

    static let sources: [(String, Source)] = [
        ("bdremux", .bdRemux), ("bd remux", .bdRemux),
        ("blu-ray remux", .bdRemux), ("bluray remux", .bdRemux), ("remux", .bdRemux),
        ("blu-ray", .bluRay), ("bluray", .bluRay), ("blu ray", .bluRay),
        ("hybridrip", .bdRip), ("bdrip", .bdRip), ("bd-rip", .bdRip), ("brrip", .bdRip),
        ("web-dlrip", .webDLRip), ("webdlrip", .webDLRip), ("web dlrip", .webDLRip),
        ("web-dl", .webDL), ("webdl", .webDL), ("web dl", .webDL),
        ("webrip", .webRip), ("web-rip", .webRip),
        ("hdtvrip", .hdtvRip), ("hdtv-rip", .hdtvRip),
        ("hdtv", .hdtv),
        ("hdrip", .hdRip), ("hd-rip", .hdRip),
        ("dvdrip", .dvdRip), ("dvd-rip", .dvdRip),
        ("dvd5", .dvd), ("dvd9", .dvd), ("dvd", .dvd),
        ("satrip", .satRip), ("tvrip", .tvRip),
        ("vhsrip", .vhsRip), ("vhs-rip", .vhsRip),
        ("telesync", .telesync), ("hdts", .telesync), ("ts", .telesync),
        ("camrip", .cam), ("hdcam", .cam), ("cam", .cam),
    ]

    static let codecs: [(String, VideoCodec)] = [
        ("h.265", .h265), ("h265", .h265), ("x265", .h265), ("hevc", .h265),
        ("h.264", .h264), ("h264", .h264), ("x264", .h264), ("avc", .h264),
        ("av1", .av1), ("vc-1", .vc1), ("vc1", .vc1),
        ("mpeg-2", .mpeg2), ("mpeg2", .mpeg2),
        ("xvid", .xvid), ("divx", .divx),
    ]

    /// Dolby Vision — только если HDR в названии нет: «HDR10, Dolby
    /// Vision» — двухслойный диск с обычной HDR10-основой, и играет он
    /// как HDR10. Одно «DV» — чаще всего WEB-DL с профилем 5 без такой
    /// основы, который VLC показывает зелёно-фиолетовым.
    static let dynamicRanges: [(String, DynamicRange)] = [
        ("hdr10+", .hdr10plus), ("hdr10plus", .hdr10plus),
        ("hdr10", .hdr10), ("hlg", .hlg), ("hdr", .hdr10),
        ("dolby vision", .dolbyVision), ("dovi", .dolbyVision), ("dv", .dolbyVision),
        ("sdr", .sdr),
    ]

    static let flags: [(String, ParsedRelease.Flag)] = [
        ("imax", .imax),
        ("open matte", .openMatte), ("openmatte", .openMatte),
        ("director's cut", .directorsCut), ("directors cut", .directorsCut),
        ("режиссерская версия", .directorsCut), ("режиссерская", .directorsCut),
        ("extended cut", .extendedCut), ("extended", .extendedCut),
        ("расширенная версия", .extendedCut),
        ("theatrical", .theatricalCut),
        ("3d", .threeD),
        ("трилогия", .collection), ("дилогия", .collection), ("тетралогия", .collection),
        ("пенталогия", .collection), ("антология", .collection), ("коллекция", .collection),
        ("лицензия", .licensed),
        ("10-bit", .tenBit), ("10bit", .tenBit), ("10 bit", .tenBit),
        ("remastered", .remastered), ("ремастеринг", .remastered),
    ]

    // MARK: - Озвучка

    /// Кириллические коды kinozal. Ищутся только внутри сегмента озвучки:
    /// «ПО» вне контекста — обычный русский предлог.
    static let cyrillicVoiceCodes: [String: VoiceKind] = [
        "дб": .dubbing, "дуб": .dubbing, "дубляж": .dubbing,
        "пм": .multiVoice, "пд": .twoVoice, "по": .singleVoice,
        "лм": .amateurMulti, "лд": .amateurTwo, "ло": .amateurSingle,
        "ап": .author, "ст": .subtitles, "суб": .subtitles,
        "ориг": .original, "оригинал": .original,
    ]

    /// Латинские коды rutor и родственных. Ищутся только в сегментах после «|».
    static let latinVoiceCodes: [String: VoiceKind] = [
        "d": .dubbing, "dub": .dubbing,
        "p": .multiVoice, "p1": .multiVoice, "mvo": .multiVoice,
        "p2": .twoVoice, "dvo": .twoVoice,
        "a": .author, "avo": .author,
        "l": .amateurMulti, "l1": .amateurSingle, "l2": .amateurTwo,
        "vo": .singleVoice,
        "sub": .subtitles, "original": .original, "orig": .original,
        // Кириллическая «Р» вместо латинской P — набирают с русской раскладки.
        "р": .multiVoice,
        "оригинал": .original, "ориг": .original, "суб": .subtitles,
    ]

    /// Английские аббревиатуры rutracker — в хвосте после закрывающей скобки.
    static let englishVoiceCodes: [String: VoiceKind] = [
        "dub": .dubbing, "mvo": .multiVoice, "dvo": .twoVoice,
        "avo": .author, "vo": .singleVoice, "sub": .subtitles,
        "subs": .subtitles, "original": .original,
    ]

    /// Студии озвучания и их обычный формат.
    ///
    /// Знание формата нужно, когда в заголовке есть имя студии, но нет кода:
    /// «WEBRip | Кубик в Кубе» — это двухголосый, и определить это можно
    /// только по студии.
    static let studios: [(String, VoiceKind)] = [
        ("red head sound", .dubbing),
        ("lostfilm", .multiVoice), ("lost film", .multiVoice),
        ("newstudio", .multiVoice), ("new studio", .multiVoice),
        ("alexfilm", .multiVoice), ("baibako", .multiVoice),
        ("coldfilm", .multiVoice), ("amedia", .multiVoice),
        ("hdrezka", .multiVoice), ("резка", .multiVoice),
        ("tvshows", .multiVoice), ("flarrow films", .multiVoice),
        ("jaskier", .multiVoice), ("sunshine studio", .multiVoice),
        ("кураж-бамбей", .singleVoice), ("кураж бамбей", .singleVoice),
        ("кубик в кубе", .twoVoice),
        ("viruseproject", .twoVoice),
        ("сыендук", .singleVoice), ("гоблин", .author), ("пучков", .author),
        ("пифагор", .dubbing), ("мосфильм", .dubbing), ("невафильм", .dubbing),
        ("sdi media", .dubbing), ("кпк", .multiVoice),
        ("foxcrime", .multiVoice), ("fox", .dubbing),
        ("кравец", .multiVoice), ("kravec", .multiVoice),
        ("videofilm", .multiVoice), ("voize", .multiVoice),
        ("мосфильм-мастер", .dubbing), ("селена интернешнл", .dubbing),
        ("позитив-мультимедиа", .dubbing), ("украина", .multiVoice),
        // Встречаются в выдаче постоянно, а без них раздача уходила в
        // «Озвучка не указана» и проигрывала при выборе.
        ("linefilm", .multiVoice), ("line film", .multiVoice),
        ("novamedia", .multiVoice), ("новамедиа", .multiVoice), ("новамедия", .multiVoice),
        ("gears media", .multiVoice), ("omskbird", .multiVoice),
        ("ideafilm", .multiVoice), ("le-production", .multiVoice),
        ("lizard cinema", .multiVoice), ("anilibria", .multiVoice),
        ("bravo records", .dubbing), ("rudub", .dubbing),
        ("kerob", .singleVoice), ("goblin", .author), ("рентв", .multiVoice),
    ]

    /// Формат дорожки словами — так его пишут rutracker в скобках и rutor
    /// после черты: «мног. закадровый», «Дубляж», «двухголосый».
    /// От длинного к короткому: «многоголосый закадровый» раньше «многоголосый».
    static let voicePhrases: [(String, VoiceKind)] = [
        ("профессиональный многоголосый", .multiVoice),
        ("многоголосый закадровый", .multiVoice), ("мног. закадровый", .multiVoice),
        ("многоголосый", .multiVoice), ("многоголосая", .multiVoice),
        ("двухголосый закадровый", .twoVoice), ("двухголосый", .twoVoice),
        ("одноголосый закадровый", .singleVoice), ("одноголосый", .singleVoice),
        ("дублированный", .dubbing), ("дубляж", .dubbing), ("дублляж", .dubbing),
        ("авторский", .author), ("любительский", .amateurMulti),
        ("субтитры", .subtitles),
    ]

    /// Авторы-одноголоски эпохи VHS. В заголовке идут в скобках после «АП».
    static let authors = [
        "гаврилов", "живов", "володарский", "михалев", "михалёв", "горчаков",
        "сербин", "визгунов", "карцев", "дольский", "кашкин", "чадов",
        "яковлев", "рябов", "либергал", "дохалов", "марченко", "królik",
    ]
}
