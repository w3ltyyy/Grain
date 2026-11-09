import XCTest
import GrainCore
@testable import GrainLibrary

final class CandidateRaceTests: XCTestCase {

    private func candidate(_ n: Int, seeders: Int, leechers: Int = 0) -> TorrentCandidate {
        let hex = String(format: "%040X", n)
        return TorrentCandidate(
            infoHash: InfoHash(hex)!, title: "Раздача \(n)", tracker: .rutracker,
            magnet: "magnet:?xt=urn:btih:\(hex)", sizeBytes: 2_000_000_000,
            seeders: seeders, leechers: leechers, parsed: ParsedRelease()
        )
    }

    // MARK: - Состав гонки

    func testLineupTakesLivelierAlternatesFirst() {
        let lineup = RaceLineup.make(
            primary: candidate(1, seeders: 80),
            alternates: [candidate(2, seeders: 3), candidate(3, seeders: 200), candidate(4, seeders: 40)],
            reserves: [candidate(5, seeders: 500)]
        )
        XCTAssertEqual(lineup.map(\.candidate.seeders), [80, 200, 40], "живая основная — страховка не нужна")
        XCTAssertFalse(lineup.contains(where: \.isFallback))
    }

    func testLineupAddsOtherQualityWhenChosenOneLooksDead() {
        let lineup = RaceLineup.make(
            primary: candidate(1, seeders: 2),
            alternates: [candidate(2, seeders: 0)],
            reserves: [candidate(3, seeders: 0), candidate(4, seeders: 150), candidate(5, seeders: 30)]
        )
        XCTAssertEqual(lineup.first?.candidate.seeders, 2, "выбор зрителя всегда первым")
        XCTAssertEqual(lineup.last?.candidate.seeders, 150)
        XCTAssertEqual(lineup.last?.isFallback, true)
    }

    func testLineupSkipsMuchHeavierAlternates() {
        let primary = candidate(1, seeders: 3)
        let heavy = TorrentCandidate(
            infoHash: InfoHash(String(format: "%040X", 9))!, title: "Ремукс", tracker: .rutracker,
            magnet: "magnet:?xt=urn:btih:\(String(format: "%040X", 9))", sizeBytes: 90_000_000_000,
            seeders: 400, leechers: 0, parsed: ParsedRelease()
        )
        let lineup = RaceLineup.make(primary: primary, alternates: [heavy, candidate(2, seeders: 50)], reserves: [heavy])
        XCTAssertFalse(lineup.contains { $0.candidate.infoHash == heavy.infoHash }, "90 ГБ вместо 2 ГБ — не запасная")
        XCTAssertEqual(lineup.count, 2)
    }

    func testLineupNeverRepeatsTheSameTorrent() {
        let same = candidate(1, seeders: 2)
        let lineup = RaceLineup.make(primary: same, alternates: [same], reserves: [same, candidate(2, seeders: 90)])
        XCTAssertEqual(Set(lineup.map(\.candidate.infoHash)).count, lineup.count)
    }

    // MARK: - Победитель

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

    func testDeadTorrentWithFilesIsNotTakenWhileThereIsTime() {
        // Раньше побеждала первая раздача со списком файлов, даже без
        // единого пира, — и загрузка стояла.
        let probes = [
            CandidateRace.Probe(index: 0, hasFiles: true, activePeers: 0, seeders: 0, speed: 0),
            CandidateRace.Probe(index: 1, hasFiles: false, activePeers: 0, seeders: 0, speed: 0),
        ]
        XCTAssertNil(CandidateRace.winner(probes, waited: 10))
        XCTAssertEqual(CandidateRace.winner(probes, waited: 30), 0, "в итоге берём что есть")
    }

    func testFallbackQualityWinsOnlyWhenChosenIsSilent() {
        let chosenAlive = [
            CandidateRace.Probe(index: 0, hasFiles: true, activePeers: 2, seeders: 1, speed: 0),
            CandidateRace.Probe(index: 1, hasFiles: true, activePeers: 7, seeders: 5, speed: 0, isFallback: true),
        ]
        XCTAssertEqual(CandidateRace.winner(chosenAlive, waited: 7), 0)

        let chosenDead = [
            CandidateRace.Probe(index: 0, hasFiles: true, activePeers: 0, seeders: 0, speed: 0),
            CandidateRace.Probe(index: 1, hasFiles: true, activePeers: 12, seeders: 9, speed: 0, isFallback: true),
        ]
        XCTAssertEqual(CandidateRace.winner(chosenDead, waited: 7), 1)
    }

    func testSwitchNeedsAClearAdvantage() {
        let current = CandidateRace.Probe(index: 0, hasFiles: true, activePeers: 3, seeders: 1, speed: 50_000)
        let slightly = CandidateRace.Probe(index: 1, hasFiles: true, activePeers: 5, seeders: 2, speed: 0)
        let clearly = CandidateRace.Probe(index: 2, hasFiles: true, activePeers: 15, seeders: 9, speed: 0)
        XCTAssertFalse(CandidateRace.shouldSwitch(from: current, to: slightly))
        XCTAssertTrue(CandidateRace.shouldSwitch(from: current, to: clearly))
    }

    // MARK: - Буфер

    func testFastTorrentStartsAfterAFewSecondsOfVideo() {
        let bitrate = 750_000.0 // Full HD серия, 2 ГБ на 45 минут
        XCTAssertTrue(BufferPolicy.enoughToStart(
            preloaded: 5_000_000, preloadSize: 16 << 20, speed: 3_000_000, bitrate: bitrate, waited: 3
        ))
    }

    func testSlowTorrentBuffersMore() {
        let bitrate = 750_000.0
        XCTAssertFalse(BufferPolicy.enoughToStart(
            preloaded: 5_000_000, preloadSize: 16 << 20, speed: 400_000, bitrate: bitrate, waited: 5
        ))
        XCTAssertTrue(BufferPolicy.enoughToStart(
            preloaded: 15_000_000, preloadSize: 16 << 20, speed: 400_000, bitrate: bitrate, waited: 20
        ))
    }

    func testHeavyFileIsCappedByEngineBuffer() {
        // 4K: 40 секунд фильма — больше, чем буфер движка. Ждать дольше
        // потолка бессмысленно.
        XCTAssertTrue(BufferPolicy.enoughToStart(
            preloaded: 14 << 20, preloadSize: 16 << 20, speed: 500_000, bitrate: 3_000_000, waited: 8
        ))
    }

    func testBitrateFromRuntime() {
        let rate = BufferPolicy.bitrate(fileBytes: 2_700_000_000, runtimeMinutes: 45, isEpisode: true)
        XCTAssertEqual(rate ?? 0, 1_000_000, accuracy: 1)
    }

    func testTooSlowOnlyAfterPeersHadTime() {
        XCTAssertFalse(BufferPolicy.isTooSlow(speed: 0, bitrate: 1_000_000, waited: 4))
        XCTAssertTrue(BufferPolicy.isTooSlow(speed: 200_000, bitrate: 1_000_000, waited: 12))
        XCTAssertFalse(BufferPolicy.isTooSlow(speed: 900_000, bitrate: 1_000_000, waited: 12))
    }
}
