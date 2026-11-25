import Foundation
import Synchronization
import GrainCore

/// Одинаковые серверы-зеркала: какой ответил, с того и начинаем.
///
/// Публичный JacRed — чужой бесплатный сервер, он пропадает на минуты.
/// Список зеркал опрашивается по очереди, начиная с того, что ответил в
/// прошлый раз; рабочий запоминается между запусками.
public struct MirroredIndexer: Indexer, Sendable {
    public let mirrors: [any Indexer]
    public let route: IndexerRoute
    public var id: String { mirrors.first?.id ?? "none" }
    public var displayName: String { mirrors.first?.displayName ?? "—" }

    public init(_ mirrors: [any Indexer], route: IndexerRoute) {
        self.mirrors = mirrors
        self.route = route
    }

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        let start = min(route.preferred, max(0, mirrors.count - 1))
        let order = [start] + mirrors.indices.filter { $0 != start }
        var firstError: Error?
        var answered: Int?
        for index in order {
            do {
                let found = try await mirrors[index].search(query)
                if answered == nil { answered = index }
                if !found.isEmpty {
                    route.prefer(index)
                    return found
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        // Ничего не нашлось, но кто-то ответил — сервер жив, раздач нет.
        if let answered {
            route.prefer(answered)
            return []
        }
        if let firstError { throw firstError }
        return []
    }

    public func health() async -> IndexerHealth {
        await mirrors[min(route.preferred, max(0, mirrors.count - 1))].health()
    }
}

/// Какое зеркало ответило последним. Помнится между запусками.
public final class IndexerRoute: Sendable {
    private let state: Mutex<Int>
    private let storageKey: String?

    public init(storageKey: String? = "indexerMirror") {
        self.storageKey = storageKey
        state = Mutex(storageKey.map { UserDefaults.standard.integer(forKey: $0) } ?? 0)
    }

    public var preferred: Int { state.withLock { $0 } }

    func prefer(_ index: Int) {
        let changed = state.withLock { value -> Bool in
            defer { value = index }
            return value != index
        }
        if changed, let storageKey { UserDefaults.standard.set(index, forKey: storageKey) }
    }
}
