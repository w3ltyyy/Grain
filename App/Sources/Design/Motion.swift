import SwiftUI

/// Движение в интерфейсе — те же пружины, что в GrainUI.
enum Motion {
    static let spring = GMotion.spring
    static let snappy = GMotion.snappy
}

extension View {
    /// Глубина у краёв ленты — как в панели реакций Telegram: постер,
    /// который подходит к верхнему или нижнему краю, уходит в экран —
    /// уменьшается и тает, а выезжающий из-за края — вырастает навстречу.
    /// Движение идёт за пальцем, без своих анимаций.
    func scrollDepth() -> some View {
        scrollTransition(.interactive.threshold(.visible(0.95))) { content, phase in
            // 0 — постер виден, 1 — ушёл за край целиком.
            let away = min(1, abs(phase.value))
            return content
                .scaleEffect(1 - away * 0.42)
                .opacity(1 - away * 0.85)
                .blur(radius: away * 5)
        }
    }
}
