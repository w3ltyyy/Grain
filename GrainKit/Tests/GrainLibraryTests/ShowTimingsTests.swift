import XCTest
import GrainMetadata
@testable import GrainLibrary

final class ShowTimingsTests: XCTestCase {

    func testDefaultLeadScalesWithEpisodeLength() {
        let timings = ShowTimings()
        XCTAssertEqual(timings.nextCardLead(duration: 22 * 60), 38.76, accuracy: 0.01)
        XCTAssertEqual(timings.nextCardLead(duration: 60 * 60), 79.8, accuracy: 0.01)
        XCTAssertEqual(timings.nextCardLead(duration: 5 * 60), 30)
    }

    func testCreditsAreLearnedWithSmoothing() {
        var timings = ShowTimings()
        timings.learnCredits(remaining: 70, duration: 3000)
        XCTAssertEqual(timings.creditsLength, 70)
        timings.learnCredits(remaining: 50, duration: 3000)
        XCTAssertEqual(timings.creditsLength!, 62, accuracy: 0.001)
        XCTAssertEqual(timings.nextCardLead(duration: 3000), 62, accuracy: 0.001)
    }

    func testLeavingMidEpisodeIsNotCredits() {
        var timings = ShowTimings()
        timings.learnCredits(remaining: 1200, duration: 3000)
        timings.learnCredits(remaining: 2, duration: 3000)
        XCTAssertNil(timings.creditsLength)
    }

    func testSkipIntroWindowAndTarget() {
        var timings = ShowTimings()
        XCTAssertTrue(timings.showsSkipIntro(at: 10, duration: 2400))
        XCTAssertFalse(timings.showsSkipIntro(at: 10, duration: 600), "короткое видео — не серия")
        XCTAssertFalse(timings.showsSkipIntro(at: 400, duration: 2400))
        XCTAssertEqual(timings.skipTarget(from: 20), 105)

        timings.learnIntro(end: 72)
        XCTAssertEqual(timings.skipTarget(from: 20), 72)
        XCTAssertFalse(timings.showsSkipIntro(at: 70, duration: 2400))
    }

    func testRacePrefersLiveFirstCandidateImmediately() {
        let probes = [
            CandidateRace.Probe(index: 0, hasFiles: true, activePeers: 4, seeders: 2, speed: 0),
            CandidateRace.Probe(index: 1, hasFiles: false, activePeers: 0, seeders: 0, speed: 0),
        ]
        XCTAssertEqual(CandidateRace.winner(probes, waited: 1), 0)
    }

    func testRaceWaitsThenTakesLivelier() {
        let probes = [
            CandidateRace.Probe(index: 0, hasFiles: true, activePeers: 1, seeders: 0, speed: 0),
            CandidateRace.Probe(index: 1, hasFiles: true, activePeers: 12, seeders: 8, speed: 2_000_000),
            CandidateRace.Probe(index: 2, hasFiles: false, activePeers: 0, seeders: 0, speed: 0),
        ]
        XCTAssertNil(CandidateRace.winner(probes, waited: 2))
        XCTAssertEqual(CandidateRace.winner(probes, waited: 7), 1)
    }

    func testRaceWithoutFilesHasNoWinner() {
        let probes = [CandidateRace.Probe(index: 0, hasFiles: false, activePeers: 9, seeders: 9, speed: 0)]
        XCTAssertNil(CandidateRace.winner(probes, waited: 60))
    }

    func testWatchlistTogglesAndDropsStarted() {
        let item = MediaSummary(
            id: 7, kind: .movie, title: "Фильм", originalTitle: "Film", overview: "",
            posterPath: nil, backdropPath: nil, date: "2024-01-01", voteAverage: 7
        )
        var list = Watchlist()
        XCTAssertTrue(list.toggle(item))
        XCTAssertTrue(list.contains(item))
        list.removeStarted(titleKey: "movie:7")
        XCTAssertFalse(list.contains(item))
        list.toggle(item)
        XCTAssertFalse(list.toggle(item))
        XCTAssertTrue(list.items.isEmpty)
    }
}
