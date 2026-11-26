import Foundation

/// Бот поддержки в Telegram: помощь, источники и приём отчётов об ошибке.
///
/// Имя бота и адрес приёма отчётов задаются в настройках сборки
/// (`GRAIN_SUPPORT_BOT`, `GRAIN_REPORT_URL`); пустое значение выключает
/// соответствующую кнопку.
enum TelegramSupport {
    static let bot = (Bundle.main.object(forInfoDictionaryKey: "GrainSupportBot") as? String ?? "")
        .trimmingCharacters(in: .whitespaces)
    static let reportEndpoint: URL? = (Bundle.main.object(forInfoDictionaryKey: "GrainReportURL") as? String)
        .flatMap { $0.isEmpty ? nil : URL(string: $0) }

    static var isAvailable: Bool { !bot.isEmpty }
    static var canSendReports: Bool { isAvailable && reportEndpoint != nil }

    /// Ссылка на бота, при необходимости — сразу в раздел (`help`, `sources`…).
    static func link(_ section: String? = nil) -> URL? {
        guard isAvailable else { return nil }
        var text = "https://t.me/\(bot)"
        if let section { text += "?start=\(section)" }
        return URL(string: text)
    }

    enum Failure: Error { case unavailable, rejected }

    /// Отправляет файл отчёта на сервер бота и возвращает ссылку, по которой
    /// бот примет его в чате. Ссылка действует час.
    static func upload(report file: URL) async throws -> URL {
        guard let endpoint = reportEndpoint, isAvailable else { throw Failure.unavailable }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        let body = try Data(contentsOf: file)
        let (data, response) = try await AppNetwork.session.upload(for: request, from: body)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = object["code"] as? String,
              code.range(of: #"^[A-Za-z0-9_-]{8,40}$"#, options: .regularExpression) != nil,
              let url = link("r_\(code)")
        else { throw Failure.rejected }
        return url
    }
}
