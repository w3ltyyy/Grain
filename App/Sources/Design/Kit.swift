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

// MARK: - Подписи

enum MediaLabel {
    /// «2024 · Фантастика» или «Сериал · 2021 · Драма».
    static func meta(_ item: MediaSummary, genres: Int = 1) -> String {
        var parts: [String] = []
        if item.kind == .tv { parts.append(String(localized: "Сериал")) }
        if let year = item.year { parts.append(String(year)) }
        let names = item.genreIDs.compactMap(GenreNames.label).prefix(genres)
        parts.append(contentsOf: names)
        return parts.joined(separator: " · ")
    }
}

extension String {
    /// «фантастика» → «Фантастика».
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
