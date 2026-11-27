import SwiftUI

/// Заставка при запуске — начало сеанса, как в проекторной.
///
/// В темноте идёт живое плёночное зерно. Название проявляется, как кадр в
/// проявителе: сначала из одного зерна, потом объектив наводит резкость и
/// кадр перестаёт дрожать. Затем кадр разрезается по горизонтали, половины
/// расходятся вверх и вниз — вместе с половинами названия, — а под ними из
/// глубины выходит приложение. Всё вместе — меньше двух секунд: пока она
/// идёт, грузится каталог.
///
/// Всё считается от времени с начала, кадр за кадром: так наводка
/// резкости, дрожание и разрез не мешают друг другу.
struct SplashView: View {
    /// Половины начали расходиться — приложению пора выходить вперёд.
    var onOpen: () -> Void = {}
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var focused = false

    private static let size: CGFloat = GPlatform.isMac ? 96 : 68

    // Тайминг, секунды от начала.
    private static let developEnd = 0.8
    private static let focusStart = 0.18
    private static let focusEnd = 0.95
    private static let splitStart = 1.25
    private static let splitLength = 0.7

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { context in
            let t = start.map { context.date.timeIntervalSince($0) } ?? 0
            let state = Moment(t: t, reduceMotion: reduceMotion)
            GeometryReader { proxy in
                let half = proxy.size.height / 2
                let shift = (half + 40) * state.split
                ZStack {
                    frame(state)
                        .mask(alignment: .top) { Rectangle().frame(height: half) }
                        .offset(y: -shift)
                    frame(state)
                        .mask(alignment: .bottom) { Rectangle().frame(height: half) }
                        .offset(y: shift)
                }
            }
            .opacity(state.fade)
        }
        .ignoresSafeArea()
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: focused)
        .task { await play() }
    }

    /// Кадр целиком: темнота, зерно и название. Рисуется дважды — для
    /// верхней и нижней половины; зерно у обеих идёт по одним часам, так
    /// что шва не видно.
    private func frame(_ state: Moment) -> some View {
        ZStack {
            Color.black
            FilmGrain().opacity(0.45)
            wordmark(state)
                .offset(state.weave)
        }
    }

    private func wordmark(_ state: Moment) -> some View {
        let text = Text("Grain")
            .font(.system(size: Self.size, weight: .black, design: .rounded))
            .tracking(-1)
        return text
            .foregroundStyle(.white.opacity(0.22 + 0.78 * state.developed))
            // Пока не проявилось — буквы из зерна.
            .overlay {
                FilmGrain()
                    .opacity(1.3 - state.developed)
                    .mask { text }
            }
            .blur(radius: max(0, 10 * (1 - state.focus)))
            .scaleEffect(1 + 0.08 * (1 - state.focus))
    }

    private func play() async {
        start = Date()
        let open = reduceMotion ? 0.7 : Self.splitStart
        let length = reduceMotion ? 0.35 : Self.splitLength
        try? await Task.sleep(for: .seconds(reduceMotion ? 0 : Self.focusEnd))
        focused = true
        try? await Task.sleep(for: .seconds(open - (reduceMotion ? 0 : Self.focusEnd)))
        onOpen()
        try? await Task.sleep(for: .seconds(length))
        onFinish()
    }

    /// Состояние заставки в момент `t`.
    private struct Moment {
        var developed: Double = 1
        var focus: Double = 1
        var weave: CGSize = .zero
        var split: Double = 0
        var fade: Double = 1

        init(t: Double, reduceMotion: Bool) {
            if reduceMotion {
                // Без движения: надпись сразу, потом растворение.
                fade = 1 - Self.clamp((t - 0.7) / 0.35)
                return
            }
            developed = Self.easeOut(Self.clamp(t / SplashView.developEnd))
            let f = Self.clamp((t - SplashView.focusStart) / (SplashView.focusEnd - SplashView.focusStart))
            focus = Self.easeOutBack(f)
            // Проектор встаёт на ход: кадр мелко дрожит и затихает. Шаг —
            // 24 кадра в секунду, как у плёнки.
            let amplitude = 2.4 * (1 - Self.clamp(t / SplashView.focusEnd))
            if amplitude > 0 {
                let frame = Double(Int(t * 24))
                weave = CGSize(width: Self.noise(frame * 1.7) * amplitude * 0.6,
                               height: Self.noise(frame * 3.1 + 11) * amplitude)
            }
            split = Self.easeInOut(Self.clamp((t - SplashView.splitStart) / SplashView.splitLength))
        }

        static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
        static func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
        /// Резкость «доходит» чуть дальше и возвращается — как у объектива.
        static func easeOutBack(_ x: Double) -> Double {
            let c = 1.2
            return 1 + (c + 1) * pow(x - 1, 3) + c * pow(x - 1, 2)
        }
        /// Медленный старт, быстрая середина, мягкая остановка.
        static func easeInOut(_ x: Double) -> Double {
            x < 0.5 ? 8 * pow(x, 4) : 1 - pow(-2 * x + 2, 4) / 2
        }
        /// Псевдослучайное число от −1 до 1, одинаковое для одного кадра.
        static func noise(_ x: Double) -> Double {
            let s = sin(x * 12.9898) * 43758.5453
            return (s - s.rounded(.down)) * 2 - 1
        }
    }
}
