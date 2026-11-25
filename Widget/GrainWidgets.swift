import WidgetKit
import SwiftUI

/// Виджеты Grain: продолжить просмотр, рекомендации, «Буду смотреть» и
/// зрители. На iPhone и Mac — одни и те же.
@main
struct GrainWidgets: WidgetBundle {
    var body: some Widget {
        ContinueWidget()
        RecommendedWidget()
        WatchlistWidget()
        ViewersWidget()
    }
}

// MARK: - Данные

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: WidgetSnapshot(entries: [
            .init(key: "demo", title: "Grain", subtitle: "", fraction: 0.4, imageFile: nil),
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    /// Обновляет приложение, когда состав меняется; раз в несколько часов —
    /// на всякий случай.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: Date(), snapshot: WidgetSnapshot.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(4 * 3600))))
    }
}

// MARK: - Продолжить

struct ContinueWidget: Widget {
    private var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.Kind.resume, provider: SnapshotProvider()) { entry in
            ContinueView(entries: entry.snapshot.entries)
        }
        .configurationDisplayName("Продолжить просмотр")
        .description("Недосмотренные фильмы и сериалы.")
        .supportedFamilies(families)
        .contentMarginsDisabled()
    }
}

private struct ContinueView: View {
    let entries: [WidgetSnapshot.Entry]
    @Environment(\.widgetFamily) private var family

    /// Большой виджет с одним фильмом — тем же крупным кадром, а не строкой
    /// на пустом поле.
    private var showsList: Bool { family == .systemLarge && entries.count > 1 }

    var body: some View {
        content
            .containerBackground(for: .widget) {
                if let first = entries.first, !showsList {
                    Artwork(file: first.imageFile)
                } else {
                    WidgetStyle.ground
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        #if os(iOS)
        case .accessoryRectangular: accessory
        #endif
        case .systemLarge where showsList: list
        default:
            if let first = entries.first { hero(first) } else { EmptyWidget(text: "Нет начатых фильмов", symbol: "play.fill") }
        }
    }

    private func hero(_ item: WidgetSnapshot.Entry) -> some View {
        let compact = family == .systemSmall
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: UnitPoint(x: 0.5, y: 0.2), endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: compact ? 16 : 20, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(compact ? 2 : 1)
                        .minimumScaleFactor(0.85)
                    Text(item.subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if item.fraction > 0 { Bar(fraction: item.fraction).padding(.top, 5) }
                }
                if !compact {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color(white: 0.07))
                        .frame(width: 44, height: 44)
                        .background(.white, in: .circle)
                }
            }
            .padding(compact ? 14 : 18)
        }
        .widgetURL(item.url)
    }

    private var list: some View {
        VStack(spacing: 10) {
            ForEach(entries.prefix(4)) { item in
                Link(destination: item.url) {
                    HStack(spacing: 12) {
                        Artwork(file: item.imageFile)
                            .frame(width: 104, height: 62)
                            .clipShape(.rect(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(item.subtitle)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                            if item.fraction > 0 { Bar(fraction: item.fraction).padding(.top, 5) }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }

    #if os(iOS)
    /// Экран блокировки: название, подпись и полоса.
    private var accessory: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let item = entries.first {
                Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(item.subtitle).font(.system(size: 13)).lineLimit(1).opacity(0.8)
                if item.fraction > 0 {
                    ProgressView(value: item.fraction).progressViewStyle(.linear)
                }
            } else {
                Text(verbatim: "Grain").font(.system(size: 15, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(entries.first?.url)
    }
    #endif
}

// MARK: - Постеры

struct RecommendedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.Kind.recommended, provider: SnapshotProvider()) { entry in
            PosterView(posters: entry.snapshot.recommended ?? [], emptyText: "Рекомендации появятся после просмотра", emptySymbol: "sparkles")
        }
        .configurationDisplayName("Рекомендации")
        .description("Фильмы и сериалы для вас.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct WatchlistWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.Kind.watchlist, provider: SnapshotProvider()) { entry in
            PosterView(posters: entry.snapshot.watchlist ?? [], emptyText: "Список пуст", emptySymbol: "plus")
        }
        .configurationDisplayName("Буду смотреть")
        .description("Отложенные фильмы и сериалы.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct PosterView: View {
    let posters: [WidgetSnapshot.Poster]
    let emptyText: LocalizedStringKey
    let emptySymbol: String
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .containerBackground(for: .widget) {
                if family == .systemSmall, let first = posters.first {
                    Artwork(file: first.imageFile)
                } else {
                    WidgetStyle.ground
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if posters.isEmpty {
            EmptyWidget(text: emptyText, symbol: emptySymbol)
        } else if family == .systemSmall {
            Color.clear.widgetURL(posters[0].url)
        } else {
            let rows = family == .systemLarge ? 2 : 1
            VStack(spacing: 10) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { column in
                            cell(row * 4 + column)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func cell(_ index: Int) -> some View {
        if posters.indices.contains(index) {
            Link(destination: posters[index].url) {
                Color.clear
                    .overlay { Artwork(file: posters[index].imageFile) }
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel(posters[index].title)
            }
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06))
        }
    }
}

// MARK: - Зрители

struct ViewersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.Kind.viewers, provider: SnapshotProvider()) { entry in
            ViewersView(viewers: entry.snapshot.viewers ?? [], active: entry.snapshot.activeViewer)
        }
        .configurationDisplayName("Зрители")
        .description("Открыть Grain нужным зрителем.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ViewersView: View {
    let viewers: [WidgetSnapshot.Viewer]
    let active: String?
    @Environment(\.widgetFamily) private var family

    private var current: WidgetSnapshot.Viewer? { viewers.first { $0.id == active } ?? viewers.first }

    var body: some View {
        Group {
            if viewers.isEmpty {
                EmptyWidget(text: "Откройте Grain", symbol: "person.fill")
            } else if family == .systemSmall {
                if let current {
                    viewer(current, size: 84, name: 17).widgetURL(current.url)
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(viewers.prefix(4)) { item in
                        Link(destination: item.url) { viewer(item, size: 62, name: 13) }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) { WidgetStyle.ground }
    }

    private func viewer(_ item: WidgetSnapshot.Viewer, size: CGFloat, name: CGFloat) -> some View {
        VStack(spacing: 8) {
            ProfileLookView(look: item.look, size: size)
            Text(item.name)
                .font(.system(size: name, weight: .semibold))
                .foregroundStyle(item.id == active ? .white : .white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - Части

private enum WidgetStyle {
    static let ground = Color(red: 0.07, green: 0.07, blue: 0.08)
}

private struct Bar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(.white).frame(width: max(4, proxy.size.width * fraction))
            }
        }
        .frame(height: 4)
    }
}

private struct EmptyWidget: View {
    let text: LocalizedStringKey
    let symbol: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.14), in: .circle)
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Кадр или постер из папки снимка.
private struct Artwork: View {
    let file: String?

    var body: some View {
        if let image {
            image.resizable().aspectRatio(contentMode: .fill)
        } else {
            Color(white: 0.16)
        }
    }

    private var image: Image? {
        guard let file, let url = WidgetSnapshot.folder?.appendingPathComponent(file) else { return nil }
        #if os(iOS)
        return UIImage(contentsOfFile: url.path).map(Image.init(uiImage:))
        #else
        return NSImage(contentsOf: url).map(Image.init(nsImage:))
        #endif
    }
}
