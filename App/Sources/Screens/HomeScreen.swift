import SwiftUI
import GrainMetadata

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
        case .title(let item):
            TitleScreen(item: item)
        case .preparation(let candidate, let target, let voice):
            PreparationScreen(candidate: candidate, target: target, voice: voice)
        }
    }
}
