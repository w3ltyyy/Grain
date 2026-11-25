import Foundation

/// Недавние ответы JacRed.
///
/// Сервер общий и бывает перегружен: ответ идёт десять секунд и дольше.
/// Карточка, серии одного сериала и запасные раздачи спрашивают одно и то
/// же — второй раз сервер не беспокоим, а одинаковые запросы, пришедшие
/// одновременно, ждут один ответ. Если сервер не ответил, годится и ответ
/// постарше.
public actor JacRedCache {
    public static let shared = JacRedCache()

    private struct Entry {
        let date: Date
        let results: [JacRedTorrent]
    }

    private let freshness: TimeInterval
    private let emptyFreshness: TimeInterval
    private let staleness: TimeInterval
    private let limit: Int
    private var entries: [URL: Entry] = [:]
    private var running: [URL: Task<[JacRedTorrent], Error>] = [:]

    public init(freshness: TimeInterval = 600, emptyFreshness: TimeInterval = 120,
                staleness: TimeInterval = 6 * 3600, limit: Int = 60) {
        self.freshness = freshness
        self.emptyFreshness = emptyFreshness
        self.staleness = staleness
        self.limit = limit
    }

    func results(for url: URL, load: @escaping @Sendable () async throws -> [JacRedTorrent]) async throws -> [JacRedTorrent] {
        if let entry = entries[url] {
            let age = Date().timeIntervalSince(entry.date)
            if age < (entry.results.isEmpty ? emptyFreshness : freshness) { return entry.results }
        }
        let task: Task<[JacRedTorrent], Error>
        if let existing = running[url] {
            task = existing
        } else {
            // Запрос не привязан к тому, кто его начал: зритель ушёл с
            // карточки, а ответ пригодится, когда он вернётся.
            task = Task {
                do {
                    let results = try await load()
                    finish(url, results)
                    return results
                } catch {
                    running[url] = nil
                    throw error
                }
            }
            running[url] = task
        }
        do {
            return try await Self.value(of: task)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let entry = entries[url], !entry.results.isEmpty,
               Date().timeIntervalSince(entry.date) < staleness { return entry.results }
            throw error
        }
    }

    /// Ответ общего запроса; отмена ждущего запрос не обрывает.
    private static func value(of task: Task<[JacRedTorrent], Error>) async throws -> [JacRedTorrent] {
        let stream = AsyncThrowingStream<[JacRedTorrent], Error> { continuation in
            let relay = Task {
                do {
                    continuation.yield(try await task.value)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in relay.cancel() }
        }
        for try await results in stream { return results }
        throw CancellationError()
    }

    private func finish(_ url: URL, _ results: [JacRedTorrent]) {
        running[url] = nil
        entries[url] = Entry(date: Date(), results: results)
        if entries.count > limit, let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key {
            entries[oldest] = nil
        }
    }
}
