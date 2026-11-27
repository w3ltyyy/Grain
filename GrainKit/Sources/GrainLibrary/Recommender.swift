import Foundation
import GrainMetadata

// MARK: - Отклик зрителя на рекомендации

/// Что зритель делал с самими рекомендациями: открывал, пролистывал,
/// отвергал. Хранится у каждого зрителя своё.
///
/// Это обратная связь, без которой лента не учится: «Не интересно» должно
/// менять вкус, а не только прятать один тайтл; карточка, которую десятый
/// раз пролистывают, должна уходить вниз.
public struct TasteFeedback: Codable, Sendable, Equatable {
    public struct Dismissal: Codable, Sendable, Equatable {
        public var genres: [Int]
        /// Тайтл, из-за которого рекомендация появилась («Похоже на…»).
        public var seed: String?
        public var at: Date
    }

    public struct Exposure: Codable, Sendable, Equatable {
        /// Сколько раз карточку показали и не открыли.
        public var shown: Int
        public var lastShown: Date
        public var opened: Date?
        public var genres: [Int]
    }

    public var dismissals: [String: Dismissal] = [:]
    public var exposures: [String: Exposure] = [:]

    public init() {}

    public var dismissedIDs: Set<String> { Set(dismissals.keys) }

    /// Карточку увидели. Один показ — не чаще раза в шесть часов: иначе
    /// каждое возвращение на главную считалось бы новым.
    public mutating func recordShown(_ id: String, genres: [Int], now: Date = Date()) {
        var exposure = exposures[id] ?? Exposure(shown: 0, lastShown: .distantPast, opened: nil, genres: genres)
        guard now.timeIntervalSince(exposure.lastShown) > 6 * 3600 else { return }
        exposure.shown += 1
        exposure.lastShown = now
        exposures[id] = exposure
    }

    /// Карточку открыли — интерес, и усталость сбрасывается.
    public mutating func recordOpened(_ id: String, genres: [Int], now: Date = Date()) {
        var exposure = exposures[id] ?? Exposure(shown: 0, lastShown: now, opened: nil, genres: genres)
        exposure.opened = now
        exposure.shown = 0
        exposures[id] = exposure
    }

    public mutating func dismiss(_ id: String, genres: [Int], seed: String?, now: Date = Date()) {
        dismissals[id] = Dismissal(genres: genres, seed: seed, at: now)
        exposures[id] = nil
    }

    /// Усталость от карточки, 0…1: показывали много раз, а не открыли.
    /// Через две недели без показов забывается.
    public func fatigue(_ id: String, now: Date = Date()) -> Double {
        guard let exposure = exposures[id], exposure.opened == nil || exposure.shown > 0 else { return 0 }
        let days = now.timeIntervalSince(exposure.lastShown) / 86_400
        let fresh = exp(-max(0, days) / 14)
        return min(1, Double(max(0, exposure.shown - 1)) / 5) * fresh
    }

    /// Старое — прочь: показы старше двух месяцев, отказы хранятся год.
    public mutating func prune(now: Date = Date()) {
        exposures = exposures.filter { now.timeIntervalSince($0.value.lastShown) < 60 * 86_400 || $0.value.opened != nil }
        dismissals = dismissals.filter { now.timeIntervalSince($0.value.at) < 365 * 86_400 }
    }
}

// MARK: - Вкус

/// Вкус зрителя, собранный из того, что он делал в приложении.
///
/// Сигналы: досмотренное и начатое — сильнее, если давно не бросал и
/// недавно смотрел; сериал, у которого пройдено много серий, — ещё
/// сильнее; «Буду смотреть» — слабее досмотренного, но это явный интерес.
/// Брошенное в самом начале — отрицательный сигнал для его жанров.
/// Поверх — отклик на сами рекомендации: отказы тянут жанры вниз,
/// открытия — немного вверх.
///
/// Кроме жанров вкус помнит, что зритель смотрит чаще — фильмы или
/// сериалы, — и в каких годах выпуска ему уютнее.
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
    /// Доля сериалов во вкусе, 0…1. Без истории — 0,5.
    public let showShare: Double
    /// Годы выпуска того, что смотрел, с весами.
    let years: [(year: Double, weight: Double)]
    /// Насколько зерно провинилось: из-за него предлагали отвергнутое.
    let seedPenalty: [String: Double]

    /// - Parameter startingGenres: жанры, выбранные при первом запуске. Пока
    ///   своей истории нет, вкус строится по ним; с историей они остаются
    ///   лёгкой прибавкой и уступают тому, что зритель смотрит на деле.
    public init(
        history: WatchHistory, watchlist: Watchlist, startingGenres: [Int] = [],
        feedback: TasteFeedback = TasteFeedback(), now: Date = Date()
    ) {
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

        // Отклик на рекомендации. Нормировка — к самому сильному жанру из
        // истории, чтобы отказ весил одинаково у новичка и у киномана.
        let scale = max(0.6, genres.values.map(abs).max() ?? 0)
        var seedPenalty: [String: Double] = [:]
        for (_, dismissal) in feedback.dismissals {
            let fade = exp(-max(0, now.timeIntervalSince(dismissal.at) / 86_400) / 90)
            for genre in dismissal.genres { genres[genre, default: 0] -= 0.3 * scale * fade / Double(max(1, dismissal.genres.count)).squareRoot() }
            if let seed = dismissal.seed { seedPenalty[seed, default: 0] += 0.25 * fade }
        }
        for (id, exposure) in feedback.exposures where !known.contains(id) {
            guard let opened = exposure.opened else { continue }
            let fade = exp(-max(0, now.timeIntervalSince(opened) / 86_400) / 30)
            for genre in exposure.genres { genres[genre, default: 0] += 0.12 * scale * fade }
        }

        let top = genres.values.map(abs).max() ?? 0
        self.genres = top > 0 ? genres.mapValues { $0 / top } : [:]
        self.seeds = weights.values
            .map { Seed(item: $0.item, weight: $0.weight) }
            .sorted { $0.weight > $1.weight }
        self.known = known

        let total = weights.values.reduce(0) { $0 + $1.weight }
        let shows = weights.values.filter { $0.item.kind == .tv }.reduce(0) { $0 + $1.weight }
        // Сглаживание к середине: два сериала ещё не делают сериальщика.
        self.showShare = (shows + 1) / (total + 2)
        self.years = weights.values.compactMap { entry in entry.item.year.map { (Double($0), entry.weight) } }
        self.seedPenalty = seedPenalty
    }

    public var isEmpty: Bool { seeds.isEmpty }

    /// Любимые жанры — положительные, сильные первыми.
    public var favoriteGenres: [Int] {
        genres.filter { $0.value > 0.25 }.sorted { $0.value > $1.value }.map(\.key)
    }

    /// Насколько вкусу подходит год выпуска, 0…1: гладкая плотность вокруг
    /// годов того, что зритель смотрел (окно — шесть лет). Без истории — 0,5.
    public func yearAffinity(_ year: Int?) -> Double {
        guard let year, !years.isEmpty else { return 0.5 }
        func density(_ y: Double) -> Double {
            years.reduce(0) { $0 + $1.weight * exp(-pow((y - $1.year) / 6, 2) / 2) }
        }
        let peak = years.map { density($0.year) }.max() ?? 1
        return peak > 0 ? min(1, density(Double(year)) / peak) : 0.5
    }

    /// Насколько вкусу подходит тип, −1…1: фильмы против сериалов.
    public func kindAffinity(_ kind: MediaKind) -> Double {
        (kind == .tv ? showShare : 1 - showShare) * 2 - 1
    }

    /// Зёрна для ленты: самые весомые плюс несколько случайных из остальных,
    /// с вероятностью по весу. Случай — от числа `salt` (номер дня): лента
    /// меняется раз в день, а не при каждом открытии.
    public func pickSeeds(_ count: Int, salt: UInt64) -> [Seed] {
        guard seeds.count > count else { return seeds }
        let fixed = max(1, Int((Double(count) * 0.6).rounded()))
        var picked = Array(seeds.prefix(fixed))
        var pool = Array(seeds.dropFirst(fixed))
        var random = SplitMix64(seed: salt)
        while picked.count < count, !pool.isEmpty {
            let total = pool.reduce(0) { $0 + $1.weight }
            var target = random.nextUnit() * total
            var index = pool.count - 1
            for (i, seed) in pool.enumerated() {
                target -= seed.weight
                if target <= 0 { index = i; break }
            }
            picked.append(pool.remove(at: index))
        }
        return picked
    }

    func penalty(forSeed key: String) -> Double { min(0.75, seedPenalty[key] ?? 0) }
}

/// Простой воспроизводимый генератор: одно и то же зерно — один и тот же
/// выбор, и тесты от этого не мигают.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func nextUnit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

// MARK: - Рекомендация

/// Рекомендация с объяснением, почему она здесь.
public struct Recommendation: Sendable, Hashable, Identifiable {
    public enum Reason: Sendable, Hashable {
        /// Похоже на тайтл, который зритель смотрел или отложил.
        case because(MediaSummary)
        /// Совпадает с любимым жанром.
        case genre(Int)
        /// Популярно сейчас.
        case trending
        /// Сильное, но непривычное — чтобы лента не замыкалась на себе.
        case explore
    }

    public let item: MediaSummary
    public let score: Double
    public let reason: Reason

    public var id: String { "\(item.kind.rawValue):\(item.id)" }

    /// Зерно, из-за которого рекомендация здесь, — для отклика на отказ.
    public var seedKey: String? {
        if case .because(let seed) = reason { return "\(seed.kind.rawValue):\(seed.id)" }
        return nil
    }
}

// MARK: - Ранжирование

/// Собирает ленту «Для вас» из кандидатов.
///
/// Кандидаты приходят из трёх мест: рекомендации каталога к тайтлам-
/// зёрнам (что смотрят люди с похожим вкусом), подборки по любимым жанрам
/// и тренды. У каждого складывается счёт:
///
/// - похожесть на зёрна — вес зерна, делённый на корень из места в его
///   списке; совпадение у нескольких зёрен складывается; зерно, из-за
///   которого уже отвергали, весит меньше;
/// - жанры — среднее и лучшее сродство, чтобы один любимый жанр не тонул
///   в трёх нейтральных;
/// - качество — байесовская оценка: мало голосов тянет к средней 6,5;
/// - тип (фильм или сериал) и год выпуска — как зритель привык;
/// - свежесть — вышедшее за последние четыре месяца чуть выше;
/// - тренды — небольшая прибавка;
/// - усталость — показанное много раз и не открытое опускается.
///
/// Затем лента собирается жадно с разбавлением по сходству: следующий
/// тайтл штрафуется за похожесть на уже выбранные (общие жанры, то же
/// зерно, тот же тип). Каждое шестое место — «Попробуйте новое».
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

    /// Байесовская оценка: средняя, подтянутая к 6,5 тем сильнее, чем
    /// меньше голосов. Без числа голосов (старые записи) — как есть, но
    /// осторожнее.
    public static func bayesian(_ item: MediaSummary) -> Double {
        let prior = 6.5
        guard item.voteCount > 0 else { return prior + (item.voteAverage - prior) * 0.5 }
        let votes = Double(item.voteCount), m = 250.0
        return (votes * item.voteAverage + m * prior) / (votes + m)
    }

    public func rank(
        _ candidates: Candidates,
        taste: TasteProfile,
        dismissed: Set<String> = [],
        feedback: TasteFeedback = TasteFeedback(),
        limit: Int = 30,
        now: Date = Date()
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
        let refused = dismissed.union(feedback.dismissedIDs)
        func admit(_ item: MediaSummary) -> Bool {
            let id = key(item)
            return !taste.known.contains(id) && !refused.contains(id) && item.posterPath != nil
        }

        let seedWeights = Dictionary(
            taste.seeds.map { (key($0.item), $0.weight) }, uniquingKeysWith: max
        )
        let maxSeed = seedWeights.values.max() ?? 1

        for (seed, items) in candidates.bySeed {
            let seedKey = key(seed)
            let weight = (seedWeights[seedKey] ?? 0.3) / maxSeed * (1 - taste.penalty(forSeed: seedKey))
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

        let hasHistory = !taste.isEmpty
        let scored: [Recommendation] = tallies.values.map { tally in
            let item = tally.item
            let affinities = item.genreIDs.map { taste.genres[$0] ?? 0 }
            let genreScore = affinities.isEmpty ? 0
                : 0.5 * affinities.reduce(0, +) / Double(affinities.count) + 0.5 * (affinities.max() ?? 0)
            let quality = max(-1, min(1, (Self.bayesian(item) - 6.5) / 1.5))
            var score = tally.similarity * 1.0
                + genreScore * 0.55
                + quality * 0.25
                + (tally.trending ? 0.1 : 0)
            if hasHistory {
                score += taste.kindAffinity(item.kind) * 0.12
                score += (taste.yearAffinity(item.year) - 0.5) * 0.2
            }
            if Self.isFresh(item, now: now) { score += 0.08 }
            score -= feedback.fatigue(key(item), now: now) * 0.45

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

        let ranked = scored.sorted { $0.score > $1.score }
        let explore = explorers(ranked, taste: taste)
        return diversify(ranked, explore: explore, limit: limit)
    }

    /// Вышло за последние четыре месяца.
    static func isFresh(_ item: MediaSummary, now: Date) -> Bool {
        let parts = (item.date ?? "").prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let released = Calendar(identifier: .gregorian).date(
                from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return false }
        let days = now.timeIntervalSince(released) / 86_400
        return (0...120).contains(days)
    }

    /// Кандидаты для «Попробуйте новое»: сильные по оценке, но из жанров,
    /// которые зритель почти не смотрит, — и ни одного жанра, который он
    /// отвергал.
    func explorers(_ ranked: [Recommendation], taste: TasteProfile) -> [Recommendation] {
        guard !taste.isEmpty else { return [] }
        let favorite = Set(taste.favoriteGenres.prefix(3))
        return ranked
            .filter { rec in
                let genres = rec.item.genreIDs
                return !genres.isEmpty
                    && Set(genres).isDisjoint(with: favorite)
                    && genres.allSatisfy { (taste.genres[$0] ?? 0) > -0.15 }
                    && Self.bayesian(rec.item) >= 7.0
            }
            .sorted { Self.bayesian($0.item) > Self.bayesian($1.item) }
            .map { Recommendation(item: $0.item, score: $0.score, reason: .explore) }
    }

    /// Похожесть двух рекомендаций, 0…1: общие жанры, то же зерно, тот же тип.
    static func similarity(_ a: Recommendation, _ b: Recommendation) -> Double {
        let ga = Set(a.item.genreIDs), gb = Set(b.item.genreIDs)
        let union = ga.union(gb).count
        let genres = union == 0 ? 0 : Double(ga.intersection(gb).count) / Double(union)
        let sameSeed = a.seedKey != nil && a.seedKey == b.seedKey ? 1.0 : 0
        let sameKind = a.item.kind == b.item.kind ? 1.0 : 0
        return genres * 0.6 + sameSeed * 0.3 + sameKind * 0.1
    }

    /// Жадный отбор с разбавлением (MMR): следующий — тот, у кого счёт минус
    /// штраф за сходство с уже выбранными больше всех. Каждое шестое место
    /// отдаётся «Попробуйте новое», если такое есть.
    func diversify(_ ranked: [Recommendation], explore: [Recommendation] = [], limit: Int) -> [Recommendation] {
        var pool = ranked
        var explorers = explore
        var picked: [Recommendation] = []
        var perReason: [Recommendation.Reason: Int] = [:]

        while picked.count < limit, !pool.isEmpty {
            if (picked.count + 1) % 6 == 0, let next = explorers.first(where: { e in !picked.contains { $0.id == e.id } }) {
                explorers.removeAll { $0.id == next.id }
                pool.removeAll { $0.id == next.id }
                picked.append(next)
                continue
            }
            var bestIndex = 0
            var bestValue = -Double.infinity
            for (index, candidate) in pool.enumerated() {
                let closest = picked.suffix(8).map { Self.similarity(candidate, $0) }.max() ?? 0
                let sameReason = Double(perReason[candidate.reason] ?? 0)
                let value = candidate.score - 0.35 * closest - 0.1 * sameReason
                if value > bestValue {
                    bestValue = value
                    bestIndex = index
                }
            }
            let chosen = pool.remove(at: bestIndex)
            explorers.removeAll { $0.id == chosen.id }
            picked.append(chosen)
            perReason[chosen.reason, default: 0] += 1
        }
        return picked
    }

    // MARK: - Личная сортировка полок

    /// Обычная полка каталога («Популярные фильмы») под вкус зрителя: порядок
    /// каталога остаётся основой, вкус его мягко поправляет, а уже
    /// просмотренное уходит в конец. Без вкуса — как было.
    public func personalize(_ items: [MediaSummary], taste: TasteProfile) -> [MediaSummary] {
        guard !taste.isEmpty, items.count > 2 else { return items }
        let count = Double(items.count)
        let scored = items.enumerated().map { index, item -> (MediaSummary, Double) in
            let key = "\(item.kind.rawValue):\(item.id)"
            let order = 1 - Double(index) / count
            let affinities = item.genreIDs.map { taste.genres[$0] ?? 0 }
            let genre = affinities.isEmpty ? 0 : 0.5 * affinities.reduce(0, +) / Double(affinities.count) + 0.5 * (affinities.max() ?? 0)
            var score = order * 0.65 + genre * 0.25 + (taste.yearAffinity(item.year) - 0.5) * 0.1
            if taste.known.contains(key) { score -= 1 }
            return (item, score)
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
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
