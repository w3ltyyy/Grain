import Foundation
import GrainMetadata

/// «Буду смотреть»: отложенные фильмы и сериалы.
public struct Watchlist: Codable, Sendable, Hashable {

    public struct Entry: Codable, Sendable, Hashable, Identifiable {
        public let item: MediaSummary
        public let addedAt: Date

        public var id: String { Watchlist.key(item) }
    }

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    static func key(_ item: MediaSummary) -> String { "\(item.kind.rawValue):\(item.id)" }

    public func contains(_ item: MediaSummary) -> Bool {
        entries.contains { $0.id == Self.key(item) }
    }

    /// Добавляет или убирает. Новое — первым.
    @discardableResult
    public mutating func toggle(_ item: MediaSummary, now: Date = Date()) -> Bool {
        if contains(item) {
            remove(item)
            return false
        }
        entries.insert(Entry(item: item, addedAt: now), at: 0)
        return true
    }

    public mutating func remove(_ item: MediaSummary) {
        entries.removeAll { $0.id == Self.key(item) }
    }

    /// Начатое уходит из «Буду смотреть» само: оно уже в «Продолжить».
    public mutating func removeStarted(titleKey: String) {
        entries.removeAll { $0.id == titleKey }
    }

    public var items: [MediaSummary] { entries.map(\.item) }
}
