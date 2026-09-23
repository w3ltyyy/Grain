import SwiftUI

/// Палитра приложения.
///
/// Нейтрали тёмного зала с лёгким уходом в фиолетовый, чтобы акцент
/// не казался наклеенным. Акцент один — фиолетовый: им отмечено действие
/// и то, что сейчас выбрано, больше ничего. Здоровье раздачи живёт в
/// отдельной зелёной шкале. Светлая тема — отдельный набор значений:
/// на белом тот же фиолетовый чуть темнее, иначе текст на нём не читается.
enum Palette {
    static let ground = Color(light: 0xFFFFFF, dark: 0x000000)
    static let surface = Color(light: 0xF4F3F7, dark: 0x131219)
    static let raised = Color(light: 0xE9E7EF, dark: 0x1F1D29)
    static let line = Color(light: 0xDCD9E3, dark: 0x2D2B38)
    static let secondary = Color(light: 0x5A5A68, dark: 0xA3A1B2)
    static let tertiary = Color(light: 0x8B8A99, dark: 0x6F6D80)
    static let accent = Color(light: 0x7445EC, dark: 0x8A5CF6)
    /// Второй конец градиента акцента — едва светлее, без перелива в
    /// другой цвет: градиент должен читаться как объём, а не как радуга.
    static let accentSoft = Color(light: 0x8559F0, dark: 0xA07DF8)
    static let seed = Color(light: 0x15803D, dark: 0x4ADE80)
    static let warn = Color(light: 0xB45309, dark: 0xF5A623)
    /// Текст на кнопке цвета акцента.
    static let onAccent = Color.white

    static let accentGradient = LinearGradient(
        colors: [accent, accentSoft],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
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
