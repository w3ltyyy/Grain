import SwiftUI
import GrainMetadata
import GrainLibrary

/// Общий набор интерфейса: размеры, шрифты и мелкие компоненты.
///
/// Направление — гибрид Apple TV и Linear: кадры большие и живые, всё
/// вокруг них строгое и тонкое. Тонкие границы вместо теней и плашек,
/// аккуратный мелкий текст, серые вместо цвета. На Mac всё крупнее и с
/// откликом на наведение, на iPhone — компактнее и с откликом на касание.
enum Metrics {
    static let gutter = GSpace.gutter
    static let posterWidth = GSize.poster
    static let wideWidth = GSize.wide
    static let sectionSpacing = GSpace.section
    static let cardRadius = GRadius.card
}

extension Font {
    #if os(iOS)
    /// Название секции: «Продолжить просмотр», «Фантастика».
    static let section = Font.system(size: 20, weight: .semibold)
    static let display = Font.system(size: 38, weight: .bold)
    static let cardTitle = Font.system(size: 13, weight: .semibold)
    static let cardMeta = Font.system(size: 11.5)
    #else
    static let section = Font.system(size: 22, weight: .semibold)
    static let display = Font.system(size: 56, weight: .bold)
    static let cardTitle = Font.system(size: 14, weight: .semibold)
    static let cardMeta = Font.system(size: 12.5)
    #endif
    /// Мелкая подпись прописными: «ФИЛЬМ», «СЕГОДНЯ».
    static let eyebrow = Font.system(size: 11, weight: .semibold)
}

// MARK: - Заголовок секции

/// Заголовок секции с полями экрана.
struct ShelfHeader: View {
    let title: String
    var subtitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        GSectionHeader(title, subtitle: subtitle, action: action)
            .padding(.horizontal, GSpace.gutter)
    }
}

/// Лента карточек с заголовком.
struct Shelf<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var action: (() -> Void)? = nil
    var spacing: CGFloat = GSpace.l
    @ViewBuilder let content: () -> Content

    var body: some View {
        GShelf(title, subtitle: subtitle, spacing: spacing, action: action, content: content)
    }
}

// MARK: - Переключатель

/// Сегменты в духе Linear: тонкая рамка, выбранный — светлее, без цвета.
struct SegmentedPills<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        GSegmented(options, selection: $selection, title: title)
    }
}

// MARK: - Кнопки

/// Круглая кнопка-значок на стекле — поверх кадра.
struct GlassIconButton: View {
    let symbol: String
    var size: CGFloat = 44
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(active ? 0.5 : 0.18)) }
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.pressable(scale: 0.92))
    }
}

/// Светлая кнопка главного действия — на кадре или в карточке.
struct PrimaryPill: View {
    let title: String
    var symbol: String? = "play.fill"

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .bold)) }
            Text(title).font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(Color(light: 0x0B0B0C, dark: 0x0B0B0C))
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Color(light: 0xF5F5F7, dark: 0xF5F5F7), in: .capsule)
    }
}

// MARK: - Подписи

enum MediaLabel {
    /// «2024 · Фантастика» или «Сериал · 2021 · Драма».
    static func meta(_ item: MediaSummary, genres: Int = 1) -> String {
        var parts: [String] = []
        if item.kind == .tv { parts.append("Сериал") }
        if let year = item.year { parts.append(String(year)) }
        let names = item.genreIDs.compactMap(GenreNames.name).prefix(genres).map(\.capitalizedFirst)
        parts.append(contentsOf: names)
        return parts.joined(separator: " · ")
    }
}

extension String {
    /// «фантастика» → «Фантастика».
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
