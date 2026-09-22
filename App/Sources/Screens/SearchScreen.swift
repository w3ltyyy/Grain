import SwiftUI
import GrainCore

/// Поиск по названию.
///
/// Временная точка входа: пока нет каталога на TMDB, искать приходится
/// прямо по индексатору. Когда появится каталог, поиск будет находить
/// фильмы, а не раздачи, и вести на карточку.
struct SearchScreen: View {
    @State private var query = ""
    @State private var path: [Route] = []
    @AppStorage("recentQueries") private var recentStorage = ""

    private var recent: [String] {
        recentStorage.split(separator: "\n").map(String.init)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if recent.isEmpty {
                    ContentUnavailableView(
                        "Что посмотрим?",
                        systemImage: "film.stack",
                        description: Text("Введите название фильма или сериала")
                    )
                } else {
                    List {
                        Section("Недавние") {
                            ForEach(recent, id: \.self) { item in
                                Button(item) { open(item) }
                                    .foregroundStyle(.primary)
                            }
                            .onDelete(perform: removeRecent)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Palette.ground)
            .navigationTitle("Поиск")
            .searchable(text: $query, prompt: "Фильм или сериал")
            .onSubmit(of: .search) { open(query) }
            .onOpenURL { url in
                if let candidate = TorrentCandidate.fromMagnet(url) {
                    path = [.preparation(candidate)]
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .sources(let query):
                    SourcePickerScreen(query: query)
                case .preparation(let candidate):
                    PreparationScreen(candidate: candidate)
                }
            }
        }
    }

    private func open(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        remember(trimmed)
        path.append(.sources(query: trimmed))
    }

    private func remember(_ item: String) {
        var items = recent.filter { $0.caseInsensitiveCompare(item) != .orderedSame }
        items.insert(item, at: 0)
        recentStorage = items.prefix(12).joined(separator: "\n")
    }

    private func removeRecent(at offsets: IndexSet) {
        var items = recent
        items.remove(atOffsets: offsets)
        recentStorage = items.joined(separator: "\n")
    }
}
