import SwiftUI
import GrainCore
import GrainMetadata

/// Поиск по каталогу: фильмы, сериалы и люди.
///
/// Пока запроса нет, экран — обзор: недавние и популярные запросы, жанры
/// плитками. С запросом — лучшее совпадение крупно, люди лентой и сетка
/// остального.
struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results = SearchResults()
    @State private var isSearching = false
    @State private var error: String?
    /// Нашлось только в другой раскладке — показываем, что искали на самом деле.
    @State private var corrected: String?
    @State private var path: [Route] = []
    @State private var trending: [MediaSummary] = []
    @State private var scope: Scope = .all
    /// Недавние запросы — строками через перевод строки, свежие первыми.
    /// Недавние запросы — у каждого зрителя свои.
    @State private var recentRaw = ""
    @Namespace private var zoom

    enum Scope: String, CaseIterable, Hashable {
        case all, movies, shows

        var title: String {
            switch self {
            case .all: String(localized: "Всё")
            case .movies: String(localized: "Фильмы")
            case .shows: String(localized: "Сериалы")
            }
        }
    }

    /// Недавние без «лесенки» одного запроса: «полицейский с»,
    /// «полицейский с р» и «полицейский с руб» — это один поиск, остаётся
    /// самый свежий вариант.
    private var recent: [String] { Self.distinct(recentRaw.split(separator: "\n").map(String.init)) }

    static func distinct(_ list: [String]) -> [String] {
        var kept: [String] = []
        for text in list {
            let lower = text.lowercased()
            if kept.contains(where: { lower.hasPrefix($0.lowercased()) || $0.lowercased().hasPrefix(lower) }) { continue }
            kept.append(text)
        }
        return kept
    }

    private var media: [MediaSummary] {
        switch scope {
        case .all: results.media
        case .movies: results.media.filter { $0.kind == .movie }
        case .shows: results.media.filter { $0.kind == .tv }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: GSpace.xl) {
                    header
                    content
                }
                .padding(.bottom, GSpace.xxxl)
                .frame(maxWidth: GPlatform.isMac ? 1280 : .infinity, alignment: .leading)
                .animation(GMotion.spring, value: results)
                .animation(GMotion.spring, value: query.isEmpty)
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollIndicators(.hidden)
            .debugScrollable()
            .background(GColor.ground)
            .hiddenNavigationBar()
            .task(id: query) { await search() }
            .task { await loadTrending() }
            // Недавние — свои у каждого зрителя: читаются при смене и
            // записываются при каждом изменении.
            .onChange(of: model.activeProfile, initial: true) { _, profile in
                recentRaw = UserDefaults.standard.string(forKey: ProfileStorage.key("recentSearches", for: profile)) ?? ""
            }
            .onChange(of: recentRaw) { _, value in
                UserDefaults.standard.set(value, forKey: ProfileStorage.key("recentSearches", for: model.activeProfile))
            }
            .popsOnSwipeBack {
                guard !path.isEmpty else { return }
                withAnimation(Motion.spring) { _ = path.removeLast() }
            }
            // Запрос из Siri или «Команд».
            .onChange(of: model.requestedSearch, initial: true) { _, text in
                guard let text else { return }
                model.requestedSearch = nil
                path = []
                query = text
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .debugSearch)) { note in
                query = note.object as? String ?? ""
            }
            #endif
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route, zoom: zoom)
            }
        }
    }

    // MARK: - Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: GSpace.l) {
            Text("Поиск")
                .font(.gTitle)
                .tracking(-0.6)
                .foregroundStyle(GColor.textPrimary)
            GSearchField(String(localized: "Фильм, сериал, актёр или режиссёр"), text: $query, autofocus: GPlatform.isMac) {
                remember(query)
            }
            if !query.isEmpty, !results.media.isEmpty {
                GSegmented(Scope.allCases, selection: $scope) { $0.title }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, GSpace.gutter)
        .padding(.top, GPlatform.isMac ? GSpace.xxl : GSpace.l)
    }

    @ViewBuilder
    private var content: some View {
        let text = query.trimmingCharacters(in: .whitespaces)
        if text.count < 2 {
            browse.transition(.opacity)
        } else if let error {
            GEmptyState(String(localized: "Поиск не удался"), symbol: "wifi.exclamationmark", message: error, art: .offline, actionTitle: String(localized: "Повторить")) {
                Task { await search() }
            }
            .padding(.top, GSpace.xxl)
        } else if results.isEmpty && isSearching {
            skeleton
        } else if results.isEmpty {
            GEmptyState(String(localized: "Ничего не нашлось"), symbol: "sparkle.magnifyingglass",
                        message: String(localized: "Попробуйте другое название, оригинальное название или год: «Дюна 2021»."), art: .search)
                .padding(.top, GSpace.xxl)
        } else {
            found.transition(.opacity)
        }
    }

    // MARK: - Обзор без запроса

    private var browse: some View {
        VStack(alignment: .leading, spacing: GSpace.section) {
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: GSpace.m) {
                    GSectionHeader(String(localized: "Недавние"), actionTitle: String(localized: "Очистить")) {
                        withAnimation(GMotion.spring) { recentRaw = "" }
                    }
                    FlowLayout(spacing: GSpace.s) {
                        ForEach(recent, id: \.self) { text in
                            GChip(text, symbol: "clock.arrow.circlepath") { query = text }
                        }
                    }
                }
                .padding(.horizontal, GSpace.gutter)
            }
            if !trending.isEmpty {
                // Чарт недели: три строки с номером и постером, листается
                // вбок колонками. Нажатие сразу открывает фильм — не нужно
                // искать то, что и так видно.
                VStack(alignment: .leading, spacing: GSpace.m) {
                    GSectionHeader(String(localized: "Сейчас ищут"))
                        .padding(.horizontal, GSpace.gutter)
                    ScrollView(.horizontal) {
                        LazyHGrid(rows: Array(repeating: GridItem(.fixed(GPlatform.isMac ? 84 : 76), spacing: GSpace.s), count: 3),
                                  spacing: GSpace.l) {
                            ForEach(Array(trending.prefix(12).enumerated()), id: \.element.id) { index, item in
                                NavigationLink(value: Route.title(item)) {
                                    ChartRow(rank: index + 1, item: item, images: model.images)
                                }
                                .buttonStyle(.pressable(scale: 0.97))
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, GSpace.gutter)
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .horizontalScrollRegion()
                }
            }
            VStack(alignment: .leading, spacing: GSpace.m) {
                GSectionHeader(String(localized: "Жанры"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: GPlatform.isMac ? 220 : 160), spacing: GSpace.m)],
                          spacing: GSpace.m) {
                    ForEach(Array(GenreChoice.all.enumerated()).filter { !model.isChild || !$0.element.isGrim }, id: \.element.id) { index, genre in
                        NavigationLink(value: Route.genre(index)) {
                            CategoryTile(title: genre.name, symbol: genre.symbol, tint: genre.tint,
                                         artKey: "genre-\(genre.name)-all", fill: true) {
                                guard let (media, id) = genre.id(for: .all) else { return [] }
                                return try await model.catalog.discover(kind: media, genre: id)
                            }
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                    }
                }
            }
            .padding(.horizontal, GSpace.gutter)
        }
    }

    // MARK: - Результаты

    private var found: some View {
        VStack(alignment: .leading, spacing: GSpace.section) {
            if let corrected {
                Text("Показаны результаты для «\(corrected)»")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(GColor.textSecondary)
                    .padding(.horizontal, GSpace.gutter)
                    .padding(.bottom, -GSpace.l)
            }
            if scope == .all, let best = results.media.first(where: { $0.backdropPath != nil }) {
                bestMatch(best)
            }
            if scope == .all, !results.people.isEmpty { people }
            if !media.isEmpty { titles }
        }
    }

    /// Лучшее совпадение — крупно, с кадром и кнопкой.
    private func bestMatch(_ item: MediaSummary) -> some View {
        let source = "search-best-\(item.kind.rawValue)-\(item.id)"
        return VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(String(localized: "Лучшее совпадение"))
            NavigationLink(value: Route.title(item, zoom: source)) {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(url: model.images.url(item.backdropPath, .backdropLarge))
                        .overlay {
                            LinearGradient(colors: [.clear, .black.opacity(0.2), .black.opacity(0.85)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    HStack(alignment: .bottom, spacing: GSpace.l) {
                        GPosterArt(image: model.images.url(item.posterPath, .poster))
                            .frame(width: GPlatform.isMac ? 120 : 84, height: GPlatform.isMac ? 180 : 126)
                            .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                        VStack(alignment: .leading, spacing: GSpace.xs + 2) {
                            Text(item.kind == .movie ? "Фильм" : "Сериал").gEyebrowStyle(.white.opacity(0.7))
                            Text(item.title)
                                .font(.system(size: GPlatform.isMac ? 28 : 21, weight: .bold))
                                .tracking(-0.4)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            HStack(spacing: 7) {
                                if item.voteAverage > 0 {
                                    GRatingLabel(item.voteAverage)
                                        .foregroundStyle(item.voteAverage >= 7.5 ? GColor.positive : .white)
                                }
                                Text(MediaLabel.meta(item, genres: 2))
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .lineLimit(1)
                            if GPlatform.isMac, !item.overview.isEmpty {
                                Text(item.overview)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(2)
                                    .frame(maxWidth: 560, alignment: .leading)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(GPlatform.isMac ? GSpace.xl : GSpace.l)
                }
                .frame(height: GPlatform.isMac ? 300 : 230)
                .frame(maxWidth: .infinity)
                .clipShape(.rect(cornerRadius: GRadius.xl, style: .continuous))
                .environment(\.colorScheme, .dark)
                .matchedTransitionSource(id: source, in: zoom)
                .hoverLift(1.01)
            }
            .buttonStyle(.pressable(scale: 0.98))
            .simultaneousGesture(TapGesture().onEnded { remember(query) })
        }
        .padding(.horizontal, GSpace.gutter)
    }

    private var people: some View {
        GShelf(String(localized: "Люди"), spacing: GSpace.l) {
            ForEach(results.people) { person in
                NavigationLink(value: Route.person(person.id)) {
                    VStack(spacing: GSpace.s) {
                        RemoteImage(url: model.images.url(person.profilePath, .profile))
                            .overlay {
                                if person.profilePath == nil {
                                    Text(initials(person.name))
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(GColor.textSecondary)
                                }
                            }
                            .frame(width: GPlatform.isMac ? 96 : 76, height: GPlatform.isMac ? 96 : 76)
                            .clipShape(.circle)
                            .overlay { Circle().strokeBorder(GColor.hairline) }
                            .hoverLift()
                        VStack(spacing: 2) {
                            Text(person.name)
                                .font(.gCardTitle)
                                .foregroundStyle(GColor.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                            if let known = person.knownFor.first {
                                Text(known)
                                    .font(.gCaption)
                                    .foregroundStyle(GColor.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(width: GPlatform.isMac ? 112 : 92)
                }
                .buttonStyle(.pressable)
                .simultaneousGesture(TapGesture().onEnded { remember(query) })
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: GSpace.m) {
            GSectionHeader(scope == .all ? String(localized: "Фильмы и сериалы") : scope.title, subtitle: countLabel(media.count))
            LazyVGrid(columns: PosterGrid.columns, spacing: GSpace.xl) {
                ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                    let source = "search-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: source)) {
                        GridPoster(item: item, images: model.images)
                            .matchedTransitionSource(id: source, in: zoom)
                    }
                    .buttonStyle(.pressable)
                    .scrollDepth()
                    .simultaneousGesture(TapGesture().onEnded { remember(query) })
                    .appear(delay: Double(index % 12) * 0.025)
                }
            }
        }
        .padding(.horizontal, GSpace.gutter)
    }

    private var skeleton: some View {
        LazyVGrid(columns: PosterGrid.columns, spacing: GSpace.xl) {
            ForEach(0..<9, id: \.self) { _ in
                VStack(alignment: .leading, spacing: GSpace.s) {
                    SkeletonBlock(cornerRadius: GRadius.card).aspectRatio(2 / 3, contentMode: .fit)
                    SkeletonBlock(cornerRadius: 4).frame(height: 10).padding(.trailing, 24)
                }
            }
        }
        .padding(.horizontal, GSpace.gutter)
    }

    // MARK: - Помощники

    private func countLabel(_ count: Int) -> String {
        let tail = count % 100, last = count % 10
        let word = (11...14).contains(tail) ? String(localized: "результатов") : last == 1 ? String(localized: "результат") : (2...4).contains(last) ? String(localized: "результата") : String(localized: "результатов")
        return "\(count) \(word)"
    }

    private func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }

    /// Запрос попадает в недавние, когда по нему что-то открыли.
    private func remember(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return }
        recentRaw = Self.distinct([trimmed] + recent).prefix(8).joined(separator: "\n")
    }

    private func loadTrending() async {
        guard trending.isEmpty else { return }
        trending = (try? await model.catalog.trendingToday()) ?? []
    }

    /// Ищет с небольшой задержкой, чтобы не дёргать каталог на каждую букву.
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = SearchResults(); error = nil; corrected = nil; scope = .all; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        isSearching = true
        defer { isSearching = false }
        do {
            var found = try await model.catalog.searchAll(text)
            var fixed: String?
            // «штеукыеуддфк» — это «interstellar» в русской раскладке.
            if found.isEmpty, let swapped = KeyboardLayout.swapped(text) {
                let retry = try await model.catalog.searchAll(swapped)
                if !retry.isEmpty { found = retry; fixed = swapped }
            }
            withAnimation(GMotion.spring) {
                results = found
                corrected = fixed
            }
            error = nil
        } catch is CancellationError {
            return
        } catch let failure as TMDBClient.TMDBError {
            if case .transport = failure, Task.isCancelled { return }
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Строка чарта: крупный номер, постер, название и год с типом.
private struct ChartRow: View {
    let rank: Int
    let item: MediaSummary
    let images: TMDBImages

    var body: some View {
        HStack(spacing: GSpace.m) {
            Text("\(rank)")
                .font(.system(size: 26, weight: .bold).monospacedDigit())
                .foregroundStyle(GColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 34, alignment: .trailing)
            RemoteImage(url: images.url(item.posterPath, .posterSmall))
                .frame(width: GPlatform.isMac ? 52 : 48, height: GPlatform.isMac ? 78 : 72)
                .clipShape(.rect(cornerRadius: GRadius.s, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GColor.textPrimary)
                    .lineLimit(2)
                Text([item.year.map(String.init), item.kind == .movie ? String(localized: "Фильм") : String(localized: "Сериал")]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(GColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .frame(width: GPlatform.isMac ? 340 : 300, alignment: .leading)
        .contentShape(.rect)
    }
}
