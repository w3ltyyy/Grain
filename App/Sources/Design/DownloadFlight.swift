import SwiftUI

/// Иконка загрузки в полёте: откуда стартует, в глобальных координатах.
struct DownloadFlight: Identifiable, Equatable {
    let id = UUID()
    let from: CGRect
}

extension EnvironmentValues {
    /// Экран открыт в отдельном листе — там панели вкладок нет, и лететь
    /// иконке некуда.
    @Entry var isInSheet = false
}

/// Слой поверх всего окна: иконка летит с кнопки загрузки в панель
/// вкладок по дуге, уменьшаясь, а в панели расходится волна. Это и есть
/// уведомление «добавлено в загрузки» — без плашки под островком.
struct FlightLayer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { proxy in
            let target = Self.target(in: proxy)
            ZStack {
                if let flight = model.flight {
                    FlyingIcon(flight: flight, target: target) {
                        model.landFlight()
                    }
                    .id(flight.id)
                }
                LandingRipple(trigger: model.landings)
                    .position(target)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .sensoryFeedback(.success, trigger: model.landings)
    }

    /// Где в панели вкладок окажется «Загрузки»: вторая из трёх вкладок
    /// в левой капсуле. Точных рамок вкладок система не даёт, а капсула у
    /// iOS 26 устроена одинаково на всех iPhone — достаточно пропорции.
    static func target(in proxy: GeometryProxy) -> CGPoint {
        let bottom = proxy.safeAreaInsets.bottom
        return CGPoint(
            x: proxy.size.width * 0.413,
            y: proxy.size.height - max(bottom, 20) - 25
        )
    }
}

private struct FlyingIcon: View {
    let flight: DownloadFlight
    let target: CGPoint
    let onLand: () -> Void

    @State private var progress: CGFloat = 0

    var body: some View {
        Image(systemName: "arrow.down")
            .font(.system(size: 18, weight: .heavy))
            .foregroundStyle(Palette.onAccent)
            .frame(width: 46, height: 46)
            .background(Palette.accentGradient, in: .circle)
            .shadow(color: Palette.accent.opacity(0.7), radius: 14)
            .modifier(ArcPath(
                progress: progress,
                from: CGPoint(x: flight.from.midX, y: flight.from.midY),
                to: target
            ))
            .onAppear {
                withAnimation(.timingCurve(0.45, 0, 0.25, 1, duration: 0.85)) {
                    progress = 1
                } completion: {
                    onLand()
                }
            }
    }
}

/// Движение по квадратичной кривой. Контрольная точка выше старта:
/// иконка сначала подпрыгивает, потом падает в панель — как брошенная.
private struct ArcPath: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGPoint
    let to: CGPoint

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = progress
        let control = CGPoint(x: from.x - (from.x - to.x) * 0.15, y: min(from.y, to.y) - 90)
        let x = (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * control.x + t * t * to.x
        let y = (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * control.y + t * t * to.y
        return content
            .scaleEffect(1 - 0.45 * t + 0.25 * sin(t * .pi))
            .rotationEffect(.degrees(Double(t) * -20))
            .opacity(t > 0.92 ? Double((1 - t) / 0.08) : 1)
            .position(x: x, y: y)
    }
}

/// Волна в панели, когда иконка долетела.
private struct LandingRipple: View {
    let trigger: Int
    @State private var scale: CGFloat = 0.3
    @State private var opacity: Double = 0

    var body: some View {
        Circle()
            .stroke(Palette.accentGradient, lineWidth: 3)
            .frame(width: 60, height: 60)
            .scaleEffect(scale)
            .opacity(opacity)
            .onChange(of: trigger) {
                scale = 0.3
                opacity = 0.9
                withAnimation(.easeOut(duration: 0.6)) {
                    scale = 1.6
                    opacity = 0
                }
            }
    }
}
