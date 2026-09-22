import SwiftUI
import GrainMetadata
import GrainLibrary

/// Главная: ленты каталога.
struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [Row] = []
    @State private var error: String?
    @State private var path: [Route] = []

    struct Row: Identifiable {
        let id: String
        let title: String
        let items: [MediaSummary]
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let error, rows.isEmpty {
                    ContentUnavailableView {
                        Label("Каталог недоступен", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Повторить") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if rows.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 28) {
                            continueShelf
                            ForEach(rows) { row in
                                shelf(row)
                            }
                        }
                        .padding(.vertical, 12)
                    }
                    .refreshable { await load() }
                }
            }
            .background(Palette.ground)
            .navigationTitle("Grain")
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
            }
        }
        .task { if rows.isEmpty { await load() } }
    }

    /// «Продолжить просмотр» — первой строкой, над всеми лентами.
    @ViewBuilder
    private var continueShelf: some View {
        let items = model.history.continueWatching()
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Продолжить просмотр")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { item in
                            NavigationLink(value: route(for: item)) {
                                ContinueCard(item: item, images: model.images)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Убрать из списка", systemImage: "eye.slash") {
                                    model.forget(titleKey: item.progress.titleKey)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    /// Недосмотренное продолжается на той же раздаче. Следующая серия
    /// открывается через карточку: её ещё надо найти, возможно в другой
    /// раздаче, но с тем же переводом.
    private func route(for item: ContinueItem) -> Route {
        switch item {
        case .resume(let progress):
            return .preparation(WatchSession(
                item: progress.item,
                candidate: progress.candidate,
                target: progress.season.flatMap { s in progress.episode.map { EpisodeTarget(season: s, episode: $0) } },
                voice: progress.voice
            ))
        case .next(let progress, let season, let episode):
            let target = EpisodeTarget(season: season, episode: episode)
            if let catalog = progress.item {
                return .title(catalog, autoplay: target)
            }
            // Магнит без карточки: следующая серия ищется в той же раздаче.
            return .preparation(WatchSession(
                item: nil, candidate: progress.candidate, target: target, voice: progress.voice
            ))
        }
    }

    private func shelf(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.title)
                .font(.title3.weight(.bold))
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(row.items) { item in
                        NavigationLink(value: Route.title(item)) {
                            PosterCard(item: item, images: model.images)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func load() async {
        let catalog = model.catalog
        async let trending = catalog.trending()
        async let movies = catalog.popularMovies()
        async let shows = catalog.popularShows()
        async let top = catalog.topRatedMovies()

        do {
            rows = [
                Row(id: "trending", title: "В тренде на этой неделе", items: try await trending),
                Row(id: "movies", title: "Популярные фильмы", items: try await movies),
                Row(id: "shows", title: "Популярные сериалы", items: try await shows),
                Row(id: "top", title: "Лучшие фильмы", items: try await top),
            ].filter { !$0.items.isEmpty }
            error = nil
        } catch let failure as TMDBClient.TMDBError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Общий разбор маршрутов для всех стеков навигации.
struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .title(let item, let autoplay):
            TitleScreen(item: item, autoplay: autoplay)
        case .preparation(let session):
            PreparationScreen(session: session)
        }
    }
}
