import XCTest
import GrainCore
@testable import GrainRelease

/// Озвучка, записанная словами, именами студий и авторов вне кодов.
/// Все заголовки — из живой выдачи; раньше у каждого из них озвучка не
/// распознавалась, и раздача уходила в «Озвучка не указана».
final class VoicePhraseTests: XCTestCase {
    private let parser = ReleaseParser()

    private func kinds(_ title: String, _ tracker: Tracker) -> [VoiceKind] {
        parser.parse(title: title, tracker: tracker).voices.map(\.kind)
    }

    func testRutrackerVoicesInLastBracketGroup() {
        let r = parser.parse(
            title: "Криминальное чтиво / Pulp Fiction (Квентин Тарантино / Quentin Tarantino)"
                + "[1994, США, криминал, HDTVRip-AVC] [мног. закадровый, Goblin, Гаврилов, англ, ТВ-перевод + субтитры]",
            tracker: .rutracker
        )
        XCTAssertTrue(r.contains(group: .multi))
        let authors = r.voices.filter { $0.kind == .author }
        XCTAssertEqual(Set(authors.compactMap { $0.studio ?? $0.author }), ["Гоблин", "Гаврилов"],
                       "два разных автора — две дорожки")
        XCTAssertTrue(r.voices.contains { $0.kind == .original })
    }

    func testYearGroupIsNotReadAsVoices() {
        let r = parser.parse(
            title: "Бойцовский клуб / Fight Club (Дэвид Финчер / David Fincher) [1999, США, Германия, триллер, драма, BDRip 720p]",
            tracker: .rutracker
        )
        XCTAssertTrue(r.voices.isEmpty)
    }

    func testStandaloneAuthorAfterPipe() {
        let r = parser.parse(title: "Темный рыцарь / The Dark Knight (2008) HDRip от NNMClub | IMAX | Гаврилов", tracker: .rutor)
        XCTAssertEqual(r.voices.first?.kind, .author)
        XCTAssertEqual(r.voices.first?.author, "Гаврилов")
    }

    func testNewStudios() {
        let line = parser.parse(title: "Оппенгеймер / Oppenheimer (2023) BDRemux 1080p от селезень | IMAX | LineFilm", tracker: .rutor)
        XCTAssertEqual(line.voices.first?.studio, "LineFilm")
        let nova = parser.parse(title: "Игра престолов 8 сезон (1-6 из 6) / Game of Thrones (2019) WEB-DLRip | от Scarabey @ Новамедия", tracker: .rutor)
        XCTAssertEqual(nova.voices.first?.studio, "Novamedia")
        let bravo = parser.parse(title: "Оппенгеймер / Oppenheimer (2023) WEB-DL 2160p | HEVC | SDR, 10-bit @ Bravo Records Georgia и др.", tracker: .bitru)
        XCTAssertEqual(bravo.voices.first?.kind, .dubbing)
    }

    func testWordsInsteadOfCodes() {
        XCTAssertEqual(kinds("Начало / Inception (2010) BDRip 1080p | Дубляж", .rutor), [.dubbing])
        XCTAssertEqual(kinds("Побег из Шоушенка / The Shawshank Redemption (1994) BDRip 1080p | Р", .rutor), [.multiVoice],
                       "кириллическая Р вместо латинской P")
    }

    func testLicensedSoundMeansDubbing() {
        XCTAssertEqual(kinds("Интерстеллар / Interstellar (2014) BDRip | IMAX Edition | Лицензия", .rutor), [.dubbing])
        XCTAssertEqual(kinds("Паразиты / Parasite / Gisaengchung (2018) HDRip | от Scarabey @ iTunes", .bitru), [.dubbing])
    }

    func testUkrainianWithGluedMultiplier() {
        let r = parser.parse(title: "Втеча з Шоушенка / The Shawshank Redemption (1994) BDRip 720p-mini 3хUkr", tracker: .rutor)
        XCTAssertEqual(r.voices.first?.language, .uk)
    }

    func testUkrainianNeedsWordEndNotJustPrefix() {
        for title in ["Укрощение строптивого (1980) BDRip 1080p", "Укрытие / Shelter (2024) WEB-DL 1080p"] {
            let r = parser.parse(title: title, tracker: .rutor)
            XCTAssertFalse(r.voices.contains { $0.language == .uk }, title)
        }
        for title in ["Дюна (2021) WEB-DL 1080p 2xUkr", "Дюна (2021) WEB-DL | Дубляж, украинский"] {
            let r = parser.parse(title: title, tracker: .rutor)
            XCTAssertTrue(r.voices.contains { $0.language == .uk }, title)
        }
    }

    func testCrewSurnameInTitleIsNotAnAuthorTranslation() {
        let r = parser.parse(
            title: "Служебный роман (реж. Рязанов, в ролях Яковлев) (1977) BDRip 1080p",
            tracker: .rutor
        )
        XCTAssertFalse(r.voices.contains { $0.kind == .author })
    }
}
