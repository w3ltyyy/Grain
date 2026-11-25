import XCTest
import GrainCore
@testable import GrainTorrent

/// Разбор настоящих ответов движка и поведение клиента.
///
/// Фикстуры сняты с работающего TorrServer в симуляторе, а не выдуманы:
/// у раздачи ключи в `snake_case`, у состояния кэша — в `PascalCase`,
/// и на глаз такое не угадывается.
final class ClientTests: XCTestCase {

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: "json")
        )
        return try Data(contentsOf: url)
    }

    // MARK: - Разбор живых ответов

    func testDecodesWorkingTorrent() throws {
        let torrent = try JSONDecoder().decode(EngineTorrent.self, from: fixture("torrent-working"))

        XCTAssertEqual(torrent.status, .working)
        XCTAssertEqual(torrent.statusText, "Torrent working")
        XCTAssertEqual(torrent.name, "ubuntu-26.04-desktop-amd64.iso")
        XCTAssertEqual(torrent.totalSize, 6_518_974_464)
        XCTAssertEqual(torrent.files.count, 1)
        XCTAssertEqual(torrent.files.first?.id, 1)

        // Хеш приводится к одному регистру: движок отдаёт строчные буквы,
        // индексатор — прописные, и без нормализации они не совпадут.
        XCTAssertEqual(torrent.hash, torrent.hash.uppercased())
        XCTAssertNotNil(InfoHash(torrent.hash))
    }

    func testDecodesCacheState() throws {
        let cache = try JSONDecoder().decode(CacheState.self, from: fixture("cache-state"))

        XCTAssertEqual(cache.capacity, 67_108_864)
        XCTAssertEqual(cache.pieceLength, 262_144)
        XCTAssertEqual(cache.pieceCount, 24_868)
        XCTAssertEqual(cache.filled, 0)
        XCTAssertEqual(cache.fillRatio, 0)
        XCTAssertEqual(cache.torrent?.status, .working)
    }

    func testDecodesList() throws {
        let torrents = try JSONDecoder().decode([EngineTorrent].self, from: fixture("torrent-list"))
        XCTAssertEqual(torrents.count, 1)
    }

    /// Пока метаданные не получены, списка файлов в ответе нет вовсе —
    /// декодирование не должно на этом падать.
    func testDecodesTorrentWithoutFiles() throws {
        let json = #"{"hash":"abc","name":"x","stat":1,"stat_string":"Torrent getting info"}"#
        let torrent = try JSONDecoder().decode(EngineTorrent.self, from: Data(json.utf8))
        XCTAssertEqual(torrent.status, .gettingInfo)
        XCTAssertFalse(torrent.status.isReady)
        XCTAssertTrue(torrent.files.isEmpty)
    }

    /// Поля статистики у движка `omitempty` — их отсутствие значит ноль,
    /// а файл нулевой длины приходит без поля `length` вовсе.
    func testDecodesStatisticsAndZeroLengthFiles() throws {
        let json = """
        {"hash":"abc","name":"x","stat":3,"stat_string":"Torrent working",
         "download_speed":1523400.5,"active_peers":12,"total_peers":40,
         "connected_seeders":9,"preloaded_bytes":25165824,"preload_size":33554432,
         "file_stats":[{"id":1,"path":"movie.mkv","length":9000000000},
                       {"id":2,"path":"empty.txt"}]}
        """
        let torrent = try JSONDecoder().decode(EngineTorrent.self, from: Data(json.utf8))
        XCTAssertEqual(torrent.activePeers, 12)
        XCTAssertEqual(torrent.connectedSeeders, 9)
        XCTAssertEqual(torrent.downloadSpeed, 1_523_400.5, accuracy: 0.1)
        XCTAssertEqual(torrent.preloadProgress, 0.75, accuracy: 0.001)
        XCTAssertEqual(torrent.files.count, 2)
        XCTAssertEqual(torrent.files[1].length, 0)

        let fresh = try JSONDecoder().decode(EngineTorrent.self, from: fixture("torrent-working"))
        XCTAssertEqual(fresh.activePeers, 0)
        XCTAssertEqual(fresh.preloadProgress, 0)
    }

    // MARK: - Отбор файлов

    func testPlayableFilesSkipSamplesAndSubtitles() throws {
        let json = """
        {"hash":"abc","name":"Сериал","stat":3,"stat_string":"Torrent working","file_stats":[
          {"id":1,"path":"Season 1/S01E02.mkv","length":2000000000},
          {"id":2,"path":"Season 1/S01E10.mkv","length":2000000000},
          {"id":3,"path":"Season 1/S01E01.mkv","length":2000000000},
          {"id":4,"path":"Sample/sample.mkv","length":50000000},
          {"id":5,"path":"Season 1/S01E01.srt","length":40000},
          {"id":6,"path":"cover.jpg","length":300000}
        ]}
        """
        let torrent = try JSONDecoder().decode(EngineTorrent.self, from: Data(json.utf8))

        // Сэмпл, субтитры и обложка не должны попасть в список серий.
        XCTAssertEqual(torrent.playableFiles.map(\.id), [3, 1, 2])
        XCTAssertEqual(torrent.subtitleFiles.map(\.id), [5])

        // Естественная сортировка, а не лексикографическая: иначе
        // десятая серия встанет между первой и второй.
        XCTAssertEqual(
            torrent.playableFiles.map(\.name),
            ["S01E01.mkv", "S01E02.mkv", "S01E10.mkv"]
        )
    }

    // MARK: - Адрес потока

    func testStreamURLCarriesFileNameForThePlayer() {
        let client = TorrServerClient(port: 8090)
        let url = client.streamURL(
            hash: "DAFC8C076CA2F3ED376EEAE7C76A0D6BE2415C45",
            fileID: 2,
            name: "S01E02.mkv"
        )
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("http://127.0.0.1:8090/stream/"))
        // Расширение в пути нужно плееру: и VLCKit, и AVPlayer выбирают
        // демультиплексор по нему.
        XCTAssertTrue(text.contains("S01E02.mkv"))
        XCTAssertTrue(text.contains("link=dafc8c076ca2f3ed376eeae7c76a0d6be2415c45"))
        XCTAssertTrue(text.contains("index=2"))
        XCTAssertTrue(text.contains("play"))
    }

    // MARK: - Клиент против поддельного сервера

    func testClientParsesAddResponse() async throws {
        let session = MockProtocol.makeSession()
        MockProtocol.handler = { _ in
            (200, try! self.fixture("torrent-working"))
        }
        let client = TorrServerClient(port: 9999, session: session)
        let torrent = try await client.add(link: "magnet:?xt=urn:btih:dafc")
        XCTAssertEqual(torrent.status, .working)
    }

    func testClientSurfacesHTTPErrors() async {
        let session = MockProtocol.makeSession()
        MockProtocol.handler = { _ in (404, Data(#"{"error":"not found"}"#.utf8)) }
        let client = TorrServerClient(port: 9999, session: session)

        do {
            _ = try await client.torrent(hash: "abc")
            XCTFail("ожидалась ошибка")
        } catch let error as TorrServerClient.ClientError {
            guard case .http(let status, _) = error else { return XCTFail("не та ошибка") }
            XCTAssertEqual(status, 404)
            XCTAssertEqual(error.message, "Движок ответил ошибкой 404")
        } catch {
            XCTFail("не та ошибка: \(error)")
        }
    }

    /// Ожидание готовности должно прекращаться по сроку, а не висеть:
    /// раздача без пиров не получит метаданные никогда.
    func testWaitUntilReadyGivesUp() async throws {
        let session = MockProtocol.makeSession()
        MockProtocol.handler = { _ in
            (200, Data(#"{"hash":"abc","name":"x","stat":1,"stat_string":"getting info"}"#.utf8))
        }
        let client = TorrServerClient(port: 9999, session: session)

        let started = Date()
        let torrent = try await client.waitUntilReady(hash: "abc", timeout: 1, poll: 0.2)
        XCTAssertEqual(torrent.status, .gettingInfo)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testSettingsAreSentWithEngineKeyNames() async throws {
        let session = MockProtocol.makeSession()
        nonisolated(unsafe) var sent: [String: Any]?
        MockProtocol.handler = { request in
            sent = request.bodyObject
            return (200, Data("{}".utf8))
        }
        let client = TorrServerClient(port: 9999, session: session)
        try await client.applySettings(
            .mobileDefaults(for: .phone, cachePath: "/tmp/cache", cellular: true)
        )

        let sets = try XCTUnwrap(sent?["sets"] as? [String: Any])
        XCTAssertEqual(sets["DisableUpload"] as? Bool, true)
        XCTAssertEqual(sets["UseDisk"] as? Bool, true)
        XCTAssertEqual(sets["EnableBonjour"] as? Bool, false)
        XCTAssertEqual(sets["ConnectionsLimit"] as? Int, 25)
        // Кэш на телефоне 384 МБ: 4 % — те же ~16 МБ преднабора.
        XCTAssertEqual(sets["CacheSize"] as? Int, 384 << 20)
        XCTAssertEqual(sets["PreloadCache"] as? Int, 4)
        XCTAssertEqual(sets["ResponsiveMode"] as? Bool, true)
        XCTAssertEqual(sets["RetrackersMode"] as? Int, 1)
        XCTAssertEqual(sets["DownloadRateLimit"] as? Int, 8 * 1024, "у движка килобайты")
    }

    func testWiFiUploadsALittleSoPeersDoNotChokeUs() {
        let wifi = EngineSettings.mobileDefaults(for: .phone, cachePath: "/tmp/cache", cellular: false)
        XCTAssertFalse(wifi.disableUpload)
        XCTAssertGreaterThan(wifi.uploadRateLimit, 0)
        XCTAssertEqual(wifi.wireRepresentation["UploadRateLimit"] as? Int, wifi.uploadRateLimit)
        XCTAssertEqual(wifi.downloadRateLimit, 0)
    }

    /// Движок заменяет конфигурацию целиком, поэтому чужие ключи должны
    /// вернуться к нему нетронутыми, а свои — перезаписать текущие.
    func testSettingsAreMergedOverCurrentOnes() async throws {
        let session = MockProtocol.makeSession()
        nonisolated(unsafe) var sent: [String: Any]?
        MockProtocol.handler = { request in
            let body = request.bodyObject
            if body?["action"] as? String == "get" {
                return (200, Data(#"{"RetrackersMode":0,"SslPort":8091,"FriendlyName":"x"}"#.utf8))
            }
            sent = body
            return (200, Data("{}".utf8))
        }
        let client = TorrServerClient(port: 9999, session: session)
        try await client.applySettings(.mobileDefaults(for: .phone, cachePath: "/tmp/cache"))

        let sets = try XCTUnwrap(sent?["sets"] as? [String: Any])
        XCTAssertEqual(sets["SslPort"] as? Int, 8091)
        XCTAssertEqual(sets["FriendlyName"] as? String, "x")
        XCTAssertEqual(sets["RetrackersMode"] as? Int, 1)
        XCTAssertEqual(sets["EnableIPv6"] as? Bool, true)
    }

    func testMagnetWithoutTrackersGetsPublicOnes() {
        let magnet = "magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10&dn=Sintel"
        let enriched = PublicTrackers.enrich(magnet)
        XCTAssertTrue(enriched.hasPrefix(magnet))
        XCTAssertTrue(enriched.contains("&tr=http%3A%2F%2Ftracker.opentrackr.org%3A1337%2Fannounce"))
        XCTAssertEqual(enriched.components(separatedBy: "&tr=").count - 1, PublicTrackers.all.count)
    }

    func testExistingTrackersAreNotDuplicated() {
        let magnet = "magnet:?xt=urn:btih:abc&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337%2Fannounce"
        let enriched = PublicTrackers.enrich(magnet)
        XCTAssertEqual(enriched.components(separatedBy: "udp%3A%2F%2Ftracker.opentrackr.org").count - 1, 1)
        XCTAssertTrue(enriched.contains("http%3A%2F%2Ftracker.opentrackr.org"))
        XCTAssertEqual(PublicTrackers.enrich("https://example.com/a.torrent"), "https://example.com/a.torrent")
    }
}

/// Поддельный сервер на уровне URLProtocol: настоящие сокеты в тестах
/// не нужны и делают их хрупкими.
final class MockProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, data) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLRequest {
    /// URLProtocol не отдаёт `httpBody` для потоковых запросов, поэтому
    /// тело достаётся из потока.
    var bodyObject: [String: Any]? {
        let data: Data?
        if let body = httpBody {
            data = body
        } else if let stream = httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = Data()
            let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { chunk.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(chunk, maxLength: 4096)
                if read <= 0 { break }
                buffer.append(chunk, count: read)
            }
            data = buffer
        } else {
            data = nil
        }
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
