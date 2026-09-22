import XCTest
import GrainCore

final class InfoHashTests: XCTestCase {

    func testHexIsNormalisedToUppercase() {
        XCTAssertEqual(
            InfoHash("70bda67ce708384c254f8dd8367672876e0dd756")?.value,
            "70BDA67CE708384C254F8DD8367672876E0DD756"
        )
    }

    func testParsesMagnetLink() {
        let magnet = "magnet:?xt=urn:btih:70BDA67CE708384C254F8DD8367672876E0DD756&dn=Interstellar"
        XCTAssertEqual(
            InfoHash.fromMagnet(magnet)?.value,
            "70BDA67CE708384C254F8DD8367672876E0DD756"
        )
    }

    /// Часть трекеров отдаёт хеш в base32. Это те же 160 бит, и одну и ту
    /// же раздачу в двух записях обязано схлопнуть в один идентификатор —
    /// иначе дедупликация её пропустит.
    func testBase32AndHexProduceSameIdentity() {
        let hex = InfoHash("70BDA67CE708384C254F8DD8367672876E0DD756")
        let base32 = InfoHash("OC62M7HHBA4EYJKPRXMDM5TSQ5XA3V2W")
        XCTAssertNotNil(base32)
        XCTAssertEqual(hex, base32)
    }

    func testRejectsGarbage() {
        XCTAssertNil(InfoHash("не хеш"))
        XCTAssertNil(InfoHash(""))
        XCTAssertNil(InfoHash("3C4EC4C8"))
        XCTAssertNil(InfoHash.fromMagnet("magnet:?dn=NoHashHere"))
    }
}
