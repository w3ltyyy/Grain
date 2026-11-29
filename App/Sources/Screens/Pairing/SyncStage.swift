import SwiftUI

/// Сцена синхронизации: Mac и iPhone рядом, на экранах — кадры из своей
/// же библиотеки. Карточка фильма перелетает с экрана на экран: так видно,
/// что библиотека общая, без слов и без схем со стрелками.
///
/// Не связано — второе устройство приглушено и ждёт, кадры меняются только
/// на этом. Идёт синхронизация — передача случается сразу, а не по таймеру.
struct SyncStage: View {
    /// Кадры и постеры одних и тех же тайтлов.
    let frames: [(backdrop: URL?, poster: URL?)]
    let linked: Bool
    let syncing: Bool
    /// Второе устройство: iPhone, iPad или другой Mac.
    var other: Other = .phone

    enum Other { case phone, tablet, computer }

    @State private var index = 0
    /// Что сейчас на втором устройстве: отстаёт на одну передачу.
    @State private var follower = 0
    /// 0 — карточка на Mac, 1 — в полёте, 2 — прилетела.
    @State private var flight: CGFloat = 0
    @State private var flying = false

    private let macSize = CGSize(width: 236, height: 148)
    private var phoneSize: CGSize {
        switch other {
        case .phone: CGSize(width: 74, height: 152)
        case .tablet: CGSize(width: 112, height: 150)
        case .computer: CGSize(width: 150, height: 96)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            mac
            phone
                .offset(x: phoneOrigin.x, y: phoneOrigin.y)
            if flying, let poster = current.poster {
                card(poster)
            }
        }
        .frame(width: 330, height: 196, alignment: .topLeading)
        // Кадры подгружаются позже — цикл перезапускается с новым списком.
        .task(id: "\(linked)-\(frames.count)") { await loop() }
        .onChange(of: syncing) { _, now in
            if now, linked { Task { await handOff() } }
        }
        .accessibilityHidden(true)
    }

    private var current: (backdrop: URL?, poster: URL?) {
        frames.isEmpty ? (nil, nil) : frames[index % frames.count]
    }

    private var followed: (backdrop: URL?, poster: URL?) {
        frames.isEmpty ? (nil, nil) : frames[follower % frames.count]
    }

    private var phoneOrigin: CGPoint {
        CGPoint(x: macSize.width + 24 - phoneSize.width * 0.45, y: 196 - phoneSize.height - 4)
    }

    // MARK: Устройства

    private var mac: some View {
        VStack(spacing: 0) {
            screen(current.backdrop, size: macSize, radius: 10, bezel: 7)
                .id(index)
                .transition(.asymmetric(insertion: .scale(scale: 1.08).combined(with: .opacity), removal: .opacity))
            // Основание: клавиатура в профиль — плотная плашка, не линия.
            UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
                .frame(width: macSize.width + 44, height: 11)
                .overlay(alignment: .top) {
                    Capsule().fill(Color(white: 0.06)).frame(width: 46, height: 4).offset(y: 1)
                }
        }
        .frame(width: macSize.width + 44)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
        .animation(GMotion.cinematic, value: index)
    }

    private var phone: some View {
        let image = other == .computer ? followed.backdrop : followed.poster
        return screen(image, size: phoneSize, radius: other == .phone ? 15 : 11, bezel: other == .phone ? 4 : 5)
            .id(follower)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .saturation(linked ? 1 : 0)
            .opacity(linked ? 1 : 0.5)
            .overlay {
                if !linked {
                    Image(systemName: "link")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.55), in: .circle)
                }
            }
            .shadow(color: .black.opacity(0.55), radius: 16, y: 10)
            .animation(GMotion.grow, value: follower)
            .animation(GMotion.spring, value: linked)
    }

    private func screen(_ url: URL?, size: CGSize, radius: CGFloat, bezel: CGFloat) -> some View {
        ZStack {
            if let url {
                RemoteImage(url: url)
            } else {
                ZStack {
                    Color(white: 0.09)
                    Text(verbatim: "Grain.")
                        .font(.system(size: size.width * 0.13, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .padding(bezel)
        .background(Color(white: 0.05), in: .rect(cornerRadius: radius + bezel, style: .continuous))
    }

    /// Карточка в полёте: постер с экрана Mac по дуге садится на экран
    /// второго устройства.
    private func card(_ poster: URL) -> some View {
        RemoteImage(url: poster)
            .frame(width: 58, height: 87)
            .clipShape(.rect(cornerRadius: 7, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
            .modifier(Flight(
                t: flight,
                start: CGPoint(x: 7 + macSize.width * 0.5, y: 7 + macSize.height * 0.5),
                end: CGPoint(x: phoneOrigin.x + phoneSize.width * 0.5 + 4, y: phoneOrigin.y + phoneSize.height * 0.5 + 4)
            ))
    }

    // MARK: Ритм

    private func loop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(linked ? 3.4 : 2.8))
            guard !Task.isCancelled, frames.count > 1 else { continue }
            if linked {
                await handOff()
            } else {
                index += 1
            }
        }
    }

    /// Новый кадр на Mac, затем карточка летит на второе устройство.
    private func handOff() async {
        guard !flying, !frames.isEmpty else { return }
        index += 1
        try? await Task.sleep(for: .milliseconds(380))
        flight = 0
        flying = true
        withAnimation(.timingCurve(0.45, 0, 0.2, 1, duration: 0.62)) { flight = 1 }
        try? await Task.sleep(for: .milliseconds(600))
        follower = index
        try? await Task.sleep(for: .milliseconds(60))
        flying = false
    }
}

/// Путь карточки по кадрам: дуга вверх, лёгкий поворот, уменьшение к
/// маленькому экрану. Покадрово — иначе анимация шла бы по прямой.
private struct Flight: ViewModifier, Animatable {
    var t: CGFloat
    let start: CGPoint
    let end: CGPoint

    nonisolated var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, t))
        let x = start.x + (end.x - start.x) * p
        let y = start.y + (end.y - start.y) * p - sin(p * .pi) * 46
        return content
            .scaleEffect((p < 0.12 ? 0.6 + p * 3.3 : 1) * (1 - 0.18 * p))
            .rotationEffect(.degrees(Double(-8 + 16 * p)))
            .position(x: x, y: y)
    }
}
