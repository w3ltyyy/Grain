import XCTest
@testable import GrainTorrent

#if os(iOS)

/// Снимает настоящие формы ответов встроенного TorrServer.
///
/// Нужен потому, что документированного описания API у проекта нет, а
/// писать модели по догадкам — верный способ получить молчаливые ошибки
/// декодирования. Тест ничего не утверждает про содержимое: он печатает
/// ответы, по которым потом пишется клиент.
final class APIShapeTests: XCTestCase {

    private var engine: TorrentEngine!
    private var port: Int = 0

    override func setUp() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("grain-api-\(UUID().uuidString)")
        engine = TorrentEngine(dataDirectory: directory, preferredPort: 18200)
        port = try await engine.start()
    }

    override func tearDown() async throws {
        await engine.stop()
    }

    private func get(_ path: String) async -> String {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return "<плохой url>" }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request)
        else { return "<нет ответа>" }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        return "[\(code)] " + (String(data: data, encoding: .utf8) ?? "<не текст>")
    }

    private func post(_ path: String, _ body: [String: Any]) async -> String {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return "<плохой url>" }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request)
        else { return "<нет ответа>" }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        return "[\(code)] " + (String(data: data, encoding: .utf8) ?? "<не текст>")
    }

    func testDumpAPIShapes() async throws {
        func show(_ label: String, _ value: String) {
            print("\n───── \(label) ─────\n\(value.prefix(1400))")
        }

        show("GET /echo", await get("/echo"))
        show("POST /settings {get}", await post("/settings", ["action": "get"]))
        show("POST /torrents {list}", await post("/torrents", ["action": "list"]))

        // Ubuntu — легальная раздача с живыми сидами, годится как проба.
        let magnet = "magnet:?xt=urn:btih:5820b598b04de976317bdf261e8b17b1057106a9"
            + "&dn=ubuntu-24.04.1-desktop-amd64.iso"
            + "&tr=https%3A%2F%2Ftorrent.ubuntu.com%2Fannounce"
        show("POST /torrents {add}", await post("/torrents", [
            "action": "add", "link": magnet, "save_to_db": false,
        ]))

        try? await Task.sleep(for: .seconds(12))

        let hash = "5820B598B04DE976317BDF261E8B17B1057106A9"
        show("POST /torrents {get}", await post("/torrents", ["action": "get", "hash": hash]))
        show("POST /cache {get}", await post("/cache", ["action": "get", "hash": hash]))
        show("GET /ffp", await get("/ffp/\(hash)/1"))

        _ = await post("/torrents", ["action": "rem", "hash": hash])
    }
}

#endif
