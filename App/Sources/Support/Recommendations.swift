import SwiftUI
import GrainMetadata
import GrainLibrary

/// Лента «Для вас» и полка «Похоже на…».
///
/// Кандидаты собираются параллельно: рекомендации каталога к пяти тайтлам-
/// зёрнам (три самых весомых и два случайных по весу — выбор меняется раз в
/// день), подборки по двум любимым жанрам и тренды. Решает ``Recommender``.
/// Результат держится полчаса или пока не изменились зёрна.
///
/// Здесь же копится отклик зрителя на ленту — показы, открытия и «Не
/// интересно», — у каждого зрителя свой. Из него лента учится.
@MainActor
@Observable
final class RecommendationsStore {
    private(set) var forYou: [Recommendation] = []
    /// Ещё похоже на самый весомый тайтл — отдельной полкой.
    private(set) var similar: (seed: MediaSummary, items: [MediaSummary])?
    private(set) var isLoading = false

    /// Вкус, по которому собрана лента, — для личной сортировки полок.
    private(set) var taste: TasteProfile?

    @ObservationIgnored private var feedback = TasteFeedback()
    @ObservationIgnored private var feedbackProfile: String?
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var loadedFor: [String] = []

    // MARK: - Отклик

    private static func feedbackKey(_ profile: String) -> String {
        ProfileStorage.key("tasteFeedback", for: profile)
    }

    /// Отклик нынешнего зрителя. Прежний общий список «Не интересно»
    /// достаётся основному зрителю — он и отказывался.
    private func loadFeedback(for profile: String) {
        guard feedbackProfile != profile else { return }
        feedbackProfile = profile
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.feedbackKey(profile)),
           let stored = try? JSONDecoder().decode(TasteFeedback.self, from: data) {
            feedback = stored
        } else {
            feedback = TasteFeedback()
            if profile == ViewerProfile.main, let old = defaults.stringArray(forKey: "dismissedRecommendations") {
                // Без жанров: вкус от старых отказов не меняется, но тайтлы не вернутся.
                for id in old { feedback.dismiss(id, genres: [], seed: nil) }
                defaults.removeObject(forKey: "dismissedRecommendations")
            }
        }
        feedback.prune()
        saveFeedback()
    }

    private func saveFeedback() {
        guard let profile = feedbackProfile, let data = try? JSONEncoder().encode(feedback) else { return }
        UserDefaults.standard.set(data, forKey: Self.feedbackKey(profile))
    }

    /// Карточку «Для вас» увидели.
    func recordShown(_ recommendation: Recommendation) {
        feedback.recordShown(recommendation.id, genres: recommendation.item.genreIDs)
        saveFeedback()
    }

    /// Карточку «Для вас» открыли.
    func recordOpened(_ recommendation: Recommendation) {
        feedback.recordOpened(recommendation.id, genres: recommendation.item.genreIDs)
        saveFeedback()
    }

    func refresh(model: AppModel, force: Bool = false) async {
        loadFeedback(for: model.activeProfile)
        let taste = TasteProfile(history: model.history, watchlist: model.watchlist,
                                 startingGenres: model.startingGenres, feedback: feedback)
        self.taste = taste
        // Зёрна меняются раз в день и у каждого зрителя свои.
        let day = UInt64(Date().timeIntervalSince1970 / 86_400)
        // hashValue у строк меняется от запуска к запуску — нужен свой, постоянный.
        let profileHash = model.activeProfile.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let salt = day &* 31 &+ profileHash
        let picked = taste.pickSeeds(5, salt: salt)
        let signature = picked.map { "\($0.item.kind.rawValue):\($0.item.id)" }
        guard force || signature != loadedFor || Date().timeIntervalSince(loadedAt) > 1800 else { return }
        guard !taste.isEmpty else {
            forYou = []
            similar = nil
            return
        }
        isLoading = true
        defer { isLoading = false }

        let catalog = model.catalog
        let seeds = picked.map(\.item)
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
        let ranked = Recommender().rank(candidates, taste: taste, feedback: feedback, limit: 24)
        let dismissed = feedback.dismissedIDs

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
        taste = nil
        loadedFor = []
        loadedAt = .distantPast
    }

    /// «Не интересно»: тайтл уходит навсегда, а его жанры и тайтл, из-за
    /// которого он попал в ленту, теряют вес во вкусе.
    func dismiss(_ recommendation: Recommendation) {
        feedback.dismiss(recommendation.id, genres: recommendation.item.genreIDs, seed: recommendation.seedKey)
        saveFeedback()
        withAnimation(Motion.spring) {
            forYou.removeAll { $0.id == recommendation.id }
        }
    }

    /// Полка каталога под вкус зрителя: просмотренное — в конец.
    func personalize(_ items: [MediaSummary]) -> [MediaSummary] {
        guard let taste else { return items }
        return Recommender().personalize(items, taste: taste)
    }
}

extension Recommendation.Reason {
    /// «Похоже на «Во все тяжкие»», «Вы любите криминал», «Популярно сейчас».
    var label: String {
        switch self {
        case .because(let seed): String(localized: "Похоже на «\(seed.title)»")
        case .genre(let id): GenreNames.name(id).map { String(localized: "Вы любите \($0)") } ?? String(localized: "В вашем вкусе")
        case .trending: String(localized: "Популярно сейчас")
        case .explore: String(localized: "Попробуйте новое")
        }
    }
}
