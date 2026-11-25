import SwiftUI
import GrainMetadata
import GrainLibrary

/// Лента «Для вас» и полка «Похоже на…».
///
/// Кандидаты собираются параллельно: рекомендации каталога к пяти самым
/// весомым тайтлам зрителя, подборки по двум любимым жанрам и тренды.
/// Решает ``Recommender``. Результат держится полчаса или пока не
/// изменились тайтлы-зёрна — лишний раз ходить в каталог незачем.
@MainActor
@Observable
final class RecommendationsStore {
    private(set) var forYou: [Recommendation] = []
    /// Ещё похоже на самый весомый тайтл — отдельной полкой.
    private(set) var similar: (seed: MediaSummary, items: [MediaSummary])?
    private(set) var isLoading = false

    private(set) var dismissed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dismissedRecommendations") ?? [])

    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var loadedFor: [String] = []

    func refresh(model: AppModel, force: Bool = false) async {
        let taste = TasteProfile(history: model.history, watchlist: model.watchlist, startingGenres: model.startingGenres)
        let signature = taste.seeds.prefix(5).map { "\($0.item.kind.rawValue):\($0.item.id)" }
        guard force || signature != loadedFor || Date().timeIntervalSince(loadedAt) > 1800 else { return }
        guard !taste.isEmpty else {
            forYou = []
            similar = nil
            return
        }
        isLoading = true
        defer { isLoading = false }

        let catalog = model.catalog
        let seeds = taste.seeds.prefix(5).map(\.item)
        let genres = Array(taste.favoriteGenres.prefix(2))

        async let seedLists: [(MediaSummary, [MediaSummary])] = withTaskGroup(of: (Int, MediaSummary, [MediaSummary]).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask { (index, seed, (try? await catalog.recommendations(for: seed)) ?? []) }
            }
            var results: [(Int, MediaSummary, [MediaSummary])] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
        async let genreLists: [(Int, [MediaSummary])] = withTaskGroup(of: (Int, [MediaSummary]).self) { group in
            for genre in genres {
                group.addTask {
                    async let movies = catalog.discover(kind: .movie, genre: genre)
                    async let shows = catalog.discover(kind: .tv, genre: genre)
                    return (genre, ((try? await movies) ?? []) + ((try? await shows) ?? []))
                }
            }
            var results: [(Int, [MediaSummary])] = []
            for await result in group { results.append(result) }
            return results
        }
        async let trending = catalog.trending()

        let bySeed = await seedLists
        let candidates = Recommender.Candidates(
            bySeed: bySeed.map { (seed: $0.0, items: $0.1) },
            byGenre: await genreLists.map { (genre: $0.0, items: $0.1) },
            trending: (try? await trending) ?? []
        )
        let ranked = Recommender().rank(candidates, taste: taste, dismissed: dismissed, limit: 24)

        // «Похоже на…» — то, что не попало в «Для вас», от главного зерна.
        let shown = Set(ranked.map(\.id))
        let top = bySeed.first.map { seed, items in
            (seed, items.filter {
                let key = "\($0.kind.rawValue):\($0.id)"
                return !shown.contains(key) && !taste.known.contains(key) && !dismissed.contains(key) && $0.posterPath != nil
            })
        }

        withAnimation(Motion.spring) {
            forYou = ranked
            similar = top.flatMap { $0.1.count >= 4 ? (seed: $0.0, items: Array($0.1.prefix(15))) : nil }
        }
        loadedAt = Date()
        loadedFor = signature
        WidgetPublisher.publish(model: model)
    }

    /// Сменился зритель с другим порогом: прежнее показывать нельзя.
    func reset() {
        forYou = []
        similar = nil
        loadedFor = []
        loadedAt = .distantPast
    }

    /// «Не интересно»: тайтл уходит из рекомендаций навсегда.
    func dismiss(_ recommendation: Recommendation) {
        dismissed.insert(recommendation.id)
        UserDefaults.standard.set(Array(dismissed), forKey: "dismissedRecommendations")
        withAnimation(Motion.spring) {
            forYou.removeAll { $0.id == recommendation.id }
        }
    }
}

extension Recommendation.Reason {
    /// «Похоже на «Во все тяжкие»», «Вы любите криминал», «Популярно сейчас».
    var label: String {
        switch self {
        case .because(let seed): String(localized: "Похоже на «\(seed.title)»")
        case .genre(let id): GenreNames.name(id).map { String(localized: "Вы любите \($0)") } ?? String(localized: "В вашем вкусе")
        case .trending: String(localized: "Популярно сейчас")
        }
    }
}
