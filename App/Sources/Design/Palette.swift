@_exported import GrainUI
import SwiftUI

/// Акцентный цвет — из дизайн-системы, имя оставлено для экранов.
typealias AccentTheme = GAccent

extension GAccent {
    /// Тёмный текст на кнопке — для светлых акцентов в тёмной теме.
    var darkTextOnDark: Bool { darkText }
}

/// Палитра приложения — короткие имена поверх цветов GrainUI.
///
/// Почти монохром: чёрный зал, графитовые поверхности, серые Apple. Цвет
/// на экране даёт кадр фильма, а не интерфейс. Сами значения живут в
/// `GColor`, чтобы iPhone, Mac и каталог компонентов брали одни и те же.
enum Palette {
    static var ground: Color { GColor.ground }
    static var surface: Color { GColor.surface }
    static var raised: Color { GColor.raised }
    static var elevated: Color { GColor.elevated }
    static let line = Color(light: 0xE2E2E6, dark: 0x26262A)
    static var secondary: Color { GColor.textSecondary }
    static var tertiary: Color { GColor.textTertiary }
    static var primaryText: Color { GColor.textPrimary }
    static var primaryFill: Color { GColor.primaryFill }
    static var onPrimary: Color { GColor.onPrimary }
    static var hairline: Color { GColor.hairline }
    static var hairlineStrong: Color { GColor.hairlineStrong }
    static var seed: Color { GColor.positive }
    static var warn: Color { GColor.warning }
    static var accent: Color { GColor.accent }
    static var accentSoft: Color { GColor.accentSoft }
    static var onAccent: Color { GColor.onAccent }
    static var accentGradient: LinearGradient { GColor.accentGradient }

    static func rating(_ value: Double) -> Color { GColor.rating(value) }
}

/// Заголовок раздела: мелкие прописные с разрядкой.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .gEyebrowStyle()
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Оформление. Тёмное по умолчанию: в тёмном зале кино смотрят именно
/// так, но светлая тема равноправна и включается в настройках.
enum Appearance: String {
    case system, dark, light

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}
