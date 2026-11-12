import XCTest
@testable import GrainPlayerCore

/// Какая дорожка включится под выбранный перевод.
final class TrackMatcherTests: XCTestCase {

    /// Типичный набор дорожек русского BDRip в MKV.
    private let tracks = [
        PlayerTrack(id: -1, name: "Disable"),
        PlayerTrack(id: 1, name: "Original - [English]"),
        PlayerTrack(id: 2, name: "Дубляж - [Russian]"),
        PlayerTrack(id: 3, name: "MVO, LostFilm - [Russian]"),
        PlayerTrack(id: 4, name: "AVO, Гоблин - [Russian]"),
    ]

    func testStudioByName() {
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: "LostFilm")?.id, 3)
    }

    func testGenericLabelsMapToTrackWords() {
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: "Официальный дубляж")?.id, 2)
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: "Оригинал")?.id, 1)
    }

    /// Гоблина подписывают по-разному, в том числе фамилией.
    func testGoblinUnderAnyName() {
        let byName = [PlayerTrack(id: 1, name: "Пучков - [Russian]")]
        XCTAssertEqual(TrackMatcher.bestAudio(in: byName, voice: "Гоблин")?.id, 1)
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: "Гоблин")?.id, 4)
    }

    /// Не нашли выбранный перевод — хотя бы русская дорожка, а не первая
    /// попавшаяся, которой часто оказывается оригинал.
    func testFallsBackToRussianNotFirst() {
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: "Кубик в Кубе")?.id, 2)
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: nil)?.id, 2)
    }

    /// Короткий код одноголосого `VO` не должен находиться внутри `MVO`,
    /// а `по` — внутри русских слов.
    func testShortCodesMatchWholeWordsOnly() {
        let list = [
            PlayerTrack(id: 1, name: "MVO, LostFilm - [Russian]"),
            PlayerTrack(id: 2, name: "Профессиональный - [Russian]"),
            PlayerTrack(id: 3, name: "VO, Сербин - [Russian]"),
        ]
        XCTAssertEqual(TrackMatcher.bestAudio(in: list, voice: "Закадровый одноголосый")?.id, 3)
        XCTAssertFalse(TrackMatcher.contains("mvo, lostfilm", "vo"))
        XCTAssertFalse(TrackMatcher.contains("профессиональный", "по"))
        XCTAssertTrue(TrackMatcher.contains("vo, сербин", "vo"))
    }

    func testDisplayNames() {
        XCTAssertEqual(TrackMatcher.displayName("Track 1 - [English]"), "Английская")
        XCTAssertEqual(TrackMatcher.displayName("Дубляж - [Russian]"), "Дубляж · русская")
        XCTAssertEqual(TrackMatcher.displayName("MVO, LostFilm - [Russian]"), "MVO, LostFilm · русская")
        XCTAssertEqual(TrackMatcher.displayName("Без скобок"), "Без скобок")
    }

    // MARK: - Субтитры

    func testSubtitleLabelsFromFileNames() {
        XCTAssertEqual(TrackMatcher.subtitleLabel(fileName: "Sintel.ru.srt"), "Русские")
        XCTAssertEqual(TrackMatcher.subtitleLabel(fileName: "Sintel.de.srt"), "Немецкие")
        XCTAssertEqual(TrackMatcher.subtitleLabel(fileName: "Movie.eng.forced.srt"), "Английские (надписи)")
        XCTAssertEqual(TrackMatcher.subtitleLabel(fileName: "101 Pilot.ass", folder: "RUS Sub"), "Русские")
        // Язык не распознан — хотя бы имя, а не «Track 3».
        XCTAssertEqual(TrackMatcher.subtitleLabel(fileName: "Commentary.srt"), "Commentary")
    }

    /// При переводе субтитры мешают и выключены; при оригинале — русские.
    func testSubtitlesOffUnlessOriginal() {
        let subs = [PlayerTrack(id: 1, name: "Немецкие"), PlayerTrack(id: 2, name: "Русские")]
        XCTAssertNil(TrackMatcher.bestSubtitle(in: subs, voice: "LostFilm"))
        XCTAssertNil(TrackMatcher.bestSubtitle(in: subs, voice: nil))
        XCTAssertEqual(TrackMatcher.bestSubtitle(in: subs, voice: "Оригинал")?.id, 2)
    }

    /// Пункт «Disable» дорожкой не считается.
    func testNeverPicksDisable() {
        let onlyDisable = [PlayerTrack(id: -1, name: "Disable")]
        XCTAssertNil(TrackMatcher.bestAudio(in: onlyDisable, voice: nil))
    }

    /// Пометка украинского перевода в названии студии не должна мешать поиску.
    func testUkrainianSuffixIgnored() {
        let uk = [PlayerTrack(id: 5, name: "Дубляж - [Ukrainian]")]
        XCTAssertEqual(TrackMatcher.bestAudio(in: uk, voice: "Официальный дубляж (укр.)")?.id, 5)
    }

    func testStudioPresenceCheck() {
        let tracks = [PlayerTrack(id: 1, name: "Russian (LostFilm) AC3"), PlayerTrack(id: 2, name: "English")]
        XCTAssertEqual(TrackMatcher.containsStudio("LostFilm", in: tracks), true)
        XCTAssertEqual(TrackMatcher.containsStudio("Кубик в Кубе", in: tracks), false)
        // Без студии и с безликими дорожками проверять нечего.
        XCTAssertNil(TrackMatcher.containsStudio("Закадровый многоголосый", in: tracks))
        XCTAssertNil(TrackMatcher.containsStudio("LostFilm", in: [PlayerTrack(id: 1, name: "Track 1")]))
    }

    func testStudioWrittenInLatin() {
        let tracks = [
            PlayerTrack(id: 1, name: "AVO Goblin · русская"),
            PlayerTrack(id: 2, name: "Kubik.v.Kube"),
        ]
        XCTAssertEqual(TrackMatcher.bestAudio(in: tracks, voice: "Кубик в Кубе")?.id, 2)
        XCTAssertEqual(TrackMatcher.containsStudio("Кубик в Кубе", in: tracks), true)
        XCTAssertEqual(TrackMatcher.bestAudio(in: [PlayerTrack(id: 3, name: "LostFilm")], voice: "ЛостФильм")?.id, 3)
    }

}
