import WidgetKit
import SwiftUI

/// Виджет «Продолжить просмотр»: недосмотренное с кадром и полоской
/// прогресса. Нажатие открывает Grain сразу на продолжении.
@main
struct GrainWidgets: WidgetBundle {
    var body: some Widget {
        ContinueWidget()
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: Provider()) { entry in
            ContinueWidgetView(entry: entry)
        }
        .configurationDisplayName("Продолжить просмотр")
        .description("Недосмотренные фильмы и сериалы — продолжите одним нажатием.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct ContinueEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueEntry {
        ContinueEntry(date: Date(), snapshot: WidgetSnapshot(entries: [
            .init(key: "demo", title: "Фильм", subtitle: "Осталось 40 мин", fraction: 0.4, imageFile: nil),
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (ContinueEntry) -> Void) {
        completion(ContinueEntry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    /// Обновляет приложение, когда список меняется; раз в несколько часов —
    /// на всякий случай.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueEntry>) -> Void) {
        let entry = ContinueEntry(date: Date(), snapshot: WidgetSnapshot.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(4 * 3600))))
    }
}


struct ContinueWidgetView: View {
    let entry: ContinueEntry
    @Environment(\.widgetFamily) private var family

    private var entries: [WidgetSnapshot.Entry] { entry.snapshot.entries }

    /// Цвет приложения; до первого снимка — фиолетовый.
    private var accent: Color { Self.color(entry.snapshot.accent ?? 0x8A5CF6) }
    private var accentSoft: Color { accent.opacity(0.85) }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                empty
            } else {
                switch family {
                case .systemSmall: hero(entries[0], compact: true)
                case .systemMedium: hero(entries[0], compact: false)
                default: large
                }
            }
        }
        .containerBackground(for: .widget) {
            if let first = entries.first, family != .systemLarge, let image = Self.image(first.imageFile) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.12, green: 0.07, blue: 0.24), .black],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }
        }
    }

    /// Один тайтл на весь виджет: кадр, затемнение, название, прогресс.
    private func hero(_ item: WidgetSnapshot.Entry, compact: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 5) {
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: compact ? 10 : 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: compact ? 24 : 28, height: compact ? 24 : 28)
                        .background(accent, in: .circle)
                    if !compact {
                        Text("ПРОДОЛЖИТЬ")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(1)
                            .foregroundStyle(accentSoft)
                    }
                }
                Text(item.title)
                    .font(.system(size: compact ? 14 : 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(compact ? 2 : 1)
                Text(item.subtitle)
                    .font(.system(size: compact ? 10 : 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                progress(item.fraction)
            }
            .padding(compact ? 12 : 16)
        }
        .widgetURL(item.url)
    }

    /// Большой: до трёх тайтлов строками.
    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Продолжить просмотр")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(.white)
                Spacer()
                Text("Grain")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .foregroundStyle(accentSoft)
            }
            ForEach(entries.prefix(3)) { item in
                Link(destination: item.url) {
                    HStack(spacing: 12) {
                        Group {
                            if let image = Self.image(item.imageFile) {
                                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                accent.opacity(0.3)
                            }
                        }
                        .frame(width: 96, height: 54)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(item.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                            progress(item.fraction)
                        }
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(accent)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "play.rectangle.on.rectangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(accent)
            Text("Начните смотреть — фильм появится здесь")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
        }
        .padding()
    }

    @ViewBuilder
    private func progress(_ fraction: Double) -> some View {
        if fraction > 0 {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(accent).frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 3)
        }
    }

    private static func image(_ file: String?) -> UIImage? {
        guard let file, let url = WidgetSnapshot.folder?.appendingPathComponent(file) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}
