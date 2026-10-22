import SwiftUI

/// Заставка при запуске — как начало сеанса в кинозале.
///
/// Из темноты с зерном плёнки разгорается луч проектора, в его свете
/// проступают буквы, по названию пробегает блик — и зал «открывается»:
/// заставка чуть приближается и растворяется, под ней уже главная.
/// Всё вместе — меньше двух секунд: пока она идёт, грузится каталог.
struct SplashView: View {
    let onFinish: () -> Void

    @State private var beam = false
    @State private var lettersShown = 0
    @State private var shine = false
    @State private var underline = false
    @State private var leaving = false

    private let letters = Array("Grain")
    private static let size: CGFloat = GPlatform.isMac ? 88 : 64

    var body: some View {
        ZStack {
            Color.black

            // Луч проектора: конус света сверху, расходящийся к центру.
            RadialGradient(
                colors: [Palette.accent.opacity(0.55), Palette.accent.opacity(0.12), .clear],
                center: .center, startRadius: 0, endRadius: beam ? 360 : 10
            )
            .scaleEffect(x: 1.4, y: 1)
            .opacity(beam ? 1 : 0)
            .blur(radius: 30)

            FilmGrain()
                .opacity(0.35)

            VStack(spacing: 14) {
                HStack(spacing: 0) {
                    ForEach(Array(letters.enumerated()), id: \.offset) { index, letter in
                        Text(String(letter))
                            .font(.system(size: Self.size, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .opacity(index < lettersShown ? 1 : 0)
                            .blur(radius: index < lettersShown ? 0 : 14)
                            .offset(y: index < lettersShown ? 0 : 18)
                            .scaleEffect(index < lettersShown ? 1 : 1.3)
                    }
                }
                .overlay {
                    // Блик, пробегающий по буквам.
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.9), .clear],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.35)
                        .offset(x: shine ? proxy.size.width * 1.2 : -proxy.size.width * 0.5)
                        .blendMode(.overlay)
                    }
                    .mask {
                        Text("Grain")
                            .font(.system(size: Self.size, weight: .black, design: .rounded))
                    }
                    .allowsHitTesting(false)
                }
                .shadow(color: Palette.accent.opacity(0.8), radius: beam ? 24 : 0)

                Capsule()
                    .fill(Palette.accentGradient)
                    .frame(width: underline ? 120 : 0, height: 4)
                    .shadow(color: Palette.accent, radius: 8)
            }
        }
        .ignoresSafeArea()
        .scaleEffect(leaving ? 1.12 : 1)
        .opacity(leaving ? 0 : 1)
        .task { await play() }
        .allowsHitTesting(!leaving)
    }

    private func play() async {
        withAnimation(.easeOut(duration: 0.9)) { beam = true }
        try? await Task.sleep(for: .milliseconds(180))
        for index in letters.indices {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
                lettersShown = index + 1
            }
            try? await Task.sleep(for: .milliseconds(85))
        }
        withAnimation(.easeInOut(duration: 0.55)) { shine = true }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.1)) { underline = true }
        try? await Task.sleep(for: .milliseconds(750))
        withAnimation(.easeIn(duration: 0.45)) { leaving = true }
        try? await Task.sleep(for: .milliseconds(450))
        onFinish()
    }
}
