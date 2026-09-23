import SwiftUI
import GrainCore
import GrainMetadata

/// Поиск по каталогу.
struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [MediaSummary] = []
    @State private var isSearching = false
    @State private var error: String?
    @State private var path: [Route] = []
    @Namespace private var zoom

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if query.isEmpty {
                    ContentUnavailableView(
                        "Что посмотрим?",
                        systemImage: "film.stack",
                        description: Text("Фильм или сериал по названию")
                    )
                } else if let error {
                    ContentUnavailableView("Поиск не удался", systemImage: "wifi.exclamationmark",
                                           description: Text(error))
                } else if results.isEmpty && !isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(results) { item in
                                let source = "search-\(item.kind.rawValue)-\(item.id)"
                                NavigationLink(value: Route.title(item, zoom: source)) {
                                    PosterCard(item: item, images: model.images, width: 104)
                                        .matchedTransitionSource(id: source, in: zoom)
                                }
                                .buttonStyle(.pressable)
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            }
                        }
                        .padding(16)
                        .animation(Motion.spring, value: results.map(\.id))
                    }
                }
            }
            .background(Palette.ground)
            .navigationTitle("Поиск")
            .searchable(text: $query, prompt: "Фильм или сериал")
            .task(id: query) { await search() }
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route, zoom: zoom)
            }
        }
    }

    /// Ищет с небольшой задержкой, чтобы не дёргать каталог на каждую букву.
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; error = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        isSearching = true
        defer { isSearching = false }
        do {
            results = try await model.catalog.search(text)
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
