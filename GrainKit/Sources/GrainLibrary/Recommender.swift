import Foundation
import GrainMetadata

/// Вкус зрителя, собранный из того, что он делал в приложении.
///
/// Сигналы: досмотренное и начатое — сильнее, если давно не бросал и
/// недавно смотрел; сериал, у которого пройдено много серий, — ещё
/// сильнее; «Буду смотреть» — слабее досмотренного, но это явный интерес.
/// Брошенное в самом начале — отрицательный сигнал для его жанров.
public struct TasteProfile: Sendable {

    public struct Seed: Sendable, Hashable {
        public let item: MediaSummary
        public let weight: Double
    }

    /// Тайтлы, от которых строятся рекомендации, — самые весомые первыми.
    public let seeds: [Seed]
    /// Сродство с жанрами, от −1 до 1.
    public let genres: [Int: Double]
    /// Всё, что зритель уже видел или отложил, — рекомендовать это незачем.
    public let known: Set<String>

    /// - Parameter startingGenres: жанры, выбранные при первом запуске. Пока
    ///   своей истории нет, вкус строится по ним; с историей они остаются
    ///   лёгкой прибавкой и уступают тому, что зритель смотрит на деле.
    public init(history: WatchHistory, watchlist: Watchlist, startingGenres: [Int] = [], now: Date = Date()) {
        var weights: [String: (item: MediaSummary, weight: Double)] = [:]
        var genres: [Int: Double] = [:]
        for genre in startingGenres { genres[genre, default: 0] += 0.6 }
        var known = Set<String>()

        let byTitle = Dictionary(grouping: history.entries.values, by: \.titleKey)
        for (key, entries) in byTitle {
            known.insert(key)
            guard let latest = entries.max(by: { $0.updatedAt < $1.updatedAt }),
                  let item = latest.item else { continue }
            let days = now.timeIntervalSince(latest.updatedAt) / 86_400
            let recency = exp(-max(0, days) / 45)
            let episodes = Double(entries.count)
            let engagement = entries.contains(where: \.isFinished) ? 1 : min(1, latest.fraction * 1.6)

            // Бросил в первые минуты и не возвращался — не понравилось.
            if !latest.isFinished, latest.fraction < 0.12, entries.count == 1, days > 2 {
                for genre in item.genreIDs { genres[genre, default: 0] -= 0.35 * recency }
                continue
            }
            let weight = (0.25 + engagement) * recency * (1 + 0.35 * log(episodes))
            weights[key] = (item, weight)
            for genre in item.genreIDs { genres[genre, default: 0] += weight }
        }

        for entry in watchlist.entries {
            known.insert(entry.id)
            let days = now.timeIntervalSince(entry.addedAt) / 86_400
            let weight = 0.55 * exp(-max(0, days) / 60)
            if weights[entry.id] == nil { weights[entry.id] = (entry.item, weight) }
            for genre in entry.item.genreIDs { genres[genre, default: 0] += weight * 0.8 }
        }

        let top = genres.values.map(abs).max() ?? 0
        self.genres = top > 0 ? genres.mapValues { $0 / top } : [:]
        self.seeds = weights.values
            .map { Seed(item: $0.item, weight: $0.weight) }
            .sorted { $0.weight > $1.weight }
        self.known = known
    }

    public var isEmpty: Bool { seeds.isEmpty }

    /// Любимые жанры — положительные, сильные первыми.
    public var favoriteGenres: [Int] {
        genres.filter { $0.value > 0.25 }.sorted { $0.value > $1.value }.map(\.key)
    }
}

/// Рекомендация с объяснением, почему она здесь.
public struct Recommendation: Sendable, Hashable, Identifiable {
    public enum Reason: Sendable, Hashable {
        /// Похоже на тайтл, который зритель смотрел или отложил.
        case because(MediaSummary)
        /// Совпадает с любимым жанром.
        case genre(Int)
        /// Популярно сейчас.
        case trending
    }

    public let item: MediaSummary
    public let score: Double
    public let reason: Reason

    public var id: String { "\(item.kind.rawValue):\(item.id)" }
}

/// Собирает ленту «Для вас» из кандидатов.
///
/// Кандидаты приходят из трёх мест: рекомендации каталога к тайтлам-
/// зёрнам (что смотрят люди с похожим вкусом), подборки по любимым жанрам
/// и тренды. У каждого складывается счёт: похожесть на зёрна с учётом
/// веса зерна и места в его списке, совпадение жанров, оценка зрителей и
/// попадание в тренды. Потом лента разбавляется, чтобы наверху не стояли
/// десять фильмов про одно и то же.
public struct Recommender: Sendable {

    public struct Candidates: Sendable {
        /// Рекомендации каталога к каждому зерну — в порядке каталога.
        public var bySeed: [(seed: MediaSummary, items: [MediaSummary])]
        public var byGenre: [(genre: Int, items: [MediaSummary])]
        public var trending: [MediaSummary]

        public init(
            bySeed: [(seed: MediaSummary, items: [MediaSummary])] = [],
            byGenre: [(genre: Int, items: [MediaSummary])] = [],
            trending: [MediaSummary] = []
        ) {
            self.bySeed = bySeed
            self.byGenre = byGenre
            self.trending = trending
        }
    }

    public init() {}

    public func rank(
        _ candidates: Candidates,
        taste: TasteProfile,
        dismissed: Set<String> = [],
        limit: Int = 30
    ) -> [Recommendation] {
        struct Tally {
            var item: MediaSummary
            var similarity = 0.0
            var bestSeed: (seed: MediaSummary, contribution: Double)?
            var genreHit: Int?
            var trending = false
        }

        var tallies: [String: Tally] = [:]
        func key(_ item: MediaSummary) -> String { "\(item.kind.rawValue):\(item.id)" }
        func admit(_ item: MediaSummary) -> Bool {
            let id = key(item)
            return !taste.known.contains(id) && !dismissed.contains(id) && item.posterPath != nil
        }

        let seedWeights = Dictionary(
            taste.seeds.map { (key($0.item), $0.weight) }, uniquingKeysWith: max
        )
        let maxSeed = seedWeights.values.max() ?? 1

        for (seed, items) in candidates.bySeed {
            let weight = (seedWeights[key(seed)] ?? 0.3) / maxSeed
            for (rank, item) in items.enumerated() where admit(item) {
                let contribution = weight / sqrt(Double(rank) + 1)
                var tally = tallies[key(item)] ?? Tally(item: item)
                tally.similarity += contribution
                if contribution > (tally.bestSeed?.contribution ?? 0) {
                    tally.bestSeed = (seed, contribution)
                }
                tallies[key(item)] = tally
            }
        }
        for (genre, items) in candidates.byGenre {
            for item in items where admit(item) {
                var tally = tallies[key(item)] ?? Tally(item: item)
                tally.genreHit = tally.genreHit ?? genre
                tallies[key(item)] = tally
            }
        }
        for item in candidates.trending where admit(item) {
            var tally = tallies[key(item)] ?? Tally(item: item)
            tally.trending = true
            tallies[key(item)] = tally
        }

        let scored: [Recommendation] = tallies.values.map { tally in
            let item = tally.item
            let genreScore = item.genreIDs.isEmpty ? 0
                : item.genreIDs.map { taste.genres[$0] ?? 0 }.reduce(0, +) / Double(item.genreIDs.count)
            let quality = max(-0.5, min(1, (item.voteAverage - 6) / 2.5))
            let score = tally.similarity * 1.0
                + genreScore * 0.55
                + quality * 0.2
                + (tally.trending ? 0.12 : 0)
            let reason: Recommendation.Reason
            if let seed = tally.bestSeed, seed.contribution > 0.15 {
                reason = .because(seed.seed)
            } else if let genre = tally.genreHit ?? item.genreIDs.max(by: {
                (taste.genres[$0] ?? 0) < (taste.genres[$1] ?? 0)
            }), (taste.genres[genre] ?? 0) > 0.3 {
                reason = .genre(genre)
            } else {
                reason = .trending
            }
            return Recommendation(item: item, score: score, reason: reason)
        }

        return diversify(scored.sorted { $0.score > $1.score }, limit: limit)
    }

    /// Жадный отбор с разбавлением: чем больше наверху уже тайтлов от того
    /// же зерна или того же главного жанра, тем сильнее штраф следующему.
    func diversify(_ ranked: [Recommendation], limit: Int) -> [Recommendation] {
        var pool = ranked
        var picked: [Recommendation] = []
        var perReason: [Recommendation.Reason: Int] = [:]
        var perGenre: [Int: Int] = [:]

        while picked.count < limit, !pool.isEmpty {
            var bestIndex = 0
            var bestValue = -Double.infinity
            for (index, candidate) in pool.enumerated() {
                let sameReason = Double(perReason[candidate.reason] ?? 0)
                let sameGenre = Double(candidate.item.genreIDs.first.flatMap { perGenre[$0] } ?? 0)
                let value = candidate.score - 0.18 * sameReason - 0.08 * sameGenre
                if value > bestValue {
                    bestValue = value
                    bestIndex = index
                }
            }
            let chosen = pool.remove(at: bestIndex)
            picked.append(chosen)
            perReason[chosen.reason, default: 0] += 1
            if let genre = chosen.item.genreIDs.first { perGenre[genre, default: 0] += 1 }
        }
        return picked
    }
}

/// Русские названия жанров TMDB — для подписи «Вы любите…».
public enum GenreNames {
    public static func name(_ id: Int) -> String? {
        switch id {
        case 28, 10759: String(localized: "боевики")
        case 12: String(localized: "приключения")
        case 16: String(localized: "мультфильмы")
        case 35: String(localized: "комедии")
        case 80: String(localized: "криминал")
        case 99: String(localized: "документальное")
        case 18: String(localized: "драмы")
        case 10751: String(localized: "семейное")
        case 14: String(localized: "фэнтези")
        case 36: String(localized: "историческое")
        case 27: String(localized: "ужасы")
        case 10402: String(localized: "музыкальное")
        case 9648: String(localized: "детективы")
        case 10749: String(localized: "мелодрамы")
        case 878, 10765: String(localized: "фантастику")
        case 53: String(localized: "триллеры")
        case 10752, 10768: String(localized: "военное")
        case 37: String(localized: "вестерны")
        default: nil
        }
    }
}

public extension GenreNames {
    /// Жанр для подписи карточки — в именительном: «Фантастика», «Драма».
    static func label(_ id: Int) -> String? {
        switch id {
        case 28: String(localized: "Боевик")
        case 10759: String(localized: "Экшен")
        case 12: String(localized: "Приключения")
        case 16: String(localized: "Мультфильм")
        case 35: String(localized: "Комедия")
        case 80: String(localized: "Криминал")
        case 99: String(localized: "Документальный")
        case 18: String(localized: "Драма")
        case 10751: String(localized: "Семейный")
        case 14: String(localized: "Фэнтези")
        case 36: String(localized: "История")
        case 27: String(localized: "Ужасы")
        case 10402: String(localized: "Музыка")
        case 9648: String(localized: "Детектив")
        case 10749: String(localized: "Мелодрама")
        case 878, 10765: String(localized: "Фантастика")
        case 53: String(localized: "Триллер")
        case 10752, 10768: String(localized: "Военный")
        case 37: String(localized: "Вестерн")
        case 10762: String(localized: "Детский")
        case 10764: String(localized: "Реалити")
        case 10767: String(localized: "Ток-шоу")
        case 10766: String(localized: "Мыльная опера")
        case 10770: String(localized: "Телефильм")
        default: nil
        }
    }
}
