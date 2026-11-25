import SwiftUI

// MARK: - Кнопка

/// Кнопка Grain.
///
/// Один компонент на все кнопки приложения, отличаются вариант и размер.
/// Нажатие — лёгкое проседание пружиной, на Mac наведение подсвечивает,
/// неактивная — прозрачнее и не откликается, загрузка — вращение вместо
/// значка без смены ширины.
public struct GButton: View {
    public enum Variant: CaseIterable, Sendable {
        /// Светлая заливка: «Смотреть», «Показать». Одна на экран.
        case primary
        /// Плотная графитовая заливка без рамки: «Найти», «Показать ещё».
        case secondary
        /// Только текст, подложка появляется под курсором: «Все», «Сбросить».
        case ghost
        /// Поверх кадра — плотная тёмная заливка без рамки.
        case glass
        /// Заливка акцентом — когда кнопка должна быть цветной.
        case accent
        /// Удаление и сброс.
        case destructive
    }

    public enum Size: CaseIterable, Sendable {
        case small, medium, large
    }

    let title: String?
    let symbol: String?
    let variant: Variant
    let size: Size
    let fullWidth: Bool
    let isLoading: Bool
    let action: () -> Void

    public init(
        _ title: String? = nil,
        symbol: String? = nil,
        variant: Variant = .secondary,
        size: Size = .medium,
        fullWidth: Bool = false,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.variant = variant
        self.size = size
        self.fullWidth = fullWidth
        self.isLoading = isLoading
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            GButtonLabel(title: title, symbol: symbol, size: size, isLoading: isLoading)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(GButtonStyle(variant: variant, size: size, iconOnly: title == nil))
        // Пока идёт работа, кнопка не тускнеет, как неактивная, — она
        // занята, а не недоступна. Нажатия просто не принимает.
        .allowsHitTesting(!isLoading)
    }
}

/// Содержимое кнопки: значок и текст. Отдельно, чтобы им же оформлять
/// `NavigationLink` и `Menu`.
public struct GButtonLabel: View {
    let title: String?
    let symbol: String?
    let size: GButton.Size
    var isLoading = false

    public init(title: String?, symbol: String? = nil, size: GButton.Size = .medium, isLoading: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.size = size
        self.isLoading = isLoading
    }

    public var body: some View {
        HStack(spacing: size == .small ? 5 : 7) {
            if isLoading {
                GSpinner(size: iconSize + 2)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: iconSize, weight: .semibold))
            }
            if let title {
                Text(title)
                    .font(.system(size: textSize, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
        }
    }

    private var textSize: CGFloat {
        switch size {
        case .small: 13
        case .medium: GPlatform.isMac ? 13.5 : 14.5
        case .large: GPlatform.isMac ? 15 : 16
        }
    }

    /// Значки плотные: тонкая иконка рядом с жирной подписью выглядела
    /// недорисованной.
    private var iconSize: CGFloat {
        switch size {
        case .small: 12.5
        case .medium: 14.5
        case .large: 17
        }
    }
}

/// Оформление кнопки. Его же можно повесить на `NavigationLink`, `Link` и
/// любую `Button` со своим содержимым.
public struct GButtonStyle: ButtonStyle {
    let variant: GButton.Variant
    let size: GButton.Size
    var iconOnly = false

    public init(variant: GButton.Variant, size: GButton.Size = .medium, iconOnly: Bool = false) {
        self.variant = variant
        self.size = size
        self.iconOnly = iconOnly
    }

    public func makeBody(configuration: Configuration) -> some View {
        GButtonBody(configuration: configuration, variant: variant, size: size, iconOnly: iconOnly)
    }
}

private struct GButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let variant: GButton.Variant
    let size: GButton.Size
    let iconOnly: Bool

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    private var height: CGFloat {
        switch size {
        case .small: GPlatform.isMac ? 28 : 32
        case .medium: GSize.control
        case .large: GPlatform.isMac ? 44 : 50
        }
    }

    /// Всегда капсула (значок — круг): прямоугольные кнопки со скруглением
    /// выглядели квадратными плашками.
    private var radius: CGFloat { height / 2 }

    var body: some View {
        configuration.label
            .foregroundStyle(foreground)
            .padding(.horizontal, iconOnly ? 0 : horizontalPadding)
            .frame(minWidth: iconOnly ? height : nil, minHeight: height)
            .frame(width: iconOnly ? height : nil)
            .background { background }
            .overlay { border }
            .contentShape(.rect(cornerRadius: radius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.06 : (hovering ? 0.04 : 0))
            // Неактивная главная — спокойный графит, а не мутная светлая.
            .opacity(isEnabled || variant == .primary ? 1 : 0.4)
            .animation(configuration.isPressed ? GMotion.pressDown : GMotion.pressUp, value: configuration.isPressed)
            #if os(iOS)
            // Главные действия отзываются лёгким толчком — не каждое касание.
            .sensoryFeedback(trigger: configuration.isPressed) { _, pressed in
                pressed && (variant == .primary || variant == .accent) ? .impact(weight: .light, intensity: 0.7) : nil
            }
            #endif
            .animation(GMotion.fade, value: hovering)
            .onHover { hovering = $0 && isEnabled }
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .small: 11
        case .medium: 16
        case .large: 22
        }
    }

    private var foreground: Color {
        switch variant {
        case .primary: isEnabled ? GColor.onPrimary : GColor.textTertiary
        case .secondary: GColor.textPrimary
        case .ghost: hovering ? GColor.textPrimary : GColor.textSecondary
        case .glass: GColor.onImage
        case .accent: GColor.onAccent
        case .destructive: GColor.negative
        }
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch variant {
        case .primary:
            shape.fill(isEnabled ? GColor.primaryFill : GColor.raised)
        case .secondary:
            shape.fill(GColor.raised)
        case .ghost:
            shape.fill(hovering || configuration.isPressed ? GColor.raised : .clear)
        case .glass:
            shape.fill(Color.black.opacity(hovering ? 0.5 : 0.38))
        case .accent:
            shape.fill(GColor.accentGradient)
        case .destructive:
            shape.fill(GColor.negative.opacity(0.14))
        }
    }

    /// Рамок у кнопок нет: форму даёт заливка. Тонкая обводка вокруг
    /// каждой кнопки — первый признак шаблонного интерфейса.
    private var border: some View { EmptyView() }
}

public extension ButtonStyle where Self == GButtonStyle {
    static func grain(_ variant: GButton.Variant, size: GButton.Size = .medium) -> GButtonStyle {
        GButtonStyle(variant: variant, size: size)
    }
}

// MARK: - Кнопка-значок

/// Круглая кнопка-значок. На кадре — стеклянная, в интерфейсе — графитовая
/// или прозрачная.
public struct GIconButton: View {
    let symbol: String
    let variant: GButton.Variant
    let size: GButton.Size
    var isOn = false
    let help: String?
    let action: () -> Void

    public init(
        _ symbol: String,
        variant: GButton.Variant = .ghost,
        size: GButton.Size = .medium,
        isOn: Bool = false,
        help: String? = nil,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.variant = variant
        self.size = size
        self.isOn = isOn
        self.help = help
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size == .large ? 19 : (size == .medium ? 15.5 : 12.5), weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .symbolVariant(isOn ? .fill : .none)
        }
        .buttonStyle(GButtonStyle(variant: variant, size: size, iconOnly: true))
        .help(help ?? "")
        .accessibilityLabel(help ?? symbol)
    }
}

// MARK: - Отклик на нажатие

/// Карточка-кнопка: при нажатии чуть проседает, отпускается пружиной.
/// Для того, что выглядит карточкой, а не кнопкой.
public struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    public init(scale: CGFloat = 0.96) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            // Вниз — мгновенно, отпустил — пружина с лёгким перелётом.
            .animation(configuration.isPressed ? GMotion.pressDown : GMotion.pressUp, value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
    static func pressable(scale: CGFloat) -> PressableStyle { PressableStyle(scale: scale) }
}
