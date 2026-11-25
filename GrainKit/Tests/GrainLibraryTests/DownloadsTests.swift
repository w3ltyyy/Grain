import XCTest
import GrainCore
@testable import GrainLibrary

final class DownloadsTests: XCTestCase {

    private let candidate = TorrentCandidate(
        infoHash: InfoHash("70BDA67CE708384C254F8DD8367672876E0DD756")!,
        title: "Раздача", tracker: .rutracker, magnet: "magnet:?xt=urn:btih:3c4e",
        sizeBytes: 1, seeders: 1, leechers: 0, parsed: ParsedRelease()
    )

    private func record(
        _ status: DownloadRecord.Status, fileID: Int = 1, secondsAgo: Double = 0,
        name: String = "Movie.2024.1080p.MKV"
    ) -> DownloadRecord {
        DownloadRecord(
            titleKey: "movie:1", item: nil, title: "Фильм", details: "",
            season: nil, episode: nil, candidate: candidate, voice: nil,
            fileID: fileID, fileName: name, totalBytes: 1000,
            status: status, createdAt: Date().addingTimeInterval(-secondsAgo)
        )
    }

    func testResumeUsesRangeFromReceivedBytes() {
        XCTAssertNil(DownloadPlanner.rangeHeader(received: 0))
        XCTAssertEqual(DownloadPlanner.rangeHeader(received: 4096), "bytes=4096-")
    }

    func testRoomCountsAlreadyReceivedAndReserve() {
        let gb: Int64 = 1 << 30
        XCTAssertTrue(DownloadPlanner.hasRoom(available: 5 * gb, needed: 3 * gb))
        XCTAssertFalse(DownloadPlanner.hasRoom(available: 3 * gb, needed: 3 * gb))
        // Половина уже скачана — нужна только вторая.
        XCTAssertTrue(DownloadPlanner.hasRoom(available: 3 * gb, needed: 4 * gb, alreadyReceived: 2 * gb))
    }

    func testCompleteOnlyWhenAllBytesArrived() {
        XCTAssertFalse(DownloadPlanner.isComplete(received: 999, total: 1000))
        XCTAssertTrue(DownloadPlanner.isComplete(received: 1000, total: 1000))
        XCTAssertFalse(DownloadPlanner.isComplete(received: 10, total: 0))
    }

    func testOneDownloadAtATimeOldestFirst() {
        let old = record(.queued, fileID: 1, secondsAgo: 60)
        let new = record(.queued, fileID: 2, secondsAgo: 5)
        XCTAssertEqual(DownloadPlanner.next(in: [new, old])?.id, old.id)
        XCTAssertNil(DownloadPlanner.next(in: [new, record(.downloading, fileID: 3)]))
        XCTAssertNil(DownloadPlanner.next(in: [record(.paused), record(.finished)]))
    }

    func testRelaunchRequeuesInterruptedDownloads() {
        let records = DownloadPlanner.afterRelaunch([record(.downloading), record(.paused), record(.finished)])
        XCTAssertEqual(records.map(\.status), [.queued, .paused, .finished])
    }

    func testLocalNameKeepsExtensionForPlayer() {
        let item = record(.queued)
        XCTAssertEqual(item.localName, "\(item.id.uuidString).mkv")
        XCTAssertTrue(item.matches(infoHash: candidate.infoHash, fileID: 1))
        XCTAssertFalse(item.matches(infoHash: candidate.infoHash, fileID: 2))
    }

    func testRecordSurvivesCoding() throws {
        var item = record(.failed("нет сети"))
        item.receivedBytes = 500
        let decoded = try JSONDecoder().decode(DownloadRecord.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
        XCTAssertEqual(decoded.fraction, 0.5)
    }

    func testUnresolvedEpisodeIsFoundByNumberAndSkippedInQueue() {
        var episode = record(.queued, fileID: DownloadRecord.unresolvedFile)
        episode.season = 1
        episode.episode = 3
        XCTAssertFalse(episode.isResolved)
        XCTAssertTrue(episode.covers(titleKey: "movie:1", season: 1, episode: 3))
        XCTAssertFalse(episode.covers(titleKey: "movie:1", season: 1, episode: 4))
        XCTAssertNil(DownloadPlanner.next(in: [episode], skipping: [episode.id]))
    }

    func testPendingCountsOnlyWhatIsLeft() {
        var half = record(.downloading)
        half.receivedBytes = 400
        XCTAssertEqual(DownloadPlanner.pending(in: [half, record(.queued), record(.finished), record(.paused)]), 1600)
    }

    /// Записи прежних версий — без запасных раздач.
    func testOldRecordsWithoutAlternatesDecode() throws {
        let data = try JSONEncoder().encode(record(.finished))
        XCTAssertNil(try JSONDecoder().decode(DownloadRecord.self, from: data).alternates)
    }
}
