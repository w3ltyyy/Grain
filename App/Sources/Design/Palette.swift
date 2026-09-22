import SwiftUI

/// Палитра приложения.
///
/// Нейтрали уведены в холод — это цвет тёмного зала, а не серого
/// интерфейса. Единственный тёплый цвет — свет лампы проектора: он
/// отмечает действие и ничего больше. Здоровье раздачи живёт в отдельной
/// зелёной шкале и с акцентом не конкурирует. Светлая тема — отдельный
/// набор значений, а не инверсия: жёлтый на белом был бы нечитаем.
enum Palette {
    static let ground = Color(light: 0xFFFFFF, dark: 0x000000)
    static let surface = Color(light: 0xF4F3F0, dark: 0x141418)
    static let raised = Color(light: 0xE9E7E2, dark: 0x20202A)
    static let line = Color(light: 0xDCD9D3, dark: 0x2E2E38)
    static let secondary = Color(light: 0x5A5A66, dark: 0xA0A0AE)
    static let tertiary = Color(light: 0x8B8B98, dark: 0x6E6E7C)
    static let lamp = Color(light: 0x8A5600, dark: 0xE8B44A)
    static let seed = Color(light: 0x15803D, dark: 0x4ADE80)
    static let warn = Color(light: 0xB45309, dark: 0xF5A623)
    /// Текст на кнопке цвета лампы.
    static let onLamp = Color(light: 0xFFFFFF, dark: 0x100C02)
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
