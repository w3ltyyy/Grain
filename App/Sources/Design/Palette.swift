import SwiftUI

/// Акцентный цвет. Выбирается в настройках; у каждого своя пара
/// оттенков для тёмной и светлой темы — на белом тот же цвет темнее,
/// иначе текст на нём не читается, — и свой цвет текста на кнопке:
/// на светлых акцентах белый текст пропадает.
enum AccentTheme: String, CaseIterable, Identifiable {
    case violet, blue, emerald, coral, pink, amber

    var id: String { rawValue }

    var name: String {
        switch self {
        case .violet: "Фиолетовый"
        case .blue: "Синий"
        case .emerald: "Изумрудный"
        case .coral: "Коралловый"
        case .pink: "Розовый"
        case .amber: "Янтарный"
        }
    }

    /// Тёмная тема, её мягкий конец градиента, светлая тема и её конец.
    var hex: (dark: UInt32, darkSoft: UInt32, light: UInt32, lightSoft: UInt32) {
        switch self {
        case .violet: (0x8A5CF6, 0xA07DF8, 0x7445EC, 0x8559F0)
        case .blue: (0x3B82F6, 0x60A5FA, 0x2563EB, 0x3B82F6)
        case .emerald: (0x10B981, 0x34D399, 0x047857, 0x059669)
        case .coral: (0xF9735B, 0xFB9A82, 0xDC4B32, 0xEA5E45)
        case .pink: (0xEC4899, 0xF472B6, 0xDB2777, 0xE13F8A)
        case .amber: (0xF5A524, 0xF8BE54, 0xB7791F, 0xC98A1E)
        }
    }

    /// Тёмный текст на кнопке — для светлых акцентов в тёмной теме.
    var darkTextOnDark: Bool { self == .emerald || self == .amber }

    private static let key = "accentTheme"

    nonisolated(unsafe) static var current: AccentTheme =
        AccentTheme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .violet

    static func select(_ theme: AccentTheme) {
        current = theme
        UserDefaults.standard.set(theme.rawValue, forKey: key)
    }
}

/// Палитра приложения.
///
/// Нейтрали тёмного зала с лёгким холодным оттенком, чтобы акцент не
/// казался наклеенным. Акцент один: им отмечено действие и то, что сейчас
/// выбрано, больше ничего. Здоровье раздачи живёт в отдельной зелёной
/// шкале. Светлая тема — отдельный набор значений, а не инверсия.
enum Palette {
    static let ground = Color(light: 0xFFFFFF, dark: 0x000000)
    static let surface = Color(light: 0xF4F3F7, dark: 0x131219)
    static let raised = Color(light: 0xE9E7EF, dark: 0x1F1D29)
    static let line = Color(light: 0xDCD9E3, dark: 0x2D2B38)
    static let secondary = Color(light: 0x5A5A68, dark: 0xA3A1B2)
    static let tertiary = Color(light: 0x8B8A99, dark: 0x6F6D80)
    static let seed = Color(light: 0x15803D, dark: 0x4ADE80)
    static let warn = Color(light: 0xB45309, dark: 0xF5A623)

    static var accent: Color {
        let hex = AccentTheme.current.hex
        return Color(light: hex.light, dark: hex.dark)
    }

    /// Второй конец градиента акцента — едва светлее, без перелива в
    /// другой цвет: градиент должен читаться как объём, а не как радуга.
    static var accentSoft: Color {
        let hex = AccentTheme.current.hex
        return Color(light: hex.lightSoft, dark: hex.darkSoft)
    }

    /// Текст на кнопке цвета акцента.
    static var onAccent: Color {
        AccentTheme.current.darkTextOnDark ? Color(light: 0xFFFFFF, dark: 0x0B0A0F) : .white
    }

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentSoft], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        #if os(iOS)
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
        #endif
    }
}

#if os(iOS)
typealias PlatformColor = UIColor
#else
typealias PlatformColor = NSColor
#endif

private extension PlatformColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Заголовок раздела: мелкие прописные с разрядкой, как в макете.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.bold))
            .tracking(1)
            .foregroundStyle(Palette.tertiary)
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
