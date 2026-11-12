import XCTest
@testable import GrainMetadata

/// Из России TMDB без VPN часто не открывается: клиент должен сам уйти
/// на следующий путь и запомнить его.
final class CatalogRouteTests: XCTestCase {
    private let dead = CatalogMirror(id: "dead", api: URL(string: "https://dead.test/3/")!, images: URL(string: "https://dead.test/t/p/")!)
    private let broken = CatalogMirror(id: "broken", api: URL(string: "https://broken.test/3/")!, images: URL(string: "https://broken.test/t/p/")!)
    private let alive = CatalogMirror(id: "alive", api: URL(string: "https://alive.test/3/")!, images: URL(string: "https://alive.test/t/p/")!)

    override func tearDown() {
        StubProtocol.hosts = [:]
        super.tearDown()
    }

    private var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    func testFallsThroughDeadAndBrokenMirrorsAndRemembers() async throws {
        StubProtocol.hosts = [
            "dead.test": .failure,
            "broken.test": .status(502),
            "alive.test": .status(200),
        ]
        let route = CatalogRoute(mirrors: [dead, broken, alive], storageKey: nil)
        let switched = Mutex<String?>(nil)
        route.onChange { mirror in switched.withLock { $0 = mirror.id } }
        let client = TMDBClient(token: "t", route: route, session: session)

        let items = try await client.trending()
        XCTAssertEqual(items.count, 0)
        XCTAssertEqual(route.current.id, "alive")
        XCTAssertEqual(switched.withLock { $0 }, "alive")

        // Следующий запрос — сразу по рабочему пути.
        StubProtocol.requested = []
        _ = try await client.trending()
        XCTAssertEqual(StubProtocol.requested, ["alive.test"])
    }

    func testCatalogErrorsAreNotRetriedElsewhere() async {
        StubProtocol.hosts = ["dead.test": .status(401), "alive.test": .status(200)]
        let route = CatalogRoute(mirrors: [dead, alive], storageKey: nil)
        let client = TMDBClient(token: "t", route: route, session: session)
        do {
            _ = try await client.trending()
            XCTFail("ожидалась ошибка ключа")
        } catch {
            XCTAssertEqual(error as? TMDBClient.TMDBError, .unauthorized)
        }
        XCTAssertEqual(route.current.id, "dead")
    }
}

import Synchronization

private final class StubProtocol: URLProtocol {
    enum Reply { case failure, status(Int) }
    nonisolated(unsafe) static var hosts: [String: Reply] = [:]
    nonisolated(unsafe) static var requested: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.requested.append(host)
        switch Self.hosts[host] ?? .failure {
        case .failure:
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case .status(let code):
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"page":1,"results":[]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
