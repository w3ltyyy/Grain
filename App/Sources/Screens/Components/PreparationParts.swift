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
                    .animation(.easeInOut(duration: 22).repeatForever(autoreverses: true), value: drift)
            } else {
                Aurora()
            }

            // Тёмные края: текст внизу читается на любом кадре.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .clear, location: 0.25),
                    .init(color: .black.opacity(0.35), location: 0.5),
                    .init(color: .black.opacity(0.92), location: 0.82),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [.clear, .black.opacity(0.55)],
                center: .center, startRadius: 120, endRadius: 520
            )

            FilmGrain()
                .opacity(0.5)
        }
        .clipped()
        .ignoresSafeArea()
        .onAppear { drift = true }
    }
}

/// Переливающийся градиент в тонах акцента.
private struct Aurora: View {
    var body: some View {
        TimelineView(.animation) { context in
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
                    .black, Color(red: 0.1, green: 0.06, blue: 0.2), .black,
                    Color(red: 0.05, green: 0.04, blue: 0.12), Color(red: 0.36, green: 0.22, blue: 0.7), Color(red: 0.08, green: 0.04, blue: 0.14),
                    .black, Color(red: 0.08, green: 0.05, blue: 0.16), .black,
                ]
            )
        }
    }
}

/// Зерно плёнки: одна текстура шума, которая двадцать четыре раза в
/// секунду сдвигается случайно — как зерно, которое не стоит на месте.
struct FilmGrain: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 24)) { context in
            let seed = context.date.timeIntervalSinceReferenceDate
            let dx = CGFloat((seed * 7919).truncatingRemainder(dividingBy: 1)) * 160
            let dy = CGFloat((seed * 104_729).truncatingRemainder(dividingBy: 1)) * 160
            GeometryReader { proxy in
                if let noise = GrainTexture.image {
                    Image(uiImage: noise)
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
    static let image: UIImage? = {
        let random = CIFilter.randomGenerator()
        let mono = CIFilter.colorControls()
        mono.inputImage = random.outputImage
        mono.saturation = 0
        mono.contrast = 1.4
        guard let output = mono.outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 160, height: 160)),
              let cg = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cg, scale: 2, orientation: .up)
    }()
}

/// Тонкий луч прогресса. Пока процентов нет, по нему бежит блик — как
/// свет проектора, который ещё не навели на экран.
struct ProgressBeam: View {
    let progress: Double
    let isIndeterminate: Bool
    var failed = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))

                if isIndeterminate {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let phase = (t / 1.6).truncatingRemainder(dividingBy: 1)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [.clear, Palette.accent, .clear],
                                    startPoint: .leading, endPoint: .trailing
                                )
                            )
                            .frame(width: width * 0.35)
                            .offset(x: (width * 1.35) * phase - width * 0.35)
                            .shadow(color: Palette.accent.opacity(0.8), radius: 6)
                    }
                    .clipShape(.capsule)
                    .transition(.opacity)
                } else {
                    Capsule()
                        .fill(failed ? Palette.warn : Palette.accent)
                        .frame(width: max(3, width * max(0, min(1, progress))))
                        .shadow(color: (failed ? Palette.warn : Palette.accent).opacity(0.9), radius: 8)
                        .animation(.easeOut(duration: 0.5), value: progress)
                        .transition(.opacity)
                }
            }
        }
        .animation(Motion.spring, value: isIndeterminate)
    }
}
