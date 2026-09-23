import SwiftUI

/// Движение в интерфейсе.
///
/// Одна пружина на всё приложение: когда карточки, кнопки и переходы
/// двигаются по-разному, интерфейс кажется собранным из кусков.
enum Motion {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.7)
}

/// Кнопка-карточка: при нажатии чуть проседает, отпускается пружиной.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(Motion.snappy, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
    static func pressable(scale: CGFloat) -> PressableStyle { PressableStyle(scale: scale) }
}

/// Главная кнопка: цвет акцента, крупно, во всю ширину.
struct AccentButtonLabel: View {
    let title: String
    var systemImage: String? = "play.fill"
    var isBusy = false
    var isDimmed = false

    var body: some View {
        HStack(spacing: 8) {
            if isBusy {
                ProgressView().tint(Palette.onAccent)
            } else if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
                .contentTransition(.numericText())
        }
        .font(.headline)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 15)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Palette.accentGradient)
                .opacity(isDimmed ? 0.35 : 1)
        }
        .overlay {
            if isBusy { Shimmer().clipShape(.rect(cornerRadius: 16, style: .continuous)) }
        }
        .foregroundStyle(Palette.onAccent)
        .shadow(color: Palette.accent.opacity(isDimmed ? 0 : 0.35), radius: 14, y: 6)
        .animation(Motion.spring, value: isBusy)
        .animation(Motion.spring, value: title)
    }
}

/// Пробегающий блик — заглушка, пока грузится содержимое.
struct Shimmer: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { proxy in
            LinearGradient(
                colors: [.clear, .white.opacity(0.12), .clear],
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: proxy.size.width * 0.6)
            .offset(x: phase * proxy.size.width * 1.4)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                phase = 1
            }
        }
    }
}

/// Серый прямоугольник с бликом на месте будущей картинки или строки.
struct SkeletonBlock: View {
    var cornerRadius: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Palette.raised)
            .overlay { Shimmer() }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    /// Карточки в горизонтальной ленте слегка уменьшаются и тускнеют у
    /// краёв экрана — лента читается как объём, а не как таблица.
    func shelfTransition() -> some View {
        scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content
                .scaleEffect(phase.isIdentity ? 1 : 0.92, anchor: .bottom)
                .opacity(phase.isIdentity ? 1 : 0.6)
        }
    }

    /// Появление снизу с задержкой по порядку — для лент и секций.
    func appear(delay: Double = 0) -> some View {
        modifier(AppearModifier(delay: delay))
    }
}

private struct AppearModifier: ViewModifier {
    let delay: Double
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 18)
            .onAppear {
                guard !visible else { return }
                withAnimation(Motion.spring.delay(delay)) { visible = true }
            }
    }
}
