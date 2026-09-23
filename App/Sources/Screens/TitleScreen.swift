import SwiftUI
import GrainCore
import GrainRelease
import GrainIndexers
import GrainMetadata
import GrainLibrary

/// Карточка фильма или сериала.
///
/// «Смотреть» запускает сразу, если для тайтла уже выбран перевод, — тогда
/// рядом с кнопкой видно, какой, и его можно сменить. В первый раз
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
    }

    private var titleKey: String { "\(item.kind.rawValue):\(item.id)" }
    private var remembered: ChoiceMemory.Choice? { model.memory.choice(for: titleKey) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 20) {
                    header
                        .appear()
                    watchButton
                        .appear(delay: 0.06)
                    if !overview.isEmpty {
                        Text(overview)
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .appear(delay: 0.12)
                    }
                    if show != nil { episodes.appear(delay: 0.16) }
                    if !cast.isEmpty { castRow.appear(delay: 0.2) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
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
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await loadDetails() }
        .onAppear { model.warmUpEngine() }
        .task(id: selectedSeason) {
            await loadSeason()
            await autoplayIfNeeded()
        }
        .task { await autoplayMovieIfNeeded() }
        .sheet(item: $sheet) { content in
            WatchSheet(title: item.title, options: content.options, initial: remembered) { voice, tier in
                model.memory.record(.init(voiceKey: voice.identity.key, tier: tier.tier), for: titleKey)
                sheet = nil
                destination = .preparation(WatchSession(
                    item: item, candidate: tier.best, target: content.target, voice: voice.identity.label,
                    alternates: tier.alternatives
                ))
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Palette.ground)
        }
        .navigationDestination(item: $destination) { route in
            RouteView(route: route)
        }
    }

    // MARK: - Шапка

    /// Кадр во всю ширину. При оттягивании вниз растёт от нижнего края,
    /// при прокрутке вверх уезжает медленнее содержимого.
    private var hero: some View {
        CatalogImage(url: model.images.url(item.backdropPath ?? item.posterPath, .backdropLarge))
            .frame(height: 340)
            .frame(maxWidth: .infinity)
            .clipped()
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
                return content
                    .scaleEffect(y > 0 ? 1 + y / 340 : 1, anchor: .bottom)
                    .offset(y: y < 0 ? -y * 0.4 : 0)
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Palette.ground.opacity(0.25), location: 0),
                        .init(color: .clear, location: 0.35),
                        .init(color: Palette.ground, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.system(size: 34, weight: .heavy))
                .fixedSize(horizontal: false, vertical: true)
            if item.originalTitle != item.title {
                Text(item.originalTitle)
                    .font(.subheadline)
                    .foregroundStyle(Palette.tertiary)
            }
            Text(facts)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .contentTransition(.opacity)
                .animation(Motion.spring, value: facts)
        }
        .padding(.top, -70)
    }

    private var facts: String {
        var parts: [String] = []
        if item.voteAverage > 0 { parts.append("★ " + String(format: "%.1f", item.voteAverage)) }
        if let year = item.year { parts.append(String(year)) }
        if let runtime = movie?.runtime { parts.append(Self.duration(runtime)) }
        if let show { parts.append("\(show.regularSeasons.count) сез.") }
        let genres = (movie?.genres ?? show?.genres ?? []).prefix(2).map(\.name)
        parts.append(contentsOf: genres)
        return parts.joined(separator: " · ")
    }

    private var overview: String { movie?.summary.overview ?? show?.summary.overview ?? item.overview }
    private var cast: [CastMember] { movie?.cast ?? show?.cast ?? [] }

    // MARK: - Смотреть

    private var watchButton: some View {
        VStack(alignment: .leading, spacing: 8) {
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

            if let remembered, let label = rememberedLabel(remembered) {
                HStack(spacing: 6) {
                    Text(label)
                        .foregroundStyle(Palette.secondary)
                    Button("Изменить") {
                        Task { await startWatching(target: defaultTarget, forceSheet: true) }
                    }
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

    private func startWatching(target: EpisodeTarget?, forceSheet: Bool) async {
        watch = .searching
        do {
            let query = try await indexerQuery(season: target?.season)
            let candidates = try await model.indexer.search(query)
            let options = WatchOptionsBuilder().build(
                from: candidates,
                preferences: model.preferences,
                remembered: remembered?.voiceKey,
                learned: model.memory.learned,
                season: target?.season
            )
            guard !options.isEmpty else {
                watch = .failed("Раздач не нашлось. Возможно, фильм ещё не вышел в хорошем качестве.")
                return
            }
            watch = .idle

            // Выбор уже сделан раньше и такой перевод есть — запускаем сразу.
            if !forceSheet, let remembered,
               let voice = options.voice(remembered.voiceKey),
               let tier = voice.tier(remembered.tier) ?? voice.tier(voice.recommendedTier) {
                destination = .preparation(WatchSession(
                    item: item, candidate: tier.best, target: target, voice: voice.identity.label,
                    alternates: tier.alternatives
                ))
            } else {
                sheet = SheetContent(options: options, target: target)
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
        if let movie {
            return IndexerQuery(
                imdbID: movie.imdbID, tmdbID: movie.summary.id,
                title: movie.summary.title, originalTitle: movie.summary.originalTitle,
                year: movie.summary.year, mediaType: .movie, runtimeMinutes: movie.runtime
            )
        }
        guard let show else { throw IndexerError.decoding("карточка ещё не загружена") }
        let details = number == season?.seasonNumber ? season : nil
        return IndexerQuery(
            imdbID: show.imdbID, tmdbID: show.summary.id,
            title: show.summary.title, originalTitle: show.summary.originalTitle,
            year: show.summary.year, season: number, mediaType: .series,
            runtimeMinutes: details?.typicalRuntime,
            episodesInSeason: details?.episodes.count
        )
    }

    // MARK: - Серии

    @ViewBuilder
    private var episodes: some View {
        if let show {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(show.regularSeasons) { item in
                            let isSelected = item.seasonNumber == selectedSeason
                            Button {
                                withAnimation(Motion.spring) { selectedSeason = item.seasonNumber }
                            } label: {
                                Text("Сезон \(item.seasonNumber)")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(isSelected ? Palette.onAccent : .primary)
                                    .background {
                                        if isSelected {
                                            Capsule().fill(Palette.accent)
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
                ForEach(season?.episodes ?? []) { episode in
                    let progress = model.history.progress(
                        titleKey: titleKey, season: episode.seasonNumber, episode: episode.episodeNumber
                    )
                    Button {
                        if let progress, progress.resumePosition != nil {
                            destination = .preparation(session(resuming: progress))
                        } else {
                            Task {
                                await startWatching(
                                    target: EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber),
                                    forceSheet: false
                                )
                            }
                        }
                    } label: {
                        EpisodeRow(episode: episode, images: model.images, progress: progress)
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

    private var castRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "В ролях")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(cast.prefix(12)) { person in
                        VStack(spacing: 6) {
                            CatalogImage(url: model.images.url(person.profilePath, .profile))
                                .frame(width: 64, height: 64)
                                .clipShape(.circle)
                            Text(person.name)
                                .font(.caption2)
                                .foregroundStyle(Palette.secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .frame(width: 72)
                    }
                }
            }
        }
    }

    // MARK: - Загрузка

    private func loadDetails() async {
        do {
            switch item.kind {
            case .movie:
                movie = try await model.catalog.movie(id: item.id)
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

    private static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes) мин"
    }
}

private struct EpisodeRow: View {
    let episode: Episode
    let images: TMDBImages
    var progress: WatchProgress?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CatalogImage(url: images.url(episode.stillPath, .still))
                .frame(width: 136, height: 77)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Image(systemName: progress?.isFinished == true ? "checkmark" : "play.fill")
                        .font(.caption)
                        .padding(6)
                        .background(.ultraThinMaterial, in: .circle)
                        .padding(6)
                }
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.fraction > 0.01 {
                        ProgressBar(fraction: progress.fraction)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)
                    }
                }
                .opacity(progress?.isFinished == true ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(episode.episodeNumber). \(episode.name)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if let runtime = episode.runtime, runtime > 0 {
                    Text("\(runtime) мин")
                        .font(.caption)
                        .foregroundStyle(Palette.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}
