import XCTest
@testable import GrainMetadata

/// Запрос не в той раскладке.
final class KeyboardLayoutTests: XCTestCase {
    func testCyrillicTypedForLatin() {
        XCTAssertEqual(KeyboardLayout.swapped("штеукыеуддфк"), "interstellar")
        XCTAssertEqual(KeyboardLayout.swapped("Вгту 2021"), "Dune 2021")
    }

    func testLatinTypedForCyrillic() {
        XCTAssertEqual(KeyboardLayout.swapped("lehfr"), "дурак")
        XCTAssertEqual(KeyboardLayout.swapped("Ghtcnegktybt b yfrfpfybt"), "Преступление и наказание")
    }

    func testNothingToSwap() {
        XCTAssertNil(KeyboardLayout.swapped("2049"))
        XCTAssertNil(KeyboardLayout.swapped("Дюна dune"))
        XCTAssertNil(KeyboardLayout.swapped(""))
    }
}
