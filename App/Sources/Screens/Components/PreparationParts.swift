import SwiftUI
import CoreImage.CIFilterBuiltins

/// Фон экрана подготовки: кадр фильма медленно наплывает, как в начале
/// трейлера, сверху — зерно плёнки и затемнение к тексту. Если кадра нет
/// (магнит из браузера), вместо него переливается тёмный градиент.
struct CinematicBackdrop: View {
    let url: URL?

    @State private var drift = false

    var body: some View {
        ZStack {
            Color.black

            if url != nil {
                CatalogImage(url: url)
                    .scaleEffect(drift ? 1.14 : 1.02)
                    .offset(x: drift ? -14 : 10, y: drift ? -8 : 6)
            } else {
                Aurora()
            }

            // Тёмные края: текст внизу читается на любом кадре.
            // Мягкое затемнение без ступеней: кадр плавно уходит в темноту
            // к низу, где текст, и чуть темнеет по краям, как в зале.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.45), location: 0),
                    .init(color: .black.opacity(0.08), location: 0.28),
                    .init(color: .black.opacity(0.28), location: 0.52),
                    .init(color: .black.opacity(0.78), location: 0.78),
                    .init(color: .black.opacity(0.94), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            LinearGradient(
                colors: [.black.opacity(0.5), .clear],
                startPoint: .leading, endPoint: UnitPoint(x: 0.65, y: 0.5)
            )
            RadialGradient(
                colors: [.clear, .black.opacity(0.45)],
                center: .center, startRadius: 200, endRadius: 900
            )

            FilmGrain()
                .opacity(0.6)
        }
        .clipped()
        .ignoresSafeArea()
        .looping($drift, .easeInOut(duration: 22).repeatForever(autoreverses: true))
    }
}

/// Переливающийся градиент в тонах акцента.
private struct Aurora: View {
    @Environment(\.tabIsActive) private var active

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let x = Float(0.5 + 0.25 * sin(t * 0.35))
            let y = Float(0.5 + 0.2 * cos(t * 0.28))
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [x, y], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    .black, Palette.accent.opacity(0.18), .black,
                    Palette.accent.opacity(0.1), Palette.accent.opacity(0.75), Palette.accent.opacity(0.14),
                    .black, Palette.accent.opacity(0.15), .black,
                ]
            )
        }
    }
}

/// Зерно плёнки: одна текстура шума, которая двадцать четыре раза в
/// секунду сдвигается случайно — как зерно, которое не стоит на месте.
struct FilmGrain: View {
    /// Неподвижное зерно — для шапок, где кадр стоит: живое стоит кадров.
    var animated = true
    @Environment(\.tabIsActive) private var active

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !active || !animated)) { context in
            let seed = context.date.timeIntervalSinceReferenceDate
            let dx = CGFloat((seed * 7919).truncatingRemainder(dividingBy: 1)) * 160
            let dy = CGFloat((seed * 104_729).truncatingRemainder(dividingBy: 1)) * 160
            GeometryReader { proxy in
                if let noise = GrainTexture.image {
                    Image(decorative: noise, scale: 2)
                        .resizable(resizingMode: .tile)
                        .frame(width: proxy.size.width + 200, height: proxy.size.height + 200)
                        .offset(x: -dx, y: -dy)
                }
            }
        }
        .blendMode(.overlay)
        .allowsHitTesting(false)
        .clipped()
    }
}

/// Текстура шума, посчитанная один раз на всё приложение.
private enum GrainTexture {
    static let image: CGImage? = {
        let random = CIFilter.randomGenerator()
        let mono = CIFilter.colorControls()
        mono.inputImage = random.outputImage
        mono.saturation = 0
        mono.contrast = 1.4
        guard let output = mono.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 160, height: 160)),
              let cg = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return cg
    }()
}

/// Тонкий луч прогресса. Пока процентов нет, по нему бежит блик — как
/// свет проектора, который ещё не навели на экран.
struct ProgressBeam: View {
    @Environment(\.tabIsActive) private var active
    let progress: Double
    let isIndeterminate: Bool
    var failed = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))

                if isIndeterminate {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let phase = (t / 1.6).truncatingRemainder(dividingBy: 1)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [.clear, .white.opacity(0.75), .clear],
                                    startPoint: .leading, endPoint: .trailing
                                )
                            )
                            .frame(width: width * 0.35)
                            .offset(x: (width * 1.35) * phase - width * 0.35)
                    }
                    .clipShape(.capsule)
                    .transition(.opacity)
                } else {
                    Capsule()
                        .fill(failed ? Palette.warn : .white.opacity(0.85))
                        .frame(width: max(3, width * max(0, min(1, progress))))
                        .shadow(color: .white.opacity(failed ? 0 : 0.35), radius: 4)
                        .animation(.easeOut(duration: 0.5), value: progress)
                        .transition(.opacity)
                }
            }
        }
        .animation(Motion.spring, value: isIndeterminate)
    }
}

/// Тихая кнопка на кадре: тонкая рамка и чуть светлее фона.
struct QuietCapsule: ViewModifier {
    var prominent = false

    func body(content: Content) -> some View {
        content
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(prominent ? 1 : 0.82))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.white.opacity(prominent ? 0.16 : 0.07), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.12)) }
    }
}

/// Скорость загрузки по-человечески: «4,2 МБ/с».
enum SpeedLabel {
    static func text(_ bytes: Double) -> String {
        let mb = bytes / 1_048_576
        if mb >= 10 { return String(format: "%.0f МБ/с", mb) }
        if mb >= 0.1 { return String(format: "%.1f МБ/с", mb) }
        return String(format: "%.0f КБ/с", bytes / 1024)
    }
}
