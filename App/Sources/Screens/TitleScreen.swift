import SwiftUI
import GrainCore
import GrainRelease
import GrainIndexers
import GrainMetadata
import GrainLibrary

/// Карточка фильма или сериала.
///
/// Сверху — кадр во всю ширину, в нём постер и название. Под ним главное
/// действие «Смотреть» и три второстепенных: «Буду смотреть», трейлер,
/// поделиться. Дальше — описание, серии, актёры и похожее. «Смотреть»
/// запускает сразу, если для тайтла уже выбран перевод; в первый раз
/// выезжает лист «Как смотреть».
struct TitleScreen: View {
    let item: MediaSummary
    /// Серия, которую запустить сразу, — так из ленты «Продолжить»
    /// открывается следующая серия.
    var autoplay: EpisodeTarget? = nil

    @Environment(AppModel.self) private var model
    @State private var movie: MovieDetails?
    @State private var show: ShowDetails?
    @State private var season: SeasonDetails?
    @State private var selectedSeason = 1
    @State private var loadError: String?
    @State private var trailers: [Trailer] = []
    @State private var similar: [MediaSummary] = []
    @State private var overviewExpanded = false
    @State private var playingTrailer: Trailer?
    /// Поиск раздач, начатый заранее — пока зритель читает карточку. Нажатие
    /// «Смотреть» или на серию тогда не ждёт индексатор. Ключ — сезон,
    /// у фильма — ноль.
    @State private var searches: [Int: Task<[TorrentCandidate], Error>] = [:]

    @State private var watch = WatchState.idle
    @State private var sheet: SheetContent?
    @State private var destination: Route?
    @State private var autoplayed = false
    @Namespace private var seasonPill

    private enum WatchState: Equatable {
        case idle
        case searching
        case failed(String)
    }

    private struct SheetContent: Identifiable {
        let id = UUID()
        let options: WatchOptions
        let target: EpisodeTarget?
        var notice: String? = nil
    }

    /// Серия, для которой открыт лист перед запуском.
    @State private var episodeSheet: Episode?

    private var titleKey: String { "\(item.kind.rawValue):\(item.id)" }
    private var remembered: ChoiceMemory.Choice? { model.memory.choice(for: titleKey) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 22) {
                    // На широком окне кнопки и описание — колонкой
                    // читаемой ширины, а не во всю ширину экрана.
                    VStack(alignment: .leading, spacing: 22) {
                        chips
                            .appear()
                        watchButton
                            .appear(delay: 0.05)
                        secondaryActions
                            .appear(delay: 0.08)
                        about
                            .appear(delay: 0.11)
                    }
                    .frame(maxWidth: ReadableWidth.column, alignment: .leading)
                    if show != nil { episodes.appear(delay: 0.14) }
                    if !cast.isEmpty { castRow.appear(delay: 0.17) }
                    if !similar.isEmpty { similarRow.appear(delay: 0.2) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .background(Palette.ground)
        .ignoresSafeArea(edges: .top)
        .sensoryFeedback(.selection, trigger: selectedSeason)
        .sensoryFeedback(.error, trigger: watch) { _, new in
            if case .failed = new { return true }
            return false
        }
        .inlineNavigationTitle()
        .clearNavigationBar()
        .task { await loadDetails() }
        .task { await loadExtras() }
        .onAppear { model.warmUpEngine() }
        .task(id: selectedSeason) {
            await loadSeason()
            prefetch(season: item.kind == .tv ? selectedSeason : nil)
            await autoplayIfNeeded()
        }
        .task { await autoplayMovieIfNeeded() }
        .sheet(item: $sheet) { content in
            WatchSheet(title: item.title, item: item, options: content.options, target: content.target,
                       notice: content.notice, initial: remembered) { voice, tier in
                sheet = nil
                start(voice, tier, target: content.target)
            }
            .presentationDetents([.fraction(0.78), .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(.ultraThinMaterial)
            .presentationCornerRadius(32)
            .closableSheet(width: 580, height: 760)
        }
        .sheet(item: $episodeSheet) { episode in
            let target = EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber)
            EpisodeSheet(
                item: item,
                episode: episode,
                progress: model.history.progress(titleKey: titleKey, season: target.season, episode: target.episode),
                remembered: remembered,
                pinned: model.memory.pinnedSource(for: titleKey),
                load: { try await options(for: target) },
                onStart: { voice, tier in
                    episodeSheet = nil
                    start(voice, tier, target: target)
                },
                onResume: { progress in
                    episodeSheet = nil
                    destination = .preparation(session(resuming: progress))
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Palette.ground)
            .closableSheet(width: 600, height: 760)
        }
        .sheet(item: $playingTrailer) { trailer in
            TrailerSheet(trailer: trailer, title: item.title)
                .presentationDetents([.medium])
                .presentationBackground(.black)
                .preferredColorScheme(.dark)
                .closableSheet(width: 860, height: 600)
        }
        .navigationDestination(item: $destination) { route in
            RouteView(route: route)
        }
    }

    // MARK: - Шапка

    /// Кадр во всю ширину, в нём постер и название. При оттягивании вниз
    /// кадр растёт от нижнего края, при прокрутке вверх отстаёт.
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            // Затемнение — часть кадра, а не слой поверх: при параллаксе
            // они двигаются вместе. Раньше кадр уезжал из-под затемнения,
            // и низ картинки оказывался голым.
            CatalogImage(url: model.images.url(item.backdropPath ?? item.posterPath, .backdropLarge))
                .frame(height: 440)
                .frame(maxWidth: .infinity)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.45), location: 0),
                            .init(color: .clear, location: 0.25),
                            .init(color: Palette.ground.opacity(0.55), location: 0.6),
                            .init(color: Palette.ground, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .clipped()
                .visualEffect { content, proxy in
                    let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                    return content
                        .scaleEffect(y > 0 ? 1 + y / 440 : 1, anchor: .bottom)
                        .offset(y: y < 0 ? -y * 0.4 : 0)
                }

            HStack(alignment: .bottom, spacing: 14) {
                CatalogImage(url: model.images.url(item.posterPath, .poster))
                    .frame(width: 104, height: 156)
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.15))
                    }
                    .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 30, weight: .heavy))
                        .lineLimit(3)
                        .minimumScaleFactor(0.65)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.originalTitle != item.title {
                        Text(item.originalTitle)
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                    }
                    if !facts.isEmpty {
                        Text(facts)
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Palette.secondary)
                            .contentTransition(.opacity)
                            .animation(Motion.spring, value: facts)
                    }
                }
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 16)
            .appear()
        }
    }

    /// Год, длительность, сезоны.
    private var facts: String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let runtime = movie?.runtime, runtime > 0 { parts.append(Self.duration(runtime)) }
        if let show {
            let count = show.regularSeasons.count
            parts.append("\(count) " + Plural.form(count, "сезон", "сезона", "сезонов"))
        }
        return parts.joined(separator: " · ")
    }

    /// Оценка и жанры — капсулами.
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if item.voteAverage > 0 {
                    Label(String(format: "%.1f", item.voteAverage), systemImage: "star.fill")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(item.voteAverage >= 7.5 ? Palette.onAccent : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background {
                            if item.voteAverage >= 7.5 {
                                Capsule().fill(Palette.accentGradient)
                            } else {
                                Capsule().fill(Palette.surface)
                            }
                        }
                }
                ForEach((movie?.genres ?? show?.genres ?? []).prefix(4)) { genre in
                    Text(genre.name.capitalized(with: Locale(identifier: "ru")))
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Palette.surface, in: .capsule)
                        .overlay { Capsule().strokeBorder(Palette.line) }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var overview: String { movie?.summary.overview ?? show?.summary.overview ?? item.overview }
    private var cast: [CastMember] { movie?.cast ?? show?.cast ?? [] }

    // MARK: - Смотреть

    private var watchButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                if let resume = resumable {
                    destination = .preparation(session(resuming: resume))
                } else {
                    Task { await startWatching(target: defaultTarget, forceSheet: false) }
                }
            } label: {
                AccentButtonLabel(
                    title: watch == .searching ? "Ищем раздачи…" : watchTitle,
                    systemImage: resumable != nil ? "play.circle.fill" : "play.fill",
                    isBusy: watch == .searching
                )
            }
            .buttonStyle(.pressable(scale: 0.97))
            .disabled(watch == .searching || (item.kind == .movie && movie == nil && loadError == nil))

            if let resume = resumable, resume.duration > 0 {
                ProgressBar(fraction: resume.fraction)
                    .padding(.horizontal, 4)
            }

            if let remembered, let label = rememberedLabel(remembered) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .foregroundStyle(Palette.accent)
                    Text(label)
                        .foregroundStyle(Palette.secondary)
                    Spacer()
                    Button("Изменить") {
                        Task { await startWatching(target: defaultTarget, forceSheet: true) }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.accent)
                }
                .font(.footnote)
            }

            if case .failed(let message) = watch {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Palette.warn)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: watch)
    }

    /// «Буду смотреть», трейлер, поделиться — ровным рядом под «Смотреть».
    private var secondaryActions: some View {
        let saved = model.isInWatchlist(item)
        return HStack(spacing: 10) {
            ActionTile(
                title: saved ? "В списке" : "Буду смотреть",
                systemImage: saved ? "heart.fill" : "heart",
                highlighted: saved
            ) {
                withAnimation(Motion.spring) { _ = model.toggleWatchlist(item) }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: saved)
            ActionTile(title: "Трейлер", systemImage: "play.rectangle", dimmed: trailers.isEmpty) {
                playingTrailer = trailers.first
            }
            .disabled(trailers.isEmpty)
            ShareLink(item: shareURL, subject: Text(item.title), message: Text("«\(item.title)» — посмотри")) {
                ActionTileLabel(title: "Поделиться", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.pressable)
        }
    }

    private var shareURL: URL {
        URL(string: "https://www.themoviedb.org/\(item.kind == .movie ? "movie" : "tv")/\(item.id)")!
    }

    /// Слоган и описание: четыре строки, остальное — по «Ещё».
    @ViewBuilder
    private var about: some View {
        if movie?.tagline?.isEmpty == false || !overview.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let tagline = movie?.tagline, !tagline.isEmpty {
                    // В каталоге слоган бывает уже в кавычках — не удваиваем.
                    Text("«\(tagline.trimmingCharacters(in: CharacterSet(charactersIn: "«»\"“” ")))»")
                        .font(.subheadline.italic().weight(.medium))
                        .foregroundStyle(Palette.accentSoft)
                }
                if !overview.isEmpty {
                    Text(overview)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                        .lineSpacing(3)
                        .lineLimit(overviewExpanded ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                    if overview.count > 220 {
                        Button(overviewExpanded ? "Свернуть" : "Ещё") {
                            withAnimation(Motion.spring) { overviewExpanded.toggle() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                    }
                }
            }
        }
    }

    private var watchTitle: String {
        if let resume = resumable {
            if let season = resume.season, let episode = resume.episode {
                return "Продолжить S\(season)E\(episode)"
            }
            return "Продолжить с \(Self.clock(resume.position))"
        }
        guard show != nil, let target = defaultTarget else { return "Смотреть" }
        return "Смотреть S\(target.season)E\(target.episode)"
    }

    /// Последнее недосмотренное в этом тайтле — его и продолжаем.
    private var resumable: WatchProgress? {
        guard let latest = model.history.latest(titleKey: titleKey),
              latest.resumePosition != nil else { return nil }
        return latest
    }

    /// Какую серию предложить: следующую после досмотренной, иначе
    /// первую серию выбранного сезона.
    private var defaultTarget: EpisodeTarget? {
        guard show != nil else { return nil }
        if let latest = model.history.latest(titleKey: titleKey), latest.isFinished,
           let s = latest.season, let e = latest.episode,
           let next = nextEpisode(
               season: s, episode: e + 1,
               episodesInSeason: s == season?.seasonNumber ? season?.episodes.count : nil,
               lastSeason: show?.regularSeasons.last?.seasonNumber
           ) {
            return EpisodeTarget(season: next.season, episode: next.episode)
        }
        return EpisodeTarget(season: selectedSeason, episode: season?.episodes.first?.episodeNumber ?? 1)
    }

    /// Продолжение идёт на той же раздаче, что и в прошлый раз: другой
    /// рип может отличаться монтажом.
    private func session(resuming progress: WatchProgress) -> WatchSession {
        WatchSession(
            item: item,
            candidate: progress.candidate,
            target: progress.season.flatMap { s in progress.episode.map { EpisodeTarget(season: s, episode: $0) } },
            voice: progress.voice
        )
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: - Автозапуск

    /// Следующая серия из ленты «Продолжить». Номер проверяется по сезону:
    /// восьмая серия семисерийного сезона — это первая серия следующего.
    private func autoplayIfNeeded() async {
        guard !autoplayed, let autoplay, show != nil else { return }
        if season?.seasonNumber != autoplay.season, selectedSeason != autoplay.season {
            selectedSeason = autoplay.season
            return
        }
        guard season?.seasonNumber == autoplay.season else { return }
        autoplayed = true
        guard let next = nextEpisode(
            season: autoplay.season, episode: autoplay.episode,
            episodesInSeason: season?.episodes.count,
            lastSeason: show?.regularSeasons.last?.seasonNumber
        ) else {
            watch = .failed("Это была последняя серия.")
            return
        }
        if next.season != selectedSeason { selectedSeason = next.season }
        await startWatching(target: EpisodeTarget(season: next.season, episode: next.episode), forceSheet: false)
    }

    private func autoplayMovieIfNeeded() async {
        guard !autoplayed, autoplay != nil, item.kind == .movie else { return }
        while movie == nil, loadError == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        autoplayed = true
        await startWatching(target: nil, forceSheet: false)
    }

    /// Подпись запомненного выбора: «LostFilm · Full HD».
    private func rememberedLabel(_ choice: ChoiceMemory.Choice) -> String? {
        let voice = choice.voiceKey.hasPrefix("studio:")
            ? String(choice.voiceKey.dropFirst("studio:".count)).capitalized
            : nil
        return [voice, choice.tier.label].compactMap { $0 }.joined(separator: " · ")
    }

    /// Варианты для фильма или серии: только раздачи, где эта серия есть,
    /// закреплённая за сериалом раздача — первой.
    private func options(for target: EpisodeTarget?) async throws -> WatchOptions {
        let candidates = try await candidates(season: target?.season)
        return WatchOptionsBuilder().build(
            from: candidates,
            preferences: model.preferences,
            remembered: remembered?.voiceKey,
            learned: model.memory.learned,
            season: target?.season,
            episode: target?.episode,
            preferring: model.memory.pinnedSource(for: titleKey)
        )
    }

    /// Запуск выбранного: запоминаем выбор и открываем подготовку.
    private func start(_ voice: WatchOptions.Voice, _ tier: WatchOptions.Tier, target: EpisodeTarget?) {
        model.memory.record(.init(voiceKey: voice.identity.key, tier: tier.tier), for: titleKey)
        destination = .preparation(WatchSession(
            item: item, candidate: tier.best, target: target, voice: voice.identity.label,
            alternates: tier.alternatives,
            reserves: Self.reserves(voice, around: tier),
            runtime: movie?.runtime ?? season?.typicalRuntime
        ))
    }

    /// Только отладка: запуск без листа, чтобы проверять подготовку и
    /// плеер в симуляторе без касаний (`GRAIN_AUTOSTART=1`).
    private static var autostartForTesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["GRAIN_AUTOSTART"] != nil
        #else
        false
        #endif
    }

    /// Лучшие раздачи того же перевода в других качествах: сначала ниже
    /// выбранного — они легче и быстрее, потом выше.
    static func reserves(_ voice: WatchOptions.Voice, around tier: WatchOptions.Tier) -> [TorrentCandidate] {
        guard let index = voice.tiers.firstIndex(where: { $0.tier == tier.tier }) else { return [] }
        let lower = voice.tiers[(index + 1)...].map(\.best)
        let higher = voice.tiers[..<index].reversed().map(\.best)
        return Array((lower + higher).prefix(3))
    }

    private func startWatching(target: EpisodeTarget?, forceSheet: Bool) async {
        watch = .searching
        do {
            let options = try await options(for: target)
            guard !options.isEmpty else {
                watch = .failed(target == nil
                    ? "Раздач не нашлось. Возможно, фильм ещё не вышел в хорошем качестве."
                    : "Раздач с этой серией не нашлось.")
                return
            }
            watch = .idle

            // Выбор уже сделан раньше и такой перевод есть — запускаем сразу.
            // Нет его в этом сезоне — не подменяем другим молча, а спрашиваем.
            if !forceSheet, let remembered,
               let voice = options.voice(remembered.voiceKey),
               let tier = voice.tier(remembered.tier) ?? voice.tier(voice.recommendedTier) {
                start(voice, tier, target: target)
            } else if Self.autostartForTesting, let pick = options.recommended {
                start(pick.voice, pick.tier, target: target)
            } else {
                let notice: String? = remembered.flatMap { choice in
                    options.voice(choice.voiceKey) == nil
                        ? "«\(rememberedLabel(choice) ?? "Прежний перевод")» здесь не нашлось — выберите другой."
                        : nil
                }
                sheet = SheetContent(options: options, target: target, notice: forceSheet ? nil : notice)
            }
        } catch let error as IndexerError {
            watch = .failed(error.message)
        } catch {
            watch = .failed(error.localizedDescription)
        }
    }

    /// Запрос к индексатору из карточки каталога: IMDb-ID для точного
    /// поиска и хронометраж, чтобы восстановить разрешение по битрейту.
    private func indexerQuery(season number: Int?) async throws -> IndexerQuery {
        // Поиск запускается заранее, при открытии карточки, а подробности
        // приходят чуть позже. Раньше он падал с «карточка не загружена»,
        // и первое нажатие «Смотреть» показывало ошибку — срабатывало
        // только второе.
        let deadline = Date().addingTimeInterval(15)
        while movie == nil, show == nil, loadError == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        if let movie {
            return IndexerQuery(
                imdbID: movie.imdbID, tmdbID: movie.summary.id,
                title: movie.summary.title, originalTitle: movie.summary.originalTitle,
                year: movie.summary.year, mediaType: .movie, runtimeMinutes: movie.runtime
            )
        }
        guard let show else {
            // Каталог не ответил — ищем по тому, что известно из списка:
            // название, оригинальное название и год.
            return IndexerQuery(
                title: item.title, originalTitle: item.originalTitle, year: item.year,
                season: item.kind == .tv ? number : nil,
                mediaType: item.kind == .tv ? .series : .movie
            )
        }
        let details = number == season?.seasonNumber ? season : nil
        return CatalogQuery.show(show, season: number, details: details)
    }


    // MARK: - Серии

    @ViewBuilder
    private var episodes: some View {
        if let show {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "Серии")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(show.regularSeasons) { item in
                            let isSelected = item.seasonNumber == selectedSeason
                            Button {
                                withAnimation(Motion.spring) { selectedSeason = item.seasonNumber }
                            } label: {
                                Text("Сезон \(item.seasonNumber)")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .foregroundStyle(isSelected ? Palette.onAccent : .primary)
                                    .background {
                                        if isSelected {
                                            Capsule().fill(Palette.accentGradient)
                                                .matchedGeometryEffect(id: "pill", in: seasonPill)
                                        } else {
                                            Capsule().fill(Palette.surface)
                                        }
                                    }
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }
                .scrollClipDisabled()

                if season == nil {
                    ForEach(0..<3, id: \.self) { _ in
                        SkeletonBlock(cornerRadius: 16).frame(height: 96)
                    }
                }
                ForEach(season?.episodes ?? []) { episode in
                    let progress = model.history.progress(
                        titleKey: titleKey, season: episode.seasonNumber, episode: episode.episodeNumber
                    )
                    Button {
                        // Серия не запускается вслепую: лист покажет, откуда
                        // она пойдёт, и даст всё поменять.
                        episodeSheet = episode
                    } label: {
                        EpisodeCard(episode: episode, images: model.images, progress: progress)
                    }
                    .buttonStyle(.pressable(scale: 0.98))
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 12)),
                        removal: .opacity
                    ))
                }
            }
        }
    }

    // MARK: - Раздачи заранее

    private func prefetch(season: Int?) {
        let key = season ?? 0
        guard searches[key] == nil else { return }
        searches[key] = Task { [model] in
            let query = try await indexerQuery(season: season)
            return try await model.indexer.search(query)
        }
    }

    /// Раздачи сезона или фильма. Упавший заранее поиск не залипает:
    /// следующее нажатие пробует снова.
    private func candidates(season: Int?) async throws -> [TorrentCandidate] {
        let key = season ?? 0
        if searches[key] == nil { prefetch(season: season) }
        do {
            return try await searches[key]!.value
        } catch {
            searches[key] = nil
            throw error
        }
    }

    // MARK: - Люди и похожее

    private var castRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "В ролях")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(cast.prefix(15)) { person in
                        NavigationLink(value: Route.person(person.id)) {
                            VStack(spacing: 6) {
                                CatalogImage(url: model.images.url(person.profilePath, .profile))
                                    .frame(width: 72, height: 72)
                                    .clipShape(.circle)
                                    .overlay { Circle().strokeBorder(.white.opacity(0.1)) }
                                Text(person.name)
                                    .font(.caption.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                if let character = person.character, !character.isEmpty {
                                    Text(character)
                                        .font(.caption2)
                                        .foregroundStyle(Palette.tertiary)
                                        .multilineTextAlignment(.center)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 80)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var similarRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Похожее")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(similar.prefix(15)) { other in
                        NavigationLink(value: Route.title(other)) {
                            PosterCard(item: other, images: model.images, width: 108)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    // MARK: - Загрузка

    private func loadDetails() async {
        do {
            switch item.kind {
            case .movie:
                movie = try await model.catalog.movie(id: item.id)
                prefetch(season: nil)
            case .tv:
                let details = try await model.catalog.show(id: item.id)
                show = details
                if let first = details.regularSeasons.first?.seasonNumber, selectedSeason != first {
                    selectedSeason = first
                }
            }
        } catch let error as TMDBClient.TMDBError {
            loadError = error.message
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadSeason() async {
        guard item.kind == .tv else { return }
        let loaded = try? await model.catalog.season(showID: item.id, number: selectedSeason)
        withAnimation(Motion.spring) { season = loaded }
    }

    /// Трейлеры и похожее — вторым потоком: карточка не должна их ждать.
    private func loadExtras() async {
        async let videos = model.catalog.trailers(for: item)
        async let related = model.catalog.recommendations(for: item)
        let loadedTrailers = (try? await videos) ?? []
        let loadedSimilar = ((try? await related) ?? []).filter { $0.posterPath != nil }
        withAnimation(Motion.spring) {
            trailers = loadedTrailers
            similar = loadedSimilar
        }
    }

    private static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes) мин"
    }
}

