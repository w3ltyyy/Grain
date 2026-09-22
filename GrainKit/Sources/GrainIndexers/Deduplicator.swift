import Foundation
import GrainCore

/// Схлопывает повторы в выдаче.
///
/// Без этого выдача нечитаема: замер по живому корпусу дал 2679 уникальных
/// раздач на 4636 результатов, то есть 43% — дубли. Одна и та же раздача
/// приходит и потому, что перезалита на нескольких трекерах, и потому, что
/// индексатор отдаёт её несколько раз.
public struct Deduplicator: Sendable {

    /// Мягкое слияние: раздачи с разными хешами, но одинаковыми размером,
    /// разрешением и источником — почти наверняка один и тот же рип,
    /// перезалитый на другом трекере.
    public var mergesLookalikes: Bool

    public init(mergesLookalikes: Bool = true) {
        self.mergesLookalikes = mergesLookalikes
    }

    public func callAsFunction(_ candidates: [TorrentCandidate]) -> [TorrentCandidate] {
        let exact = mergeByInfoHash(candidates)
        return mergesLookalikes ? mergeLookalikes(exact) : exact
    }

    // MARK: - Точное совпадение

    private func mergeByInfoHash(_ candidates: [TorrentCandidate]) -> [TorrentCandidate] {
        var order: [InfoHash] = []
        var groups: [InfoHash: [TorrentCandidate]] = [:]
        for candidate in candidates {
            if groups[candidate.infoHash] == nil { order.append(candidate.infoHash) }
            groups[candidate.infoHash, default: []].append(candidate)
        }
        return order.compactMap { groups[$0].map(merge) }
    }

    /// Из группы одинаковых берём самую информативную запись, но счётчики
    /// сводим по максимуму: один трекер мог не отдать статистику, другой
    /// отдал, и терять её незачем.
    private func merge(_ group: [TorrentCandidate]) -> TorrentCandidate {
        guard var best = group.max(by: { informativeness($0) < informativeness($1) })
        else { return group[0] }

        best.seeders = group.map(\.seeders).max() ?? best.seeders
        best.leechers = group.map(\.leechers).max() ?? best.leechers
        best.publishedAt = group.compactMap(\.publishedAt).min()
        best.mirrors = Array(Set(group.map(\.tracker)).subtracting([best.tracker]))
            .sorted { $0.rawValue < $1.rawValue }
        return best
    }

    /// Чем больше удалось разобрать и чем надёжнее трекер, тем лучше
    /// запись как представитель группы.
    private func informativeness(_ c: TorrentCandidate) -> Double {
        var score = c.tracker.trust
        if c.parsed.resolutionConfidence == .explicit { score += 1 }
        if c.parsed.source != nil { score += 0.5 }
        if c.parsed.videoCodec != nil { score += 0.3 }
        score += Double(c.parsed.voices.count) * 0.4
        return score
    }

    // MARK: - Мягкое слияние

    private func mergeLookalikes(_ candidates: [TorrentCandidate]) -> [TorrentCandidate] {
        var order: [LookalikeKey] = []
        var groups: [LookalikeKey: [TorrentCandidate]] = [:]
        for candidate in candidates {
            let key = LookalikeKey(candidate)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(candidate)
        }
        return order.compactMap { key in
            guard let group = groups[key] else { return nil }
            // Ключ без разрешения слишком широк — такие не сливаем.
            guard group.count > 1, key.isSpecific else { return group.first }
            return merge(group)
        }
    }

    private struct LookalikeKey: Hashable {
        let sizeBucket: Int64
        let resolution: Resolution?
        let source: Source?
        let voices: Set<VoiceGroup>

        /// Корзина в один мегабайт: перезалив байт в байт редкость,
        /// а вот совпадение с точностью до мегабайта — обычное дело.
        init(_ c: TorrentCandidate) {
            sizeBucket = c.sizeBytes / 1_000_000
            resolution = c.parsed.resolution
            source = c.parsed.source
            voices = c.parsed.voiceGroups
        }

        var isSpecific: Bool { resolution != nil && source != nil && sizeBucket > 0 }
    }
}
