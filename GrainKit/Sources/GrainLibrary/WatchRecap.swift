import Foundation
import GrainMetadata

/// «Итоги года»: сколько смотрели, что больше всего, любимые жанры,
/// самый длинный марафон.
///
/// История хранит по каждой серии и фильму последнюю позицию и время, а
/// не каждый вечер, поэтому день марафона — день, когда записи обновлялись
/// дольше всего: для итогов этого достаточно.
public struct WatchRecap: Sendable {
    public struct Title: Sendable, Identifiable {
        public let item: MediaSummary
        public let seconds: TimeInterval
        public var id: Int { item.id }
    }

    public struct Marathon: Sendable {
        public let day: Date
        public let seconds: TimeInterval
        public let titles: [MediaSummary]
    }

    public let year: Int
    public let seconds: TimeInterval
    public let movies: Int
    public let episodes: Int
    public let shows: Int
    public let topTitles: [Title]
    /// Жанры по времени, больше — раньше.
    public let genres: [Int]
    public let marathon: Marathon?
    /// Самая длинная серия дней подряд, когда что-то смотрели.
    public let streak: Int

    public var isEmpty: Bool { seconds < 60 }

    public init(history: WatchHistory, year: Int, calendar: Calendar = .current) {
        self.year = year
        let entries = history.entries.values.filter { calendar.component(.year, from: $0.updatedAt) == year }
        func watched(_ entry: WatchProgress) -> TimeInterval { max(0, min(entry.position, entry.duration)) }

        seconds = entries.reduce(0) { $0 + watched($1) }
        movies = entries.filter { $0.episode == nil && $0.isFinished }.count
        episodes = entries.filter { $0.episode != nil && $0.fraction > 0.5 }.count
        shows = Set(entries.filter { $0.episode != nil }.map(\.titleKey)).count

        var byTitle: [String: (item: MediaSummary, seconds: TimeInterval)] = [:]
        var byGenre: [Int: TimeInterval] = [:]
        var byDay: [Date: (seconds: TimeInterval, items: [String: MediaSummary])] = [:]
        for entry in entries {
            let time = watched(entry)
            let day = calendar.startOfDay(for: entry.updatedAt)
            var bucket = byDay[day] ?? (0, [:])
            bucket.seconds += time
            if let item = entry.item {
                bucket.items[entry.titleKey] = item
                byTitle[entry.titleKey, default: (item, 0)].seconds += time
                for genre in item.genreIDs { byGenre[genre, default: 0] += time }
            }
            byDay[day] = bucket
        }
        topTitles = byTitle.values.sorted { $0.seconds > $1.seconds }.prefix(5)
            .map { Title(item: $0.item, seconds: $0.seconds) }
        genres = byGenre.sorted { $0.value > $1.value }.map(\.key)
        marathon = byDay.max { $0.value.seconds < $1.value.seconds }.map {
            Marathon(day: $0.key, seconds: $0.value.seconds, titles: Array($0.value.items.values))
        }

        var best = 0
        var run = 0
        var previous: Date?
        for day in byDay.keys.sorted() {
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = day
        }
        streak = best
    }
}
