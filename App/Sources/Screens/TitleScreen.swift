import SwiftUI
import GrainCore
import GrainRelease
import GrainIndexers
import GrainMetadata

/// Карточка фильма или сериала.
///
/// «Смотреть» запускает сразу, если для тайтла уже выбран перевод, — тогда
/// рядом с кнопкой видно, какой, и его можно сменить. В первый раз
/// выезжает лист «Как смотреть».
struct TitleScreen: View {
    let item: MediaSummary

    @Environment(AppModel.self) private var model
    @State private var movie: MovieDetails?
    @State private var show: ShowDetails?
    @State private var season: SeasonDetails?
    @State private var selectedSeason = 1
    @State private var loadError: String?

    @State private var watch = WatchState.idle
    @State private var sheet: SheetContent?
    @State private var destination: Route?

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
                VStack(alignment: .leading, spacing: 18) {
                    header
                    watchButton
                    if !overview.isEmpty {
                        Text(overview)
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if show != nil { episodes }
                    if !cast.isEmpty { castRow }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
        }
        .background(Palette.ground)
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await loadDetails() }
        .task(id: selectedSeason) { await loadSeason() }
        .sheet(item: $sheet) { content in
            WatchSheet(title: item.title, options: content.options, initial: remembered) { voice, tier in
                model.memory.record(.init(voiceKey: voice.identity.key, tier: tier.tier), for: titleKey)
                sheet = nil
                destination = .preparation(tier.best, content.target, voice: voice.identity.label)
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

    private var hero: some View {
        CatalogImage(url: model.images.url(item.backdropPath ?? item.posterPath, .backdropLarge))
            .frame(height: 300)
            .frame(maxWidth: .infinity)
            .clipped()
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
                .font(.largeTitle.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            if item.originalTitle != item.title {
                Text(item.originalTitle)
                    .font(.subheadline)
                    .foregroundStyle(Palette.tertiary)
            }
            Text(facts)
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
        .padding(.top, -60)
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
                Task { await startWatching(target: defaultTarget, forceSheet: false) }
            } label: {
                HStack {
                    if watch == .searching {
                        ProgressView().tint(Palette.onLamp)
                        Text("Ищем раздачи…")
                    } else {
                        Image(systemName: "play.fill")
                        Text(watchTitle)
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Palette.lamp, in: .rect(cornerRadius: 14))
                .foregroundStyle(Palette.onLamp)
            }
            .disabled(watch == .searching || (item.kind == .movie && movie == nil && loadError == nil))

            if let remembered, let label = rememberedLabel(remembered) {
                HStack(spacing: 6) {
                    Text(label)
                        .foregroundStyle(Palette.secondary)
                    Button("Изменить") {
                        Task { await startWatching(target: defaultTarget, forceSheet: true) }
                    }
                    .foregroundStyle(Palette.lamp)
                }
                .font(.footnote)
            }

            if case .failed(let message) = watch {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Palette.warn)
            }
        }
    }

    private var watchTitle: String {
        guard show != nil, let target = defaultTarget else { return "Смотреть" }
        return "Смотреть S\(target.season)E\(target.episode)"
    }

    private var defaultTarget: EpisodeTarget? {
        guard show != nil else { return nil }
        return EpisodeTarget(season: selectedSeason, episode: season?.episodes.first?.episodeNumber ?? 1)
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
                destination = .preparation(tier.best, target, voice: voice.identity.label)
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
                            Button("Сезон \(item.seasonNumber)") { selectedSeason = item.seasonNumber }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    item.seasonNumber == selectedSeason ? Palette.lamp : Palette.surface,
                                    in: .capsule
                                )
                                .foregroundStyle(item.seasonNumber == selectedSeason ? Palette.onLamp : .primary)
                        }
                    }
                }
                ForEach(season?.episodes ?? []) { episode in
                    Button {
                        Task {
                            await startWatching(
                                target: EpisodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber),
                                forceSheet: false
                            )
                        }
                    } label: {
                        EpisodeRow(episode: episode, images: model.images)
                    }
                    .buttonStyle(.plain)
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
        season = try? await model.catalog.season(showID: item.id, number: selectedSeason)
    }

    private static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes) мин"
    }
}

private struct EpisodeRow: View {
    let episode: Episode
    let images: TMDBImages

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CatalogImage(url: images.url(episode.stillPath, .still))
                .frame(width: 128, height: 72)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .bottomLeading) {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .padding(6)
                        .background(.ultraThinMaterial, in: .circle)
                        .padding(6)
                }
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
