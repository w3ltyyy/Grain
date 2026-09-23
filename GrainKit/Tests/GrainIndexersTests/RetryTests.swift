import XCTest
import GrainCore
@testable import GrainIndexers

/// Обрыв соединения на телефоне — не повод показывать ошибку: запрос
/// повторяется, и зритель видит раздачи.
final class RetryTests: XCTestCase {

    final class FlakyProtocol: URLProtocol {
        nonisolated(unsafe) static var failuresLeft = 0
        nonisolated(unsafe) static var calls = 0

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.calls += 1
            if Self.failuresLeft > 0 {
                Self.failuresLeft -= 1
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func indexer() -> JacRedIndexer {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FlakyProtocol.self]
        return JacRedIndexer(baseURL: URL(string: "https://example.org")!, session: URLSession(configuration: configuration))
    }

    private let query = IndexerQuery(imdbID: "tt0903747", title: "Во все тяжкие", mediaType: .series)

    func testLostConnectionIsRetried() async throws {
        FlakyProtocol.failuresLeft = 1
        FlakyProtocol.calls = 0
        let results = try await indexer().search(query)
        XCTAssertTrue(results.isEmpty)
        XCTAssertGreaterThan(FlakyProtocol.calls, 1)
    }

    func testPersistentFailureExplainsWhy() async {
        FlakyProtocol.failuresLeft = 100
        do {
            _ = try await indexer().search(query)
            XCTFail("должна быть ошибка")
        } catch let error as IndexerError {
            XCTAssertEqual(error.message, "Не удалось связаться с индексатором: соединение оборвалось")
        } catch {
            XCTFail("\(error)")
        }
    }
}
