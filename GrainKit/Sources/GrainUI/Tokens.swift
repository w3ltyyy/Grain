import SwiftUI

// MARK: - Цвет

/// Цвета Grain.
///
/// Почти монохром: чёрный зал, графитовые поверхности, серые Apple. Цвет на
/// экране даёт кадр фильма, а не интерфейс. Главное действие — светлая
/// кнопка, акцент — только прогресс и выбранное. Зелёный, жёлтый и
/// красный — смысл (живая раздача, высокий рейтинг, ошибка), а не украшение.
/// У светлой темы свои значения, а не инверсия тёмной.
public enum GColor {
    /// Фон экрана.
    public static let ground = Color(light: 0xFFFFFF, dark: 0x000000)
    /// Карточки, поля, панели.
    public static let surface = Color(light: 0xF3F3F5, dark: 0x121214)
    /// Поднятое над поверхностью: выбранный сегмент, кнопка второго плана.
    public static let raised = Color(light: 0xE6E6EA, dark: 0x1F1F22)
    /// Листы и всплывающие панели.
    public static let elevated = Color(light: 0xFFFFFF, dark: 0x161618)

    /// Граница — там, где без неё предмет теряется. Основное разделение —
    /// ступенями `ground` → `surface` → `raised`, а не линиями (DESIGN.md).
    public static let hairline = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.10)
    public static let hairlineStrong = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.18)

    public static let textPrimary = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    /// Второстепенное читается без усилия: бледный мелкий текст выглядел
    /// «тонко» и дёшево.
    public static let textSecondary = Color(light: 0x5F5F64, dark: 0xB0B0B5)
    public static let textTertiary = Color(light: 0x8A8A8F, dark: 0x85858B)

    /// Главная кнопка — светлая на тёмном: видна на любом кадре.
    public static let primaryFill = Color(light: 0x1D1D1F, dark: 0xF5F5F7)
    public static let onPrimary = Color(light: 0xFFFFFF, dark: 0x0B0B0C)

    public static let positive = Color(light: 0x248A3D, dark: 0x30D158)
    public static let warning = Color(light: 0xC77C00, dark: 0xFFB340)
    public static let negative = Color(light: 0xD70015, dark: 0xFF453A)

    /// Текст и знаки поверх кадра — всегда светлые, тема не важна.
    public static let onImage = Color.white
    public static let onImageSecondary = Color.white.opacity(0.72)

    public static var accent: Color {
        let hex = GAccent.current.hex
        return Color(light: hex.light, dark: hex.dark)
    }

    public static var accentSoft: Color {
        let hex = GAccent.current.hex
        return Color(light: hex.lightSoft, dark: hex.darkSoft)
    }

    /// Текст на заливке акцентом.
    public static var onAccent: Color {
        GAccent.current.darkText ? Color(light: 0xFFFFFF, dark: 0x0B0B0C) : .white
    }

    public static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentSoft], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Цвет оценки: хорошее кино видно издалека, слабое — тише.
    public static func rating(_ value: Double) -> Color {
        if value >= 7.5 { return positive }
        if value >= 6 { return textPrimary }
        return textSecondary
    }
}

/// Акцент, который зритель выбирает в настройках. По умолчанию — графит:
/// акцент без цвета, светлый на тёмном.
public enum GAccent: String, CaseIterable, Identifiable, Sendable {
    case mono, violet, blue, emerald, coral, pink, amber

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .mono: String(localized: "Графит")
        case .violet: String(localized: "Фиолетовый")
        case .blue: String(localized: "Синий")
        case .emerald: String(localized: "Изумрудный")
        case .coral: String(localized: "Коралловый")
        case .pink: String(localized: "Розовый")
        case .amber: String(localized: "Янтарный")
        }
    }

    /// Тёмная тема, её мягкий конец, светлая тема и её конец.
    public var hex: (dark: UInt32, darkSoft: UInt32, light: UInt32, lightSoft: UInt32) {
        switch self {
        case .mono: (0xE8E8ED, 0xFFFFFF, 0x1D1D1F, 0x3A3A3C)
        case .violet: (0x8A5CF6, 0xA07DF8, 0x7445EC, 0x8559F0)
        case .blue: (0x3B82F6, 0x60A5FA, 0x2563EB, 0x3B82F6)
        case .emerald: (0x10B981, 0x34D399, 0x047857, 0x059669)
        case .coral: (0xF9735B, 0xFB9A82, 0xDC4B32, 0xEA5E45)
        case .pink: (0xEC4899, 0xF472B6, 0xDB2777, 0xE13F8A)
        case .amber: (0xF5A524, 0xF8BE54, 0xB7791F, 0xC98A1E)
        }
    }

    /// Тёмный текст на заливке — для светлых акцентов.
    public var darkText: Bool { self == .emerald || self == .amber || self == .mono }

    private static let key = "accentTheme"

    nonisolated(unsafe) public static var current: GAccent =
        GAccent(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .mono

    public static func select(_ accent: GAccent) {
        current = accent
        UserDefaults.standard.set(accent.rawValue, forKey: key)
    }
}

// MARK: - Отступы, скругления, размеры

/// Шаг отступов — четыре точки, без случайных 13 и 17.
public enum GSpace {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let xxxl: CGFloat = 48

    #if os(iOS)
    /// Поле от края экрана до содержимого.
    public static let gutter: CGFloat = 16
    /// Между секциями ленты.
    public static let section: CGFloat = 34
    #else
    public static let gutter: CGFloat = 32
    public static let section: CGFloat = 46
    #endif
}

/// Мягкие скругления — см. Design/DESIGN.md: постеры и кадры — `l`,
/// карточки — `card`, мелкое — `m`, кнопки — капсула.
public enum GRadius {
    public static let xs: CGFloat = 5
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 22
    public static let xxl: CGFloat = 30
    public static let card: CGFloat = 16
}

/// Размеры карточек. На Mac крупнее: окно больше и смотрят с расстояния.
public enum GSize {
    #if os(iOS)
    public static let poster: CGFloat = 124
    public static let posterSmall: CGFloat = 100
    public static let wide: CGFloat = 272
    public static let control: CGFloat = 38
    #else
    public static let poster: CGFloat = 164
    public static let posterSmall: CGFloat = 132
    public static let wide: CGFloat = 344
    public static let control: CGFloat = 34
    #endif
}

// MARK: - Шрифт

/// Шрифты — системный SF Pro с аккуратными размерами. Крупное — плотнее
/// по трекингу, мелкое — свободнее.
public extension Font {
    #if os(iOS)
    static let gDisplay = Font.system(size: 38, weight: .bold)
    static let gTitle = Font.system(size: 28, weight: .bold)
    static let gSection = Font.system(size: 20, weight: .semibold)
    static let gHeadline = Font.system(size: 16, weight: .semibold)
    static let gBody = Font.system(size: 15)
    static let gCallout = Font.system(size: 14)
    static let gCaption = Font.system(size: 12)
    static let gMicro = Font.system(size: 12)
    #else
    static let gDisplay = Font.system(size: 56, weight: .bold)
    static let gTitle = Font.system(size: 34, weight: .bold)
    static let gSection = Font.system(size: 22, weight: .semibold)
    static let gHeadline = Font.system(size: 16, weight: .semibold)
    static let gBody = Font.system(size: 14)
    static let gCallout = Font.system(size: 13)
    static let gCaption = Font.system(size: 12)
    static let gMicro = Font.system(size: 11)
    #endif
    /// Название карточки.
    static let gCardTitle = Font.system(size: 13.5, weight: .semibold)
}

public extension View {
    /// Крупный заголовок: плотный трекинг, перенос по смыслу.
    func gDisplayStyle() -> some View {
        font(.gDisplay).tracking(-0.8).lineSpacing(-2)
    }

    /// Строка над заголовком: «Фильм», «Сегодня». Без прописных.
    func gEyebrowStyle(_ color: Color = GColor.textSecondary) -> some View {
        font(.system(size: 14, weight: .semibold))
            .foregroundStyle(color)
    }
}

// MARK: - Движение

/// Одна пружина на всё: когда карточки, кнопки и переходы двигаются
/// по-разному, интерфейс кажется собранным из кусков.
/// Два темпа (DESIGN.md): интерфейс — быстро и упруго, киномоменты — мягче.
public enum GMotion {
    public static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
    public static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.72)
    public static let gentle = Animation.spring(response: 0.6, dampingFraction: 0.9)
    public static let fade = Animation.easeOut(duration: 0.2)
    /// Меню и панели, которые вырастают из кнопки: быстро, с маленьким перелётом.
    public static let grow = Animation.spring(response: 0.34, dampingFraction: 0.74)
    /// Киномоменты: вход в плеер, витрина, шапка карточки.
    public static let cinematic = Animation.spring(response: 0.55, dampingFraction: 0.9)
    /// Нажатие: вниз — мгновенно, чтобы палец сразу чувствовал отклик…
    public static let pressDown = Animation.easeOut(duration: 0.08)
    /// …отпустил — пружина с лёгким перелётом.
    public static let pressUp = Animation.spring(response: 0.32, dampingFraction: 0.58)
}
