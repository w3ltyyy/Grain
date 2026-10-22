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
    /// Вкладка сейчас на экране. На Mac разделы живут все сразу, скрытые —
    /// просто невидимы: им не стоит крутить витрину и трейлеры.
    @Entry var tabIsActive = true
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
                    FlyingIcon(
                        flight: flight, target: target,
                        onMidway: { model.openDownloadsSlot() },
                        onLand: { model.landFlight() }
                    )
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
    let onMidway: () -> Void
    let onLand: () -> Void

    @State private var progress: CGFloat = 0

    private static let duration = 0.95

    var body: some View {
        let from = CGPoint(x: flight.from.midX, y: flight.from.midY)
        ZStack {
            // Шлейф: две тени, отстающие от иконки, — глаз читает их как
            // движение, а не как прыжок картинки из точки в точку.
            ForEach([0.14, 0.07], id: \.self) { lag in
                Circle()
                    .fill(Palette.accent.opacity(lag > 0.1 ? 0.18 : 0.32))
                    .frame(width: 40, height: 40)
                    .blur(radius: 4)
                    .modifier(ArcPath(progress: progress, lag: lag, from: from, to: target))
            }
            Image(systemName: "arrow.down")
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(Palette.onAccent)
                .frame(width: 46, height: 46)
                .background(Palette.accentGradient, in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                .shadow(color: Palette.accent.opacity(0.7), radius: 14)
                .modifier(ArcPath(progress: progress, lag: 0, from: from, to: target))
        }
        .onAppear {
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: Self.duration)) {
                progress = 1
            } completion: {
                onLand()
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(Self.duration * 0.45))
            onMidway()
        }
    }
}

/// Движение по квадратичной кривой. Контрольная точка выше старта:
/// иконка сначала подпрыгивает, потом падает в панель — как брошенная.
/// `lag` — отставание для шлейфа: к концу пути он догоняет иконку.
private struct ArcPath: ViewModifier, Animatable {
    var progress: CGFloat
    let lag: CGFloat
    let from: CGPoint
    let to: CGPoint

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = max(0, min(1, (progress - lag) / (1 - lag)))
        let control = CGPoint(x: from.x - (from.x - to.x) * 0.2, y: min(from.y, to.y) - 110)
        let x = (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * control.x + t * t * to.x
        let y = (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * control.y + t * t * to.y
        // Вспухает на взлёте, сжимается к посадке — как будто уходит вглубь панели.
        let scale = 1 + 0.3 * sin(min(1, t * 2.2) * .pi) * (1 - t) - 0.5 * t * t
        return content
            .scaleEffect(scale)
            .rotationEffect(.degrees(Double(t) * -25))
            .opacity(lag > 0 && (t == 0 || t == 1) ? 0 : (t > 0.9 ? Double((1 - t) / 0.1) : 1))
            .position(x: x, y: y)
    }
}

/// Волна в панели, когда иконка долетела: вспышка и два кольца.
private struct LandingRipple: View {
    let trigger: Int
    @State private var phase: CGFloat = 1

    var body: some View {
        ZStack {
            Circle()
                .fill(Palette.accent.opacity(0.35 * (1 - phase)))
                .frame(width: 54, height: 54)
                .blur(radius: 10)
            ForEach([0, 0.18], id: \.self) { delay in
                let local = max(0, min(1, (phase - delay) / (1 - delay)))
                Circle()
                    .stroke(Palette.accentGradient, lineWidth: 2.5)
                    .frame(width: 56, height: 56)
                    .scaleEffect(0.4 + local * 1.3)
                    .opacity(local >= 1 ? 0 : 0.9 * (1 - local))
            }
        }
        .onChange(of: trigger) {
            phase = 0
            withAnimation(.easeOut(duration: 0.8)) { phase = 1 }
        }
    }
}
