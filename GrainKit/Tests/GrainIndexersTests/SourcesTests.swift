import XCTest
import GrainCore
import GrainRelease
@testable import GrainIndexers

/// Источники, которые добавляет пользователь: разбор ответов и адресов.
final class SourcesTests: XCTestCase {

    private let movie = IndexerQuery(imdbID: "tt0000001", title: "Фильм", originalTitle: "Big Film", year: 2024)
    private let show = IndexerQuery(imdbID: "tt0000002", title: "Сериал", originalTitle: "Big Show", year: 2020, season: 2, mediaType: .series, episodesInSeason: 8)

    // MARK: - Адреса

    func testAddressIsNormalized() {
        XCTAssertEqual(SourceProbe.normalize(" example.com ")?.absoluteString, "https://example.com")
        XCTAssertEqual(SourceProbe.normalize("192.168.1.5:9117")?.absoluteString, "http://192.168.1.5:9117")
        XCTAssertEqual(SourceProbe.normalize("stremio://addon.example/manifest.json")?.absoluteString, "https://addon.example/manifest.json")
        XCTAssertEqual(SourceProbe.normalize("stremio://192.168.1.5:7000/manifest.json")?.absoluteString, "http://192.168.1.5:7000/manifest.json")
        XCTAssertEqual(SourceProbe.normalize("nas:9117")?.absoluteString, "http://nas:9117")
        XCTAssertEqual(SourceProbe.normalize("172.20.0.2:9117")?.scheme, "http")
        XCTAssertEqual(SourceProbe.normalize("172.40.0.2")?.scheme, "https")
        XCTAssertNil(SourceProbe.normalize(""))
        XCTAssertNil(SourceProbe.normalize("ftp://example.com"))
    }

    func testStremioManifestNeedsStreams() {
        XCTAssertEqual(SourceProbe.stremioName(Data(#"{"name":"Test","resources":["stream"]}"#.utf8)), "Test")
        XCTAssertEqual(SourceProbe.stremioName(Data(#"{"name":"T","resources":[{"name":"stream"}]}"#.utf8)), "T")
        XCTAssertNil(SourceProbe.stremioName(Data(#"{"name":"T","resources":["catalog"]}"#.utf8)))
    }

    func testEndpointsCoverJackettRoot() {
        let endpoints = TorznabIndexer.endpoints(for: URL(string: "http://localhost:9117")!).map(\.path)
        XCTAssertTrue(endpoints.contains("/api/v2.0/indexers/all/results/torznab/api"))
        let ready = URL(string: "http://localhost:9696/1/api")!
        XCTAssertEqual(TorznabIndexer.endpoints(for: ready), [ready])
    }

    // MARK: - Torznab

    func testTorznabFeed() throws {
        let xml = """
        <?xml version="1.0"?><rss xmlns:torznab="http://torznab.com/schemas/2015/feed"><channel>
        <item><title>Big.Film.2024.1080p.WEB-DL.H264-GRP</title><size>2000000000</size>
        <jackettindexer id="lab">Lab</jackettindexer>
        <link>http://localhost/dl/1</link>
        <torznab:attr name="seeders" value="12"/><torznab:attr name="peers" value="15"/>
        <torznab:attr name="infohash" value="70BDA67CE708384C254F8DD8367672876E0DD756"/></item>
        </channel></rss>
        """
        let items = try TorznabParser.parse(Data(xml.utf8))
        XCTAssertEqual(items.count, 1)
        let candidate = try XCTUnwrap(TorznabIndexer(baseURL: URL(string: "http://localhost")!, apiKey: nil).convert(items[0], query: movie))
        XCTAssertEqual(candidate.seeders, 12)
        XCTAssertEqual(candidate.leechers, 3)
        XCTAssertEqual(candidate.parsed.resolution, .fhd1080)
        XCTAssertTrue(candidate.magnet.hasPrefix("magnet:?xt=urn:btih:70BDA67C"))
    }

    func testTorznabErrorIsUnauthorized() {
        XCTAssertThrowsError(try TorznabParser.parse(Data(#"<error code="100" description="Invalid API Key"/>"#.utf8))) {
            XCTAssertEqual($0 as? IndexerError, .unauthorized)
        }
    }

    func testForeignReleasesAreFilteredOut() {
        let titles = TorznabIndexer.titles(for: movie)
        XCTAssertTrue(TorznabIndexer.matches("Big.Film.2024.2160p", query: movie, titles: titles))
        XCTAssertTrue(TorznabIndexer.matches("Фильм / Big Film (2024) BDRip", query: movie, titles: titles))
        XCTAssertFalse(TorznabIndexer.matches("Big.Film.1994.720p", query: movie, titles: titles))
        XCTAssertFalse(TorznabIndexer.matches("Bigger.Film.2024", query: movie, titles: titles))
    }

    func testTorrentFile() throws {
        let data = Data("d8:announce9:udp://a:14:infod6:lengthi1e4:name1:a6:pieces2:zzee".utf8)
        let info = try XCTUnwrap(TorrentFileInfo(data))
        XCTAssertEqual(info.hash.count, 40)
        XCTAssertEqual(info.trackers, ["udp://a:1"])
        XCTAssertEqual(info.name, "a")
        XCTAssertEqual(info.size, 1)
        XCTAssertNil(TorrentFileInfo(Data("<html>".utf8)))
        XCTAssertNil(TorrentFileInfo(Data("d4:infod99999999:".utf8)))
        XCTAssertNil(TorrentFileInfo(Data()))
        // Обрезанный файл и раздача только второй версии.
        XCTAssertNil(TorrentFileInfo(data.dropLast(2)))
        XCTAssertNil(TorrentFileInfo(Data("d4:infod6:lengthi1e4:name1:aee".utf8)))
    }

    func testTorrentFileWithSeveralFiles() throws {
        let files = "l" + "d6:lengthi100e4:pathl1:aee" + "d6:lengthi23e4:pathl1:bee" + "e"
        let data = Data(("d13:announce-listll9:udp://a:1el9:udp://b:19:udp://a:1ee" +
            "4:infod5:files\(files)4:name3:Кa6:pieces1:z" + "e8:url-list16:http://seed/file" + "e").utf8)
        let info = try XCTUnwrap(TorrentFileInfo(data))
        XCTAssertEqual(info.size, 123)
        XCTAssertEqual(info.trackers, ["udp://a:1", "udp://b:1"])
        XCTAssertEqual(info.name, "Кa")
        let magnet = MagnetLink.make(hash: InfoHash(info.hash)!, name: "x", trackers: info.trackers, webSeeds: info.webSeeds)
        XCTAssertTrue(magnet.contains("&tr=udp%3A%2F%2Fb%3A1"))
        XCTAssertTrue(magnet.contains("&ws=http"))
    }

    // MARK: - Stremio

    private func stream(_ hash: Character, _ title: String, name: String = "Addon\n1080p") -> StremioIndexer.Stream {
        let json = ["name": name, "title": title, "infoHash": String(repeating: hash, count: 40), "sources": ["tracker:udp://a:1", "dht:x"]] as [String: Any]
        return try! JSONDecoder().decode(StremioIndexer.Stream.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testStremioStream() throws {
        let indexer = StremioIndexer(baseURL: URL(string: "https://addon.example")!)
        let item = try XCTUnwrap(indexer.convert(stream("a", "Big Film 2024\n👤 120 💾 2.5 GB ⚙️ Lab"), season: nil, query: movie))
        XCTAssertEqual(item.seeders, 120)
        XCTAssertEqual(item.sizeBytes, 2_500_000_000)
        XCTAssertEqual(item.tracker.rawValue, "lab")
        XCTAssertEqual(item.parsed.resolution, .fhd1080)
        XCTAssertTrue(item.magnet.contains("&tr=udp%3A%2F%2Fa%3A1"))
    }

    /// Пак сезона приходит в ответе на каждую серию — это одна раздача.
    func testSeasonPackIsMerged() {
        let indexer = StremioIndexer(baseURL: URL(string: "https://addon.example")!)
        let pack = stream("b", "Big Show S02 1080p\n👤 10 💾 1 GB ⚙️ Lab")
        let single = stream("c", "Big Show S02E03 1080p\n👤 5 💾 2 GB ⚙️ Lab")
        let merged = indexer.mergePacks([(1, pack), (2, pack), (3, pack), (3, single)], season: 2, query: show)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].parsed.episodes, 1...3)
        XCTAssertEqual(merged[0].sizeBytes, 3_000_000_000)
        XCTAssertEqual(merged[1].parsed.episodes, 3...3)
        XCTAssertFalse(WatchOptionsBuilder.covers(merged[1], season: 2, episode: 1))
    }

    // MARK: - Вместе

    private struct Stub: Indexer {
        let id = "stub", displayName = "stub"
        let result: Result<[TorrentCandidate], IndexerError>
        func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] { try result.get() }
        func health() async -> IndexerHealth { IndexerHealth(isReachable: true, requiresAPIKey: false, version: nil, databaseUpdatedAt: nil) }
    }

    private func candidate(_ hash: Character) -> TorrentCandidate {
        TorrentCandidate(infoHash: InfoHash(String(repeating: hash, count: 40))!, title: "Big.Film.2024", tracker: Tracker("lab"),
                         magnet: "magnet:?xt=urn:btih:\(hash)", sizeBytes: Int64(hash.asciiValue!) * 1_000_000_000, seeders: 1, leechers: 0, parsed: ParsedRelease())
    }

    func testAggregateMergesAndSurvivesFailure() async throws {
        let found = try await AggregateIndexer([
            Stub(result: .success([candidate("a"), candidate("b")])),
            Stub(result: .failure(.unauthorized)),
            Stub(result: .success([candidate("b")])),
        ]).search(movie)
        XCTAssertEqual(Set(found.map(\.infoHash.value)).count, 2)
        XCTAssertEqual(found.count, 2)
    }

    func testAggregateWithoutSources() async {
        do {
            _ = try await AggregateIndexer([]).search(movie)
            XCTFail("должно сообщить, что источников нет")
        } catch { XCTAssertEqual(error as? IndexerError, .noSources) }
    }

    func testSourceTrackersAreAddedOnce() {
        let magnet = MagnetLink.adding(["udp://a:1", "udp://b:2"], to: "magnet:?xt=urn:btih:x&tr=udp%3A%2F%2Fa%3A1")
        XCTAssertEqual(magnet.components(separatedBy: "&tr=").count, 3)
        XCTAssertEqual(MagnetLink.adding(["udp://a:1"], to: "https://x/file.torrent"), "https://x/file.torrent")
    }

    func testInternationalReleaseIsOriginal() {
        var foreign = candidate("a")
        foreign.title = "Big.Film.2024.1080p.WEB-DL"
        let options = WatchOptionsBuilder().build(from: [foreign])
        XCTAssertEqual(options.voices.first?.identity.group, .original)
    }
}
