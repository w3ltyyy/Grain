import Foundation
import Network

/// Сетевая сессия для каталога, индексатора и картинок.
///
/// Движок сюда не относится: он слушает петлю, и ему прокси не нужен.
enum AppNetwork {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Постеры — основной трафик приложения, и тянуть их заново при
        // каждом открытии ленты незачем.
        configuration.urlCache = URLCache(
            memoryCapacity: 40 << 20,
            diskCapacity: 300 << 20,
            directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Images", isDirectory: true)
        )
        configuration.requestCachePolicy = .useProtocolCachePolicy
        applyDevelopmentProxy(to: configuration)
        return URLSession(configuration: configuration)
    }()

    /// Прокси для разработки в симуляторе.
    ///
    /// Если на Mac поднят VPN в режиме туннеля, у системного резолвера не
    /// остаётся DNS-серверов, и сетевой стек симулятора не находит ни один
    /// хост, хотя сам Mac в сети. Через локальный прокси VPN-клиента имена
    /// разрешаются уже на стороне Mac. Включается переменной окружения
    /// `GRAIN_DEV_PROXY=127.0.0.1:10809` и существует только в отладочной
    /// сборке для симулятора — в релизе и на телефоне этого кода нет.
    private static func applyDevelopmentProxy(to configuration: URLSessionConfiguration) {
        #if DEBUG && targetEnvironment(simulator)
        guard let value = ProcessInfo.processInfo.environment["GRAIN_DEV_PROXY"],
              let separator = value.lastIndex(of: ":"),
              let port = NWEndpoint.Port(String(value[value.index(after: separator)...]))
        else { return }
        let host = NWEndpoint.Host(String(value[..<separator]))
        configuration.proxyConfigurations = [
            ProxyConfiguration(httpCONNECTProxy: .hostPort(host: host, port: port))
        ]
        #endif
    }
}
