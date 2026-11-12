import XCTest
import GrainCore
@testable import GrainRelease

/// Разбор конкретных заголовков.
///
/// Все примеры взяты из живой выдачи tracker.example, а не придуманы. Каждый
/// найденный баг парсинга должен добавлять сюда строку — иначе модуль
/// деградирует при каждой правке словарей.
final class ParserTests: XCTestCase {
    private let parser = ReleaseParser()

    // MARK: rutracker

    func testRutrackerDubPlusOriginal() {
        let r = parser.parse(
            title: "Темный рыцарь / The Dark Knight (Кристофер Нолан / Christopher Nolan) "
                 + "[2008, США, боевик, приключения, драма, криминал, BDRip-AVC] Dub + Original (Eng)",
            tracker: .rutracker
        )
        XCTAssertEqual(r.source, .bdRip)
        XCTAssertEqual(r.videoCodec, .h264)
        XCTAssertEqual(r.year, 2008)
        XCTAssertEqual(r.voices.map(\.kind), [.dubbing, .original])
        XCTAssertTrue(r.contains(group: .dubbing))
    }

    /// Жанры в скобках содержат запятые и не должны попадать в дорожки.
    func testRutrackerIgnoresGenresInsideBrackets() {
        let r = parser.parse(
            title: "Побег из Шоушенка / The Shawshank Redemption (Фрэнк Дарабонт) "
                 + "[1994, драма, BDRemux 1080p] MVO + AVO (Гаврилов) + Sub Rus",
            tracker: .rutracker
        )
        XCTAssertEqual(r.voices.count, 3)
        XCTAssertEqual(r.source, .bdRemux)
        XCTAssertEqual(r.resolution, .fhd1080)
        XCTAssertEqual(r.voices.first(where: { $0.kind == .author })?.author, "Гаврилов")
    }

    // MARK: kinozal

    func testKinozalCyrillicCodes() {
        let r = parser.parse(
            title: "Темный рыцарь / The Dark Knight / 2008 / ДБ, ПМ, АП (Сербин, Гаврилов), СТ / BDRip (720p)",
            tracker: .kinozal
        )
        XCTAssertEqual(r.resolution, .hd720)
        XCTAssertEqual(r.source, .bdRip)
        XCTAssertEqual(Set(r.voices.map(\.kind)), [.dubbing, .multiVoice, .author, .subtitles])
        XCTAssertTrue(r.hasSubtitles)
    }

    func testKinozalRemuxWithoutExplicitCodec() {
        let r = parser.parse(
            title: "Темный рыцарь / The Dark Knight / 2008 / ДБ, СТ / Blu-Ray Remux (1080p)",
            tracker: .kinozal
        )
        XCTAssertEqual(r.source, .bdRemux)
        XCTAssertEqual(r.resolution, .fhd1080)
    }

    func testKinozalStudioAttachedToCode() {
        let r = parser.parse(
            title: "Во все тяжкие / Breaking Bad / 2008 / ПМ (LostFilm) / WEB-DL (1080p)",
            tracker: .kinozal
        )
        let mvo = r.voices.first { $0.kind == .multiVoice }
        XCTAssertEqual(mvo?.studio, "LostFilm")
        XCTAssertEqual(mvo?.label, "Многоголосый · LostFilm")
    }

    /// «ПО» — это ещё и русский предлог. Код ищется только в сегменте
    /// озвучки, поэтому предлог в названии не должен давать дорожку.
    func testKinozalDoesNotMistakePrepositionForVoiceCode() {
        let r = parser.parse(
            title: "Игра по-крупному / High Roller / 2003 / ДБ / DVDRip",
            tracker: .kinozal
        )
        XCTAssertEqual(r.voices.map(\.kind), [.dubbing])
        XCTAssertFalse(r.voices.contains { $0.kind == .singleVoice })
    }

    // MARK: rutor и родственные

    func testRutorLatinCodes() {
        let r = parser.parse(
            title: "Темный рыцарь / The Dark Knight (2008) HybridRip-AVC | D, P | IMAX",
            tracker: .rutor
        )
        XCTAssertEqual(Set(r.voices.map(\.kind)), [.dubbing, .multiVoice])
        XCTAssertTrue(r.flags.contains(.imax))
        XCTAssertEqual(r.videoCodec, .h264)
    }

    func testMegapeerStudioWithoutCode() {
        let r = parser.parse(
            title: "Тьма / Dark [1-3 сезон] (2017-2020) WEBRip | Кубик в Кубе",
            tracker: .megapeer
        )
        XCTAssertEqual(r.voices.map(\.kind), [.twoVoice])
        XCTAssertEqual(r.voices.first?.studio, "Кубик в Кубе")
        XCTAssertEqual(r.seasons, [1, 2, 3])
    }

    func testNnmclubBracketCodec() {
        let r = parser.parse(
            title: "Темный рыцарь / The Dark Knight (2008) UHD BDRemux [H.265/2160p] [4K, HDR, 10-bit] [IMAX]",
            tracker: .nnmclub
        )
        XCTAssertEqual(r.resolution, .uhd2160)
        XCTAssertEqual(r.videoCodec, .h265)
        XCTAssertEqual(r.dynamicRange, .hdr10)
        XCTAssertTrue(r.flags.contains(.tenBit))
        XCTAssertTrue(r.flags.contains(.imax))
    }

    func testCollectionDetectedByMultipleYears() {
        let r = parser.parse(
            title: "Темный рыцарь / The Dark Knight (2005, 2008, 2012) BDRip [H.264/720p] [Трилогия]",
            tracker: .nnmclub
        )
        XCTAssertEqual(r.years, [2005, 2008, 2012])
        XCTAssertTrue(r.flags.contains(.collection))
    }

    // MARK: toloka

    func testTolokaUkrainian() {
        let r = parser.parse(
            title: "Темний Лицар / The Dark Knight (2008) BDRemux 4K 2160p H.265 HDR10 Dolby Vision Ukr/Eng | Sub Ukr/Eng",
            tracker: .toloka
        )
        XCTAssertEqual(r.language, .uk)
        XCTAssertEqual(r.resolution, .uhd2160)
        // Двухслойный диск: играет как HDR10.
        XCTAssertEqual(r.dynamicRange, .hdr10)
        XCTAssertTrue(r.contains(group: .subtitles))
    }

    // MARK: сериалы

    func testSeasonRangeVariants() {
        let cases: [(String, [Int])] = [
            ("Во все тяжкие / Breaking Bad (Сезоны 1-5) (2008-2012) BDRip 1080p", [1, 2, 3, 4, 5]),
            ("Тьма / Dark [2 сезон] (2019) WEB-DLRip | NewStudio", [2]),
            ("Очень странные дела / Stranger Things S01-S04 (2016) WEB-DL 2160p", [1, 2, 3, 4]),
        ]
        for (title, expected) in cases {
            XCTAssertEqual(parser.parse(title: title, tracker: .rutor).seasons, expected, title)
        }
    }

    func testEpisodeRange() {
        let r = parser.parse(
            title: "Рик и Морти / Rick and Morty [S07E01-E10] (2023) WEB-DL 1080p | Сыендук",
            tracker: .rutor
        )
        XCTAssertEqual(r.seasons, [7])
        XCTAssertEqual(r.episodes, 1...10)
        XCTAssertEqual(r.voices.first?.studio, "Сыендук")
    }

    // MARK: границы токенов

    /// «TS» — метка экранки. Внутри слова она ничего не значит, иначе любой
    /// фильм со словом Trainspotting уехал бы в конец выдачи.
    func testScreenerTokenNeedsWordBoundary() {
        let safe = parser.parse(title: "На игле / Trainspotting (1996) BDRip 1080p", tracker: .rutor)
        XCTAssertNotEqual(safe.source, .telesync)
        XCTAssertEqual(safe.source, .bdRip)

        let screener = parser.parse(title: "Барби / Barbie (2023) TS 720p", tracker: .rutor)
        XCTAssertEqual(screener.source, .telesync)
        XCTAssertTrue(screener.isScreener)
    }

    /// Разрешение в заголовке есть не всегда, но ремукс не бывает меньше 1080p.
    func testResolutionInferredFromSource() {
        let r = parser.parse(title: "Паразиты / Parasite (2019) BDRemux", tracker: .rutor)
        XCTAssertEqual(r.resolution, .fhd1080)

        let dvd = parser.parse(title: "Криминальное чтиво / Pulp Fiction (1994) DVDRip", tracker: .rutor)
        XCTAssertEqual(dvd.resolution, .sd480)
    }

    func testExplicitLinesBeatUHDWord() {
        let r = parser.parse(title: "Дюна / Dune: Part One (2021) UHD BDRip-HEVC 1080p от RIPS CLUB | HDR | D", tracker: .rutor)
        XCTAssertEqual(r.resolution, .fhd1080)
        XCTAssertEqual(r.dynamicRange, .hdr10)

        let uhd = parser.parse(title: "Дюна: Часть вторая / Dune: Part Two (2024) UHD WEB-DL-HEVC 2160p | 4K | HDR", tracker: .rutor)
        XCTAssertEqual(uhd.resolution, .uhd2160)
        let wordOnly = parser.parse(title: "Дюна / Dune (2021) UHD BDRemux | HDR", tracker: .rutor)
        XCTAssertEqual(wordOnly.resolution, .uhd2160)
    }

    func testMultiplierStripped() {
        let r = parser.parse(
            title: "Начало / Inception (Кристофер Нолан) [2010, фантастика, BDRip 1080p] 2x MVO + Dub",
            tracker: .rutracker
        )
        XCTAssertEqual(Set(r.voices.map(\.kind)), [.multiVoice, .dubbing])
    }

    // MARK: группировка

    /// Группировка по озвучке — фильтр, а не разбиение: одна раздача
    /// попадает в несколько групп сразу. Именно это даёт гарантию, что
    /// смена качества внутри группы не потеряет выбранный перевод.
    func testReleaseBelongsToSeveralVoiceGroups() {
        let r = parser.parse(
            title: "Интерстеллар / Interstellar / 2014 / ДБ, ПМ, СТ / BDRemux (1080p)",
            tracker: .kinozal
        )
        XCTAssertTrue(r.contains(group: .dubbing))
        XCTAssertTrue(r.contains(group: .multi))
        XCTAssertTrue(r.contains(group: .subtitles))
        XCTAssertEqual(r.voiceGroups.count, 3)
    }

    // MARK: Сезоны в разных оформлениях

    /// Раньше у этих раздач сезон не находился, и в листе серии они
    /// пропадали: у «Гриффинов» так терялась половина выдачи.
    func testSeasonFormatsAcrossTrackers() {
        let cases: [(String, Tracker, [Int], ClosedRange<Int>?)] = [
            ("Гриффины / Family Guy / Сезон: 16 / Серии: 1-20 из 20 (Сет МакФарлейн) [2017-2018, США, ситком, WEB-DL 1080p] MVO (TVShows)",
             .rutracker, [16], 1...20),
            ("Южный Парк / South Park / Сезон: 1, 2, 5-7 / Серии: 1-13 (13) (Трэй Паркер) [1997-2001, США, комедия, DVB] DVO",
             .rutracker, [1, 2, 5, 6, 7], 1...13),
            ("Гриффины / Family Guy [13x01-11] (2014-2015) WEB-DLRip | Filiza Studio", Tracker("korsars"), [13], 1...11),
            ("Гриффины / Family Guy [22х01-08 из 20] (2023) WEBRip 720p | OMSKBIRD", .rutor, [22], 1...8),
            ("Гриффины / Family Guy [022х01 из 020] (2023) WEBRip 1080p | OMSKBIRD", .rutor, [22], 1...1),
            ("Family Guy Season 8 Complete DivX HD (Optional Spanish Subs) BWM", Tracker("knaben"), [8], nil),
            // После «37 сезон:» — серии, а не сезоны 1–15.
            ("Симпсоны (37 сезон: 1-15 серии из 15) / The Simpsons / 2025 / ПМ (TVShows, HDrezka) / WEB-DL (1080p)",
             .kinozal, [37], 1...15),
            // «2x2» — телеканал, а не второй сезон.
            ("Футурама / Futurama / Сезон: 3 / Серии: 1-15 из 15 [2001, США, DVDRip] MVO (2x2)", .rutracker, [3], 1...15),
        ]
        for (title, tracker, seasons, episodes) in cases {
            let r = parser.parse(title: title, tracker: tracker)
            XCTAssertEqual(r.seasons, seasons, title)
            XCTAssertEqual(r.episodes, episodes, title)
        }
    }
}
