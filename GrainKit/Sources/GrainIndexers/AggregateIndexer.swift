import Foundation
import GrainCore

/// Все включённые источники разом: выдача объединяется, повторы
/// схлопываются. Сбой одного источника поиск не роняет — ошибка видна,
/// только если не ответил никто.
public struct AggregateIndexer: Indexer, Sendable {
    public let id = "aggregate"
    public let displayName = "Grain"
    public let sources: [any Indexer]
    private let deduplicator = Deduplicator()

    public init(_ sources: [any Indexer]) {
        self.sources = sources
    }

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        guard !sources.isEmpty else { throw IndexerError.noSources }
        let results = await withTaskGroup(of: Result<[TorrentCandidate], Error>.self) { group in
            for source in sources {
                group.addTask {
                    do { return .success(try await source.search(query)) } catch { return .failure(error) }
                }
            }
            var list: [Result<[TorrentCandidate], Error>] = []
            for await result in group { list.append(result) }
            return list
        }
        try Task.checkCancellation()
        let found = results.compactMap { try? $0.get() }
        if found.isEmpty, case .failure(let error)? = results.first { throw error }
        let all = found.flatMap { $0 }
        return found.count > 1 ? deduplicator(all) : all
    }

    public func health() async -> IndexerHealth {
        for source in sources {
            let health = await source.health()
            if health.isReachable { return health }
        }
        return IndexerHealth(isReachable: false, requiresAPIKey: false, version: nil, databaseUpdatedAt: nil)
    }
}

/// Дописывает к магнитам источника его трекеры.
public struct TrackerAddingIndexer: Indexer, Sendable {
    public let base: any Indexer
    public let trackers: [String]
    public var id: String { base.id }
    public var displayName: String { base.displayName }

    public init(_ base: any Indexer, trackers: [String]) {
        self.base = base
        self.trackers = trackers
    }

    public func search(_ query: IndexerQuery) async throws -> [TorrentCandidate] {
        try await base.search(query).map { candidate in
            var copy = candidate
            copy.magnet = MagnetLink.adding(trackers, to: candidate.magnet)
            return copy
        }
    }

    public func health() async -> IndexerHealth { await base.health() }
}

/// Сборка магнит-ссылок.
public enum MagnetLink {
    private static let allowed = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
    )

    public static func make(hash: InfoHash, name: String, trackers: [String] = []) -> String {
        let title = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return adding(trackers, to: "magnet:?xt=urn:btih:\(hash.value)&dn=\(title)")
    }

    public static func adding(_ trackers: [String], to magnet: String) -> String {
        guard magnet.lowercased().hasPrefix("magnet:?") else { return magnet }
        return magnet + trackers.compactMap { tracker -> String? in
            guard let encoded = tracker.addingPercentEncoding(withAllowedCharacters: allowed),
                  !magnet.contains(encoded) else { return nil }
            return "&tr=" + encoded
        }.joined()
    }
}
