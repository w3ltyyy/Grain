import SwiftUI
import GrainCore
import GrainMetadata

/// Поиск по каталогу: фильмы, сериалы и люди.
struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results = SearchResults()
    @State private var isSearching = false
    @State private var error: String?
    @State private var path: [Route] = []
    @Namespace private var zoom

    private let columns = PosterGrid.columns

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if query.isEmpty {
                    ContentUnavailableView(
                        "Что посмотрим?",
                        systemImage: "film.stack",
                        description: Text("Фильм, сериал, актёр или режиссёр")
                    )
                } else if let error {
                    ContentUnavailableView("Поиск не удался", systemImage: "wifi.exclamationmark",
                                           description: Text(error))
                } else if results.isEmpty && !isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            if !results.people.isEmpty { people }
                            if !results.media.isEmpty { titles }
                        }
                        .padding(.vertical, 12)
                        .animation(Motion.spring, value: results)
                    }
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ground)
            .navigationTitle("Поиск")
            .searchable(text: $query, prompt: "Фильм, сериал или актёр")
            .task(id: query) { await search() }
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route, zoom: zoom)
            }
        }
    }

    private var people: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Люди")
                .font(.title3.weight(.bold))
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(results.people) { person in
                        NavigationLink(value: Route.person(person.id)) {
                            VStack(spacing: 6) {
                                CatalogImage(url: model.images.url(person.profilePath, .profile))
                                    .frame(width: 76, height: 76)
                                    .clipShape(.circle)
                                Text(person.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                if let known = person.knownFor.first {
                                    Text(known)
                                        .font(.caption2)
                                        .foregroundStyle(Palette.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 88)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !results.people.isEmpty {
                Text("Фильмы и сериалы")
                    .font(.title3.weight(.bold))
                    .padding(.horizontal, 16)
            }
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(results.media) { item in
                    let source = "search-\(item.kind.rawValue)-\(item.id)"
                    NavigationLink(value: Route.title(item, zoom: source)) {
                        PosterCard(item: item, images: model.images, width: 104)
                            .matchedTransitionSource(id: source, in: zoom)
                    }
                    .buttonStyle(.pressable)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// Ищет с небольшой задержкой, чтобы не дёргать каталог на каждую букву.
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = SearchResults(); error = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        isSearching = true
        defer { isSearching = false }
        do {
            results = try await model.catalog.searchAll(text)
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
