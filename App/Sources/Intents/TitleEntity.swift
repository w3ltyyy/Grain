import AppIntents
import CoreSpotlight
import GrainMetadata

/// Фильм или сериал для Siri, «Команд» и Spotlight.
struct TitleEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Фильм или сериал")
    static let defaultQuery = TitleQuery()

    /// `movie:27205` — тот же ключ, что в истории.
    let id: String
    let title: String
    let detail: String
    let poster: URL?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)", image: poster.map { .init(url: $0) })
    }

    @MainActor
    init(_ item: MediaSummary, model: AppModel) {
        id = "\(item.kind.rawValue):\(item.id)"
        title = item.title
        let kind = item.kind == .movie ? String(localized: "Фильм") : String(localized: "Сериал")
        detail = [kind, item.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        poster = model.images.url(item.posterPath, .posterSmall)
    }
}

/// Находит тайтлы: названные — в каталоге, предложенные — в библиотеке.
struct TitleQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [TitleEntity.ID]) async throws -> [TitleEntity] {
        guard let model = AppModel.current else { return [] }
        var found: [TitleEntity] = []
        for id in identifiers {
            if let item = await model.summary(forKey: id) { found.append(TitleEntity(item, model: model)) }
        }
        return found
    }

    @MainActor
    func entities(matching string: String) async throws -> [TitleEntity] {
        guard let model = AppModel.current else { return [] }
        let known = model.libraryItems.filter { $0.title.localizedCaseInsensitiveContains(string) }
        let others = (try? await model.catalog.search(string)) ?? []
        var seen: Set<String> = []
        return (known + others.prefix(15)).map { TitleEntity($0, model: model) }.filter { seen.insert($0.id).inserted }
    }

    @MainActor
    func suggestedEntities() async throws -> [TitleEntity] {
        guard let model = AppModel.current else { return [] }
        return model.libraryItems.prefix(20).map { TitleEntity($0, model: model) }
    }
}
