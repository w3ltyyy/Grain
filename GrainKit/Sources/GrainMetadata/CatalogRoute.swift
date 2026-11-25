import Foundation
import Synchronization

/// Путь до каталога: адрес API и адрес картинок.
public struct CatalogMirror: Sendable, Hashable {
    public let id: String
    public let api: URL
    public let images: URL

    public init(id: String, api: URL, images: URL) {
        self.id = id
        self.api = api
        self.images = images
    }

    /// TMDB напрямую.
    public static let direct = CatalogMirror(
        id: "direct",
        api: URL(string: "https://api.themoviedb.org/3/")!,
        images: URL(string: "https://image.tmdb.org/t/p/")!
    )
    /// Свой прокси: пересылает запросы в TMDB как есть. Адрес задаётся при
    /// сборке; не задан — пути нет.
    public static let grain: CatalogMirror? = {
        guard let address = Bundle.main.object(forInfoDictionaryKey: "GrainCatalogProxy") as? String,
              let base = URL(string: address), base.host != nil else { return nil }
        return CatalogMirror(
            id: "grain",
            api: base.appendingPathComponent("3", isDirectory: true),
            images: base.appendingPathComponent("t/p", isDirectory: true)
        )
    }()
    /// Зеркала сообщества Lampa — последний запасной путь: чужие серверы
    /// живут непредсказуемо.
    public static let lampa = CatalogMirror(
        id: "lampa",
        api: URL(string: "https://apitmdb.cub.best/3/")!,
        images: URL(string: "https://imagetmdb.com/t/p/")!
    )

    public static let all: [CatalogMirror] = [.direct, grain, .lampa].compactMap { $0 }
}

/// Какой путь до каталога сейчас работает.
///
/// Из России TMDB без VPN часто не открывается: запрос висит до таймаута
/// или обрывается. Клиент пробует пути по очереди — напрямую, через свой
/// прокси, через зеркало, — и запоминает тот, что ответил: следующие
/// запросы, картинки и следующий запуск идут сразу по нему.
public final class CatalogRoute: Sendable {
    public let mirrors: [CatalogMirror]
    private let state: Mutex<State>
    private let handler = Mutex<(@Sendable (CatalogMirror) -> Void)?>(nil)
    private let storageKey: String?

    private struct State {
        var index: Int
        /// Путь уже отвечал в этом запуске — ему можно дать полный таймаут.
        var confirmed: Bool
    }

    /// - Parameter storageKey: где помнить рабочий путь между запусками;
    ///   `nil` — не помнить.
    public init(mirrors: [CatalogMirror] = CatalogMirror.all, storageKey: String? = "catalogMirror") {
        self.mirrors = mirrors
        self.storageKey = storageKey
        let saved = storageKey.flatMap { UserDefaults.standard.string(forKey: $0) }
        let index = saved.flatMap { id in mirrors.firstIndex { $0.id == id } } ?? 0
        state = Mutex(State(index: index, confirmed: false))
    }

    public var current: CatalogMirror { mirrors[state.withLock { $0.index }] }

    /// Путь сменился — например, чтобы переключить картинки на тот же.
    public func onChange(_ handler: @escaping @Sendable (CatalogMirror) -> Void) {
        self.handler.withLock { $0 = handler }
    }

    /// Порядок попыток: сначала текущий путь, потом остальные по списку.
    func attempts() -> [(index: Int, mirror: CatalogMirror, confirmed: Bool)] {
        let (start, confirmed) = state.withLock { ($0.index, $0.confirmed) }
        var order = [start]
        order += mirrors.indices.filter { $0 != start }
        return order.enumerated().map { position, index in
            (index, mirrors[index], position == 0 && confirmed)
        }
    }

    func succeeded(_ index: Int) {
        let changed = state.withLock { state -> Bool in
            let changed = state.index != index
            state.index = index
            state.confirmed = true
            return changed
        }
        guard changed else { return }
        if let storageKey { UserDefaults.standard.set(mirrors[index].id, forKey: storageKey) }
        handler.withLock { $0 }?(mirrors[index])
    }
}
