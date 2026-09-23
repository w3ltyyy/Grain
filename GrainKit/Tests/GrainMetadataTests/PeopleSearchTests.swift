import XCTest
@testable import GrainMetadata

final class PeopleSearchTests: XCTestCase {
    func testMultiSearchSplitsPeopleFromTitles() throws {
        let json = """
        {"results":[
          {"id":17419,"media_type":"person","name":"Брайан Крэнстон","profile_path":"/a.jpg","known_for_department":"Acting","popularity":30,
           "known_for":[{"id":1396,"media_type":"tv","name":"Во все тяжкие"},{"id":2,"media_type":"movie","title":"Годзилла"}]},
          {"id":1396,"media_type":"tv","name":"Во все тяжкие","original_name":"Breaking Bad","first_air_date":"2008-01-20","vote_average":8.9},
          {"id":99,"media_type":"person","name":"Безвестный","popularity":0.1}
        ]}
        """
        let page: RawPage = try TMDBClient.decode(Data(json.utf8))
        let people = page.results.compactMap(\.person)
        XCTAssertEqual(people.map(\.name), ["Брайан Крэнстон", "Безвестный"])
        XCTAssertEqual(people.first?.knownFor, ["Во все тяжкие", "Годзилла"])
        XCTAssertEqual(page.results.compactMap { $0.summary(defaultKind: nil) }.map(\.title), ["Во все тяжкие"])
    }
}
