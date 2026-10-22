#if DEBUG
import SwiftUI
import GrainMetadata

/// Каталог компонентов GrainUI на живых постерах — только в отладке.
struct CatalogScreen: View {
    @Environment(AppModel.self) private var model
    @State private var items: [MediaSummary] = []
    @State private var focus: String?

    /// Отладочная команда `scroll:раздел` прокручивает каталог.
    static let scrollNote = Notification.Name("CatalogScreen.scroll")

    static func samples(_ items: [MediaSummary], images: TMDBImages) -> [GrainUICatalog.Sample] {
        items.map {
            .init(title: $0.title, subtitle: MediaLabel.meta($0), poster: images.url($0.posterPath, .poster),
                  backdrop: images.url($0.backdropPath, .backdrop), rating: $0.voteAverage)
        }
    }

    var body: some View {
        GrainUICatalog(samples: Self.samples(items, images: model.images), focus: focus)
        .onReceive(NotificationCenter.default.publisher(for: Self.scrollNote)) { note in
            focus = note.object as? String
        }
        .task {
            guard items.isEmpty else { return }
            items = (try? await model.catalog.trending()) ?? []
        }
    }
}
#endif
