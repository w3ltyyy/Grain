import XCTest
import GrainMetadata
@testable import GrainLibrary

final class ShowTimingsTests: XCTestCase {

    private let episode: TimeInterval = 47 * 60

    func testChaptersGiveExactSegments() {
        let chapters = [
            Chapter(name: "Chapter 01", start: 0, duration: 180),
            Chapter(name: "Opening", start: 180, duration: 60),
            Chapter(name: "Chapter 03", start: 240, duration: 2400),
            Chapter(name: "End Credits", start: 2640, duration: 180),
        ]
        let segments = SegmentGuide.segments(chapters: chapters, duration: episode, timings: ShowTimings())
        XCTAssertEqual(segments.intro, 180...240)
        XCTAssertEqual(segments.introSource, .chapter)
        XCTAssertEqual(segments.creditsStart, 2640)

        XCTAssertNil(SegmentGuide.skip(at: 100, in: segments), "холодное вступление — не заставка")
        XCTAssertEqual(SegmentGuide.skip(at: 190, in: segments)?.target, 240)
        XCTAssertEqual(SegmentGuide.nextPhase(at: 2600, duration: episode, segments: segments), .hint)
        XCTAssertEqual(SegmentGuide.nextPhase(at: 2650, duration: episode, segments: segments), .countdown)
    }

    func testRussianAndShortChapterNames() {
        XCTAssertEqual(SegmentGuide.kind(of: "Заставка"), .intro)
        XCTAssertEqual(SegmentGuide.kind(of: "OP"), .intro)
        XCTAssertEqual(SegmentGuide.kind(of: "Ранее в сериале"), .recap)
        XCTAssertEqual(SegmentGuide.kind(of: "ED"), .credits)
        XCTAssertEqual(SegmentGuide.kind(of: "Финальные титры"), .credits)
        XCTAssertNil(SegmentGuide.kind(of: "Chapter 05"))
        XCTAssertNil(SegmentGuide.kind(of: "Opportunity"), "«op» внутри слова — не заставка")
    }

    func testNoBlindSkipWithoutKnowledge() {
        let segments = SegmentGuide.segments(chapters: [], duration: episode, timings: ShowTimings())
        XCTAssertNil(SegmentGuide.skip(at: 30, in: segments))
        XCTAssertNil(segments.creditsStart)
        // Без знания о титрах — только кнопка, отсчёт лишь в самом конце.
        XCTAssertEqual(SegmentGuide.nextPhase(at: episode - 60, duration: episode, segments: segments), .hint)
        XCTAssertEqual(SegmentGuide.nextPhase(at: episode - 8, duration: episode, segments: segments), .countdown)
        XCTAssertEqual(SegmentGuide.nextPhase(at: 600, duration: episode, segments: segments), .hidden)
    }

    func testIntroIsLearnedFromManualSkip() {
        var timings = ShowTimings()
        XCTAssertFalse(timings.learnIntro(from: 60, to: 70), "десять секунд — просто перемотка")
        XCTAssertFalse(timings.learnIntro(from: 900, to: 980), "середина серии — не заставка")
        XCTAssertTrue(timings.learnIntro(from: 120, to: 200))
        let segments = SegmentGuide.segments(chapters: [], duration: episode, timings: timings)
        XCTAssertEqual(segments.introSource, .learned)
        // Окно шире: у следующей серии заставка может начаться раньше.
        XCTAssertEqual(SegmentGuide.skip(at: 105, in: segments)?.target, 200)
    }

    func testCreditsLearnedFromNextPress() {
        var timings = ShowTimings()
        timings.learnCreditsFromNext(remaining: 70, duration: episode)
        timings.learnCreditsFromExit(remaining: 20, duration: episode)
        XCTAssertEqual(timings.creditsLength, 70, "выход после нажатия ничего не меняет")
        let segments = SegmentGuide.segments(chapters: [], duration: episode, timings: timings)
        XCTAssertEqual(SegmentGuide.nextPhase(at: episode - 75, duration: episode, segments: segments), .hint)
        XCTAssertEqual(SegmentGuide.nextPhase(at: episode - 65, duration: episode, segments: segments), .countdown)
    }

    func testRecapChapterHasItsOwnSkip() {
        let chapters = [Chapter(name: "Previously on", start: 0, duration: 45), Chapter(name: "Chapter 2", start: 45, duration: 2000)]
        let segments = SegmentGuide.segments(chapters: chapters, duration: episode, timings: ShowTimings())
        XCTAssertEqual(SegmentGuide.skip(at: 5, in: segments)?.label, "Пропустить краткое содержание")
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
